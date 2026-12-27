import AppKit
import UniformTypeIdentifiers

/// Settings ▸ Advanced ▸ Export…: asks where to save CraCore's `BookmarksExport` file.
enum SidebarExport {
    @MainActor
    static func bookmarksHTML(_ store: SidebarStore, date: Date = Date()) -> String {
        BookmarksExport.html(store, exportedOn: date.formatted(date: .long, time: .shortened))
    }

    /// Asks where to save, then writes the file. `window` hosts the panel as a sheet.
    @MainActor
    static func run(_ store: SidebarStore, in window: NSWindow?) {
        let panel = NSSavePanel()
        panel.title = L10n.tr("Export Spaces")
        panel.message = L10n.tr("Spaces, favorites and pinned tabs, as a bookmarks file any browser can import.")
        panel.nameFieldStringValue = BookmarksExport.fileName(at: Date())
        panel.allowedContentTypes = [.html]
        panel.canCreateDirectories = true
        let html = bookmarksHTML(store)
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try html.write(to: url, atomically: true, encoding: .utf8)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                DispatchQueue.main.async { AppDialog(error: error).runModal(over: window ?? AppDialog.parentWindow) }
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    /// Arc's Settings ▸ Advanced ▸ Export Data (GitHub #1200): every space and its tabs in Arc's Markdown
    /// (ArcDataExport). Arc's panel is a plain sheet on the Settings window, no title or message, offering
    /// its file name with the extension hidden, and nothing shows once it is saved. A scenario
    /// (CRA_TEST_EXPORT_DATA) gets the file in its own data folder, as data-export.md, instead of the panel.
    @MainActor
    static func runDataExport(_ store: SidebarStore, in window: NSWindow?) {
        let text = ArcDataExport.markdown(store.document)
        let env = ProcessInfo.processInfo.environment
        if env["CRA_TEST_EXPORT_DATA"] == "1", env["CRA_DATA_DIR"]?.isEmpty == false {
            write(text, to: AppPaths.file("data-export.md"), over: window)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ArcDataExport.fileName
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.isExtensionHidden = true
        panel.canCreateDirectories = true
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            write(text, to: url, over: window)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    @MainActor
    private static func write(_ text: String, to url: URL, over window: NSWindow?) {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            CraLog.note("data export: \(text.utf8.count) bytes to \(url.lastPathComponent)")
        } catch {
            DispatchQueue.main.async { AppDialog(error: error).runModal(over: window ?? AppDialog.parentWindow) }
        }
    }
}
