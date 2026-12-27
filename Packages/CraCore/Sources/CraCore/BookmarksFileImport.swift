import Foundation

public enum BookmarksFileImportError: LocalizedError, Equatable {
    case unsupported, invalid, empty

    public var errorDescription: String? {
        switch self {
        case .unsupported: return L10n.tr("Please select a bookmarks .html file.")
        case .invalid: return L10n.tr("The selected file is invalid. Please try again.")
        case .empty: return L10n.tr("The file has no bookmarks in it. Please try another one.")
        }
    }
}

/// An explicitly chosen export from Chrome, Edge, Arc, Firefox or Safari: bookmarks only,
/// in one new space. Reading this file never inspects a browser profile (#928).
public enum BookmarksFileImport {
    /// A cancelled picker has no plan, so both import entry points leave the sidebar alone.
    public static func readSelection(_ url: URL?) throws -> ImportPlan? {
        try url.map { try read($0) }
    }

    public static func read(_ url: URL) throws -> ImportPlan {
        guard ["html", "htm"].contains(url.pathExtension.lowercased()) else { throw BookmarksFileImportError.unsupported }
        guard let data = try? Data(contentsOf: url),
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw BookmarksFileImportError.invalid
        }
        var skipped: [ImportSkip] = []
        let (favorites, folders) = BookmarksHTML.bookmarks(html: html, barLeads: true, skip: { skipped.append($0) })
        let pinned = favorites + folders
        guard !pinned.isEmpty else { throw BookmarksFileImportError.empty }
        var plan = ImportPlan(source: "Bookmarks File")
        plan.spaces.append(ImportedSpace(title: L10n.tr("Bookmarks"), emoji: "🔖", theme: nil, pinned: pinned, skipped: skipped))
        return plan
    }
}
