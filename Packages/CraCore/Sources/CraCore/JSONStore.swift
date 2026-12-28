import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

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
let persistenceQueue = DispatchQueue(label: "dk.kildahl.cra.persistence", qos: .utility)

/// Returns once every write already running or queued to run now has finished (a save still waiting out its delay is
/// not one). StoreTests calls it before it empties the data folder between tests.
public func waitForPersistenceWrites() {
    persistenceQueue.sync(execute: {})
}

/// A file as it was left: another file under its name, or the same one written to since, has another stamp.
struct FileStamp: Equatable {
    let inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int
    init?(_ url: URL) {
        #if os(Windows)
        // Without a stable file identity, err on the side of writing a fresh snapshot.
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = attrs[.systemFileNumber] as? NSNumber,
              let bytes = attrs[.size] as? NSNumber,
              let modified = attrs[.modificationDate] as? Date else { return nil }
        inode = number.uint64Value
        size = bytes.int64Value
        let time = modified.timeIntervalSince1970
        seconds = Int(time)
        nanoseconds = Int((time - Double(seconds)) * 1e9)
        #else
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        inode = UInt64(info.st_ino)
        size = Int64(info.st_size)
        #if canImport(Darwin)
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
        #else
        seconds = info.st_mtim.tv_sec
        nanoseconds = info.st_mtim.tv_nsec
        #endif
        #endif
    }
}

/// What a store last wrote to its file, and the file that left.
struct WrittenFile {
    let digest: [UInt8]
    let stamp: FileStamp

    static func hash(_ data: Data) -> [UInt8] {
        #if canImport(CryptoKit)
        return Array(SHA256.hash(data: data))
        #else
        return SHA256Hash.digest(data)
        #endif
    }

