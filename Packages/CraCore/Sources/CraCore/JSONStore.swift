import Foundation

/// Where CraCore reports what went wrong without stopping: a file it could not read or write.
/// The app points it at its own log (AppComposition); a test can collect the lines.
public enum CoreLog {
    nonisolated(unsafe) public static var fault: (String) -> Void = { print("Cra fault: \($0)") }
    /// Something worth a line in the log that went as it should (history cleared).
    nonisolated(unsafe) public static var note: (String) -> Void = { print("Cra: \($0)") }
    /// How long a file took to decode or write, in ms; the Mac app hands it to its performance
    /// recorder (Perf, wired in main.swift). Called off the main thread for writes.
    nonisolated(unsafe) public static var time: (PerfMetric, Double) -> Void = { _, _ in }
    /// A counter bumped, with its key (a file saved, by name); the Mac app hands it to Perf too.
    /// Called off the main thread for writes.
    nonisolated(unsafe) public static var count: (PerfCounter, String) -> Void = { _, _ in }

    static func ms(since start: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds &- start) / 1e6 }
}

/// Where every JSONStore encodes and writes, one file at a time and in call order. Off the
/// main thread, which is also Chromium's UI thread: encoding a 2000-entry archive.json
/// took ~30 ms there, two to four dropped frames after every tab switch.
private let persistenceQueue = DispatchQueue(label: "dk.kildahl.cra.persistence", qos: .utility)

/// Returns once every write already running or queued to run now has finished (a save still waiting out its delay is
/// not one). StoreTests calls it before it empties the data folder between tests.
public func waitForPersistenceWrites() {
    persistenceQueue.sync(execute: {})
}

/// One JSON file, loaded once, saved with a short debounce. Writes are atomic
/// and the previous version is kept as `<name>.bak`, which is what Arc does
/// with its timestamped Storable*.json copies, minus the pile-up.
public final class JSONStore<T: Codable>: @unchecked Sendable {
    private enum Pending {
        case eager(work: DispatchWorkItem, value: T)
        case lazy(work: DispatchWorkItem, make: () -> T?)

        var work: DispatchWorkItem {
            switch self {
            case .eager(let work, _), .lazy(let work, _): return work
            }
        }
    }

    public let url: URL
    private let lock = NSLock()
    private var pending: Pending?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// `name` in the data folder `directory`. `prettyPrinted` false writes the compact form (the big files: sidebar,
    /// archive, history, windows, command bar ranking).
    public init(_ name: String, in directory: URL, prettyPrinted: Bool = true) {
        url = directory.appendingPathComponent(name)
        let e = JSONEncoder()
        if prettyPrinted { e.outputFormatting = [.prettyPrinted, .sortedKeys] }
        e.dateEncodingStrategy = .iso8601
        encoder = e
    }

    deinit {
        pending?.work.cancel()
    }

    private func cancelPending() {
        lock.lock()
        let old = pending
        pending = nil
        lock.unlock()
        old?.work.cancel()
    }

    public func load(or fallback: () -> T) -> T {
        guard let data = try? Data(contentsOf: url) else { return fallback() }
        let started = DispatchTime.now().uptimeNanoseconds
        do {
            defer { CoreLog.time(.jsonLoad, CoreLog.ms(since: started)) }
            return try decoder.decode(T.self, from: data)
        } catch {
            // Corrupt file: keep it aside for forensics and start fresh.
            CoreLog.fault("\(url.lastPathComponent) unreadable, set aside as .corrupt: \(error)")
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt"))
            return fallback()
        }
    }

    public func save(_ value: T, delay: TimeInterval = 0.4) {
        schedule(on: persistenceQueue, delay: delay) { .eager(work: $0, value: value) }
    }

    /// Defers building the snapshot until the debounce timer fires (or `flush()`), so rapid
    /// updates never allocate throwaway snapshots on the caller's thread. Runs `make` on the main queue and
    /// encodes/writes on `persistenceQueue`. A snapshot whose owner is gone skips the write.
    public func save(delay: TimeInterval = 0.4, make: @escaping () -> T?) {
        schedule(on: .main, delay: delay) { .lazy(work: $0, make: make) }
    }

