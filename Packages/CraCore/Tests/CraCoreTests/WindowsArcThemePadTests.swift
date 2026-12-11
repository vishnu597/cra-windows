import CraCore
import Foundation
import Testing

/// #1330 on Windows: the editor's pad for a space imported from Arc comes from Arc for Windows' StorableSidebar.json,
/// in its package's LocalCache\Local\Arc folder under %LOCALAPPDATA%.
struct WindowsArcThemePadTests {
    private static func folders(withSidebar data: Data?) throws -> WindowsImportSource.Folders {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("arc-pad-\(UUID().uuidString)", isDirectory: true)
        let local = root.appendingPathComponent("Local", isDirectory: true)
        let arc = local.appendingPathComponent("Packages/TheBrowserCompany.Arc_ttt1ap7aakyb4/LocalCache/Local/Arc", isDirectory: true)
        try FileManager.default.createDirectory(at: arc, withIntermediateDirectories: true)
        if let data { try data.write(to: arc.appendingPathComponent("StorableSidebar.json")) }
        return WindowsImportSource.Folders(local: local, roaming: root.appendingPathComponent("Roaming", isDirectory: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1330"))
    func anImportedSpaceOpensOnArcsDots() throws {
        let folders = try Self.folders(withSidebar: try ArcThemePadTests.sidebarFile())
        let imported = try #require(ArcThemeImport.theme(from: ArcThemePadTests.space("gradientVibrantLight")))
        #expect(WindowsImportSource.arcThemePad(for: imported, in: folders) == ArcThemePadTests.arcPads[0].pad)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1330"))
    func otherThemesAndAMissingArcKeepTheirOwnPad() throws {
        let imported = try #require(ArcThemeImport.theme(from: ArcThemePadTests.space("gradientVibrantLight")))
        // No StorableSidebar.json in Arc's folder.
        #expect(WindowsImportSource.arcThemePad(for: imported, in: try Self.folders(withSidebar: nil)) == nil)
        let folders = try Self.folders(withSidebar: try ArcThemePadTests.sidebarFile())
        // An editor theme keeps its pad; one colour has its one dot.
        var edited = imported
        edited.key = ["#F8D558"]
        #expect(WindowsImportSource.arcThemePad(for: edited, in: folders) == nil)
        let solid = try #require(ArcThemeImport.theme(from: ArcThemePadTests.space("solidBlueDark")))
        #expect(WindowsImportSource.arcThemePad(for: solid, in: folders) == nil)
    }
}
