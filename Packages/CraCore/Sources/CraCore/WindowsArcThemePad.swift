import Foundation

extension WindowsImportSource {
    /// The theme editor's pad for a space imported from Arc for Windows (#1330): the dots Arc's own editor shows, from
    /// the StorableSidebar.json in Arc's package folder (ArcThemeImport.pad, as the Mac's ArcImporter.pad reads Arc's
    /// support folder). nil for a theme with its own pad or one colour, when Arc isn't installed, or when none of its
    /// spaces imports with these colours. Read when the editor opens, never at launch.
    public static func arcThemePad(for theme: SpaceTheme, in folders: Folders) -> ThemePad? {
        guard theme.key == nil, !theme.solid, let dir = arc.folder(in: folders),
              let data = try? Data(contentsOf: dir.appendingPathComponent("StorableSidebar.json")) else { return nil }
        return ArcThemeImport.pad(for: theme, inSidebar: data)
    }
}
