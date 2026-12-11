import CraCore
import Foundation
import WindowsFoundation
import WinUI

/// A live folder plugin's icon as the Mac draws it, a template in the row's glyph colour
/// (FolderEmblem's .template, FaviconView.showPluginMark): XAML draws SVG as written, so the colour
/// goes into a copy of the file (LiveFolderPluginIconTint), one per plugin and colour, kept for the run.
@MainActor
enum LiveFolderPluginIcons {
    private static var sources: [String: WinUI.SvgImageSource] = [:]
    private static let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Cra-plugin-icons-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)

    /// The icon of the plugin behind `live`, in white or black (`light`), nil when it has none Cra can draw.
    static func source(for live: LiveFolderData, light: Bool) -> WinUI.SvgImageSource? {
        guard let entry = LiveFolderPluginStore.shared.entry(for: live) else { return nil }
        return source(entry, light: light)
    }

    static func source(_ entry: LiveFolderPluginStore.Entry, light: Bool) -> WinUI.SvgImageSource? {
        guard entry.icon.pathExtension.lowercased() == "svg" else { return nil }
        let id = entry.package.manifest.id
        let hex = light ? "#FFFFFF" : "#000000"
        let key = "\(id)|\(entry.package.manifest.version)|\(hex)"
        if let made = sources[key] { return made }
        guard let text = try? String(contentsOf: entry.icon, encoding: .utf8) else { return nil }
        let file = folder.appendingPathComponent("\(id)-\(light ? "white" : "black").svg")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(LiveFolderPluginIconTint.svg(text, hex: hex).utf8).write(to: file, options: .atomic)
        } catch {
            print("Cra: plugin icon \(id) could not be written: \(error)")
            return nil
        }
        let source = WinUI.SvgImageSource(WindowsFoundation.Uri(file.absoluteString))
        source.openFailed.addHandler { _, _ in print("Cra: plugin icon \(id) could not be drawn") }
        sources[key] = source
        return source
    }
}