    static func checksum(_ digest: [UInt8]) -> String { digest.map { String(format: "%02x", $0) }.joined() }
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
    /// When `pending` runs (`saveWithin` keeps it). Read and set under `lock`.
    private var pendingDue: DispatchTime?
    /// Delay of the waiting `pending` save so only a longer delay keeps an earlier deadline. Read and set under `lock`.
    private var pendingDelay: TimeInterval?
    /// What this store last wrote and the file it left, so the same bytes are not written again. On `persistenceQueue`.
    private(set) var written: WrittenFile?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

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
        pendingDue = nil
        pendingDelay = nil
        lock.unlock()
        old?.work.cancel()
    }

    public func load(or fallback: () -> T) -> T {
        loadWithData(or: fallback).value
    }

    /// Reads the file once, returning the decoded value alongside its raw bytes (nil when missing or unreadable)
    /// and whether decoding failed (in which case the file is set aside as `.corrupt`).
    public func loadWithData(or fallback: () -> T, read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> (value: T, data: Data?, corrupt: Bool) {
        guard let data = try? read(url) else { return (fallback(), nil, false) }
        let started = DispatchTime.now().uptimeNanoseconds
        do {
            defer { CoreLog.time(.jsonLoad, CoreLog.ms(since: started)) }
            return (try decoder.decode(T.self, from: data), data, false)
        } catch {
            // Corrupt file: keep it aside for forensics and start fresh.
            CoreLog.fault("\(url.lastPathComponent) unreadable, set aside as .corrupt: \(error)")
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt"))
            return (fallback(), data, true)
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

    /// For a big file that changes at every page or tab switch: the first change starts the wait and the later ones join
    /// it, so the file is written at most once per `window`, and never put off for as long as changes keep coming (`save`
    /// starts its delay over). A save already due sooner keeps its time.
    public func saveWithin(_ window: TimeInterval, make: @escaping () -> T?) {
        lock.lock()
        let due = pendingDue
        var waits = false
        if case .lazy? = pending { waits = true }
        lock.unlock()
        let left = due.map { max(0, Double(Int64(bitPattern: $0.uptimeNanoseconds &- DispatchTime.now().uptimeNanoseconds)) / 1e9) }
        // A waiting lazy save builds its snapshot when it fires, this change included.
        if waits, let left, left <= window { return }
        schedule(on: .main, delay: min(window, left ?? window), keepEarlierDue: true) { .lazy(work: $0, make: make) }
    }

    /// Eager variant of `saveWithin(_:make:)`: updates the pending payload without pushing back an earlier deadline.
    public func saveWithin(_ window: TimeInterval, _ value: T) {
        schedule(on: persistenceQueue, delay: window, keepEarlierDue: true) { .eager(work: $0, value: value) }
    }

    private func schedule(on queue: DispatchQueue, delay: TimeInterval, keepEarlierDue: Bool = false,
                          snapshot: (DispatchWorkItem) -> Pending) {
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
            self.pendingDue = nil
            self.pendingDelay = nil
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
        let requested = DispatchTime.now() + delay
        lock.lock()
        let old = pending
        let due: DispatchTime
        let effectiveDelay: TimeInterval
        // Keep the earlier deadline only when asking for a longer delay (or joining a window) so short bursts still coalesce.
        if let oldDue = pendingDue, let oldDelay = pendingDelay,
           (delay > oldDelay || keepEarlierDue) && oldDue < requested {
            due = oldDue
            effectiveDelay = min(oldDelay, delay)
        } else {
            due = requested
            effectiveDelay = delay
        }
        pending = snapshot(item)
        pendingDue = due
        pendingDelay = effectiveDelay
        lock.unlock()
        old?.work.cancel()
        queue.asyncAfter(deadline: due, execute: item)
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
        pendingDue = nil
        pendingDelay = nil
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

    /// Schedules any pending debounced write immediately on `persistenceQueue` without blocking the caller.
    public func flushAsync() {
        lock.lock()
        guard let current = pending else {
            lock.unlock()
            return
        }
        pending = nil
        pendingDue = nil
        pendingDelay = nil
        lock.unlock()
        current.work.cancel()
        let value: T
        switch current {
        case .eager(_, let v): value = v
        case .lazy(_, let make):
            guard let snapshot = make() else { return }
            value = snapshot
        }
        persistenceQueue.async { [weak self] in _ = self?.write(value) }
    }

    /// Whether a save waits out its delay.
    public var isWaiting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending != nil
    }

    /// `flush` without waiting for the disk, or for a big file being written ahead of it: `done` runs on the main queue
    /// once it is written, or on its next turn when nothing waited.
    public func writeOut(then done: @escaping () -> Void) {
        lock.lock()
        let current = pending
        pending = nil
        pendingDue = nil
        pendingDelay = nil
        lock.unlock()
        current?.work.cancel()
        let value: T?
        switch current {
        case .eager(_, let v)?: value = v
        case .lazy(_, let make)?: value = make()
        case nil: value = nil
        }
        persistenceQueue.async { [self] in
            if let value { write(value) }
            DispatchQueue.main.async(execute: done)
        }
    }

    /// Writes `data` over the file at `url` atomically, keeping the previous version as `<name>.bak`.
    /// The existing file is hard-linked (or copied) to a temp backup and renamed over `.bak` before
    /// the new temp file is renamed over `url` in one syscall, so `url` is never missing mid-write.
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

    /// Encodes and writes at once; only on `persistenceQueue`.
    @discardableResult
    func write(_ value: T) -> Bool {
        let started = DispatchTime.now().uptimeNanoseconds
        defer { CoreLog.time(.jsonSave, CoreLog.ms(since: started)) }
        let data: Data
        do { data = try encoder.encode(value) } catch {
            CoreLog.fault("\(url.lastPathComponent) not saved, encoding failed: \(error)")
            return false
        }
        let digest = WrittenFile.hash(data)
        // The same bytes are on disk already: no write, no .bak swap, nothing for a backup or a virus scanner to read.
        if let written, written.digest == digest, let now = FileStamp(url), now == written.stamp { return true }
        do {
            try Self.replace(url, with: data)
            written = FileStamp(url).map { WrittenFile(digest: digest, stamp: $0) }
            CoreLog.count(.fileSaved, url.lastPathComponent)
            return true
        } catch {
            CoreLog.fault("\(url.lastPathComponent) not saved: \(error.localizedDescription)")
            return false
        }
    }
}