    private func schedule(on queue: DispatchQueue, delay: TimeInterval, snapshot: (DispatchWorkItem) -> Pending) {
        // Only pending owns the snapshot. A cancelled timer can stay queued until its deadline.
        weak var scheduled: DispatchWorkItem?
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard let current = self.pending, current.work === scheduled else {
                self.lock.unlock()
                return
            }
            self.pending = nil
            self.lock.unlock()
            switch current {
            case .eager(_, let value):
                self.write(value)
            case .lazy(_, let make):
                guard let value = make() else { return }
                persistenceQueue.async { [weak self] in self?.write(value) }
            }
        }
        scheduled = item
        lock.lock()
        let old = pending
        pending = snapshot(item)
        lock.unlock()
        old?.work.cancel()
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Writes before returning (quit, launch-time bookkeeping), after any write in flight.
    @discardableResult
    public func saveNow(_ value: T) -> Bool {
        cancelPending()
        return persistenceQueue.sync { write(value) }
    }

    /// Deletes the file and its .bak, after any write in flight; a save still waiting out its delay never writes.
    public func remove() {
        cancelPending()
        let url = url
        persistenceQueue.async {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("bak"))
        }
    }

    /// Writes a save still waiting out its delay now, after any write in flight, as saveNow does: a test that reads the
    /// file next, as a relaunch would, waits for nothing.
    public func flush() {
        lock.lock()
        guard let current = pending else {
            lock.unlock()
            return
        }
        pending = nil
        lock.unlock()
        current.work.cancel()
        let value: T
        switch current {
        case .eager(_, let v): value = v
        case .lazy(_, let make):
            guard let snapshot = make() else { return }
            value = snapshot
        }
        persistenceQueue.sync { _ = write(value) }
    }

    /// Writes `data` over the file at `url` atomically, keeping the previous version as `<name>.bak`.
    /// The existing file is hard-linked (or copied) to a temp backup and renamed over `.bak` before
    /// the new temp file is renamed over `url` in one syscall, so `url` is never missing mid-write.
    /// Windows has no link() and its rename() won't replace a file: there the copy it replaces is kept as `.bak`
    /// and the new data written atomically (Foundation's own replace).
    public static func replace(_ url: URL, with data: Data, afterBackup: (() throws -> Void)? = nil) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir)
        if exists && isDir.boolValue {
            #if os(Windows)
            throw CocoaError(.fileWriteFileExists)
            #else
            throw POSIXError(.EISDIR)
            #endif
        }
        let bak = url.appendingPathExtension("bak")
        #if os(Windows)
        if exists {
            try? fm.removeItem(at: bak)
            try fm.copyItem(at: url, to: bak)
            try afterBackup?()
        }
        try data.write(to: url, options: .atomic)
        #else
        let dir = url.deletingLastPathComponent()
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        let bakTmp = dir.appendingPathComponent(".\(url.lastPathComponent).bak.tmp-\(UUID().uuidString)")
        try data.write(to: tmp)
        var createdBakTmp = false
        defer {
            try? fm.removeItem(at: tmp)
            if createdBakTmp { try? fm.removeItem(at: bakTmp) }
        }
        if exists {
            if link(url.path, bakTmp.path) == 0 {
                createdBakTmp = true
            } else {
                try fm.copyItem(at: url, to: bakTmp)
                createdBakTmp = true
            }
            guard rename(bakTmp.path, bak.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            createdBakTmp = false
            try afterBackup?()
        }
        guard rename(tmp.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        #endif
    }

    @discardableResult
    private func write(_ value: T) -> Bool {
        let started = DispatchTime.now().uptimeNanoseconds
        defer { CoreLog.time(.jsonSave, CoreLog.ms(since: started)) }
        let data: Data
        do { data = try encoder.encode(value) } catch {
            CoreLog.fault("\(url.lastPathComponent) not saved, encoding failed: \(error)")
            return false
        }
        do {
            try Self.replace(url, with: data)
            CoreLog.count(.fileSaved, url.lastPathComponent)
            return true
        } catch {
            CoreLog.fault("\(url.lastPathComponent) not saved: \(error.localizedDescription)")
            return false
        }
    }
}
