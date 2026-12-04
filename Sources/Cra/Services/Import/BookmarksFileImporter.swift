import Foundation

// The app's export envelope stays shared with Safari; the file format is read in CraCore,
// so Mac and Windows import exactly the same bookmarks, folder order and skipped addresses.
enum BookmarksFileImporter {
    static func read(_ url: URL) throws -> SafariExport {
        SafariExport(plan: try BookmarksFileImport.read(url), logins: [], topSites: [])
    }
}
