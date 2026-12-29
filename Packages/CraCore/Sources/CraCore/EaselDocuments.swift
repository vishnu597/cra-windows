import Foundation

/// The on-disk shape of the Mac's EaselFolder. Each document has a JSON file, and
/// pictures in its own subdirectory. Pictures are immutable and may be shared by
/// duplicated items in that document, including items in the last good backup.
public struct EaselDocuments: Sendable {
    public struct Entry: Sendable, Equatable {
        public let id: UUID
        public let title: String
        public let edited: Date
        public let count: Int
        public let preview: URL?
    }

    public enum Problem: Error { case invalidDocument, unavailablePicture, changed, writeFailed }

    private static let writer = NSLock()
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }
    private func pictures(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString, isDirectory: true) }

    /// A picture reference must stay in this document, even if a copied item contains
    /// a path or the user has moved a folder and replaced it with a symbolic link.
    public func picture(_ name: String, in id: UUID) throws -> URL {
        guard Easel.isPlainFileName(name) else { throw Problem.unavailablePicture }
        let dir = pictures(id), url = dir.appendingPathComponent(name)
        guard (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            throw Problem.unavailablePicture
        }
        return url
    }

    public func load(_ id: UUID) throws -> Easel {
        let url = file(id)
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            throw Problem.invalidDocument
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let easel = try decoder.decode(Easel.self, from: Data(contentsOf: url))
        guard easel.id == id, Set(easel.items.map(\.id)).count == easel.items.count else { throw Problem.invalidDocument }
        for name in easel.items.flatMap(Easel.files) { _ = try picture(name, in: id) }
        return easel
    }

    /// A bad document must not hide the rest of the Library.
    public func list() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let entries: [Entry] = files.compactMap { url in
            guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let easel = try? load(id) else { return nil }
            let edited = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let cover = easel.thumbnailItem ?? easel.items.first { Easel.canBeThumbnail($0.kind) }
            let preview = cover.flatMap { Easel.files(of: $0).first }.flatMap { try? picture($0, in: id) }
            return Entry(id: id, title: easel.title, edited: edited, count: easel.items.count, preview: preview)
        }
        return entries.sorted { $0.edited != $1.edited ? $0.edited > $1.edited : $0.id.uuidString < $1.id.uuidString }
    }

    /// Called on the editor's serial writer. Make every new image durable before
    /// publishing the document. Never replace a newer edit with an old snapshot.
    public func save(_ easel: Easel, replacing previous: Easel?, pngs: [String: Data] = [:]) throws {
        Self.writer.lock()
        defer { Self.writer.unlock() }
        let fm = FileManager.default, id = easel.id
        if let previous {
            // JSONStore encodes capture dates to whole seconds. Compare persisted values
            // so the original subsecond timestamp cannot cause a false conflict.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            guard previous.id == id, try encoder.encode(load(id)) == encoder.encode(previous) else { throw Problem.changed }
        } else if fm.fileExists(atPath: file(id).path) { throw Problem.changed }
        guard Set(easel.items.map(\.id)).count == easel.items.count else { throw Problem.invalidDocument }
        let names = Set(easel.items.flatMap(Easel.files))
        let files = try names.map { ($0, try picture($0, in: id)) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if !files.isEmpty { try fm.createDirectory(at: pictures(id), withIntermediateDirectories: true) }
        for (name, url) in files {
            if fm.fileExists(atPath: url.path) {
                if let bytes = pngs[name], try Data(contentsOf: url) != bytes { throw Problem.changed }
            } else {
                guard let bytes = pngs[name], PageCapture.imageSize(bytes) != nil else { throw Problem.unavailablePicture }
                try bytes.write(to: url, options: .withoutOverwriting)
            }
        }
        let json = JSONStore<Easel>(id.uuidString + ".json", in: folder)
        guard json.saveNow(easel) else { throw Problem.writeFailed }
    }
}
