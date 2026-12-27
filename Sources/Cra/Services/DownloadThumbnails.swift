import AppKit
import CraEngine
import Observation
import QuickLookThumbnailing

extension DownloadHistory {
    static let shared: DownloadHistory = {
        let history = DownloadHistory(file: JSONStore("downloads.json"), whereFroms: readWhereFroms, clock: LiveScheduler.shared)
        history.downloadsFolder = { DownloadsFolder.current.path }
        return history
    }()

    nonisolated static func readWhereFroms(_ path: String) -> [String] {
        let name = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0, size < 64 * 1024 else { return [] }
        var data = Data(count: size)
        let got = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        guard got == size else { return [] }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String] ?? []
    }

    /// Quick Look thumbnails by path, made on demand (DownloadThumbnails).
    var thumbnails: [String: NSImage] { DownloadThumbnails.shared.images }

    func thumbnail(for path: String) -> NSImage? { DownloadThumbnails.shared.thumbnail(for: path) }

    /// Pauses, resumes or cancels a download still in progress; Chromium's next report shows it.
    func control(_ id: UInt32, _ action: CraDownloadControl) {
        guard CraEngineRuntime.controlDownload(id, action: action) else {
            CraLog.note("download control: no download in progress by that id")
            return
        }
        CraLog.note("download control: \(["pause", "resume", "cancel"][action.rawValue])")
    }

    /// Arc's Move to Trash: the file goes to the Bin, the row with it.
    func moveToTrash(_ entry: Entry) {
        NSWorkspace.shared.recycle([URL(fileURLWithPath: entry.path)]) { [weak self] _, error in
            guard error == nil else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.fileTrashed(entry)
                }
            }
        }
    }
}

/// The downloads list's Quick Look thumbnails, by path.
@MainActor
@Observable
final class DownloadThumbnails {
    static let shared = DownloadThumbnails()

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private var thumbnailOrder: [String] = []
    private static let thumbnailLimit = 600

    func thumbnail(for path: String) -> NSImage? {
        if let image = images[path] { return image }
        load(path)
        return nil
    }

    private func load(_ path: String) {
        guard !loading.contains(path) else { return }
        loading.insert(path)
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 40, height: 40),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            let image = thumbnail?.nsImage
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(path)
                self.images[path] = image ?? NSWorkspace.shared.icon(forFile: path)
                self.thumbnailOrder.append(path)
                while self.thumbnailOrder.count > Self.thumbnailLimit { self.images[self.thumbnailOrder.removeFirst()] = nil }
            }
        }
    }
}
