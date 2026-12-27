import Foundation

/// The app icons Settings ▸ General offers (Arc's Icon tab, GitHub #372): Cra's own set, each a
/// 512 px picture in resources/app-icons named by its id, and on the Mac an image of the user's
/// own. Which one is picked lives in the app's preferences under `storageKey` (the Mac's
/// defaults, Windows' HKCU\Software\Cra), not in the data folder.
public enum AppIconChoice {
    public struct Option: Identifiable, Equatable, Sendable {
        public let id: String
        private let englishName: String
        public var name: String { L10n.lookup(englishName) }

        public init(id: String, name: String) {
            self.id = id
            englishName = name
        }
    }

    /// Segments: the icon the app is built with (AppIcon.icns, Cra.ico).
    public static let defaultID = "segments"
    public static let customID = "custom"
    public static let storageKey = "appIcon"

    /// Segments, then Arc's own icon set in Arc's order (its AppIcon cases: original, candy, hologram, neon,
    /// flutedGlass, schoolbook, colorful, and the canary and Early Birds channel icons), redrawn around Cra's C
    /// by Provok (github.com/mat-up/cra-icons, MIT; sources in brand/arc-icons), then Cra's earlier alternates.
    public static let presets = [
        Option(id: defaultID, name: "Segments"),
        Option(id: "original", name: "Original"),
        Option(id: "candy", name: "Candy"),
        Option(id: "hologram", name: "Hologram"),
        Option(id: "neon", name: "Neon"),
        Option(id: "fluted-glass", name: "Fluted Glass"),
        Option(id: "schoolbook", name: "Schoolbook"),
        Option(id: "colorful", name: "Colorful"),
        Option(id: "canary", name: "Canary"),
        Option(id: "early-birds", name: "Early Birds"),
        Option(id: "midnight", name: "Midnight"),
        Option(id: "mono", name: "Mono"),
        Option(id: "violet", name: "Violet"),
    ]

    /// The pictures that aren't a mark on a background (`AppIconComposition`, #1399): Arc's own icon set in Arc's
    /// order, redrawn around Cra's C, as the Mac's AppIconManager lists them under Settings ▸ Icon ▸ Ready-made.
    public static let readyMade = [
        Option(id: "candy", name: "Candy"),
        Option(id: "hologram", name: "Hologram"),
        Option(id: "neon", name: "Neon"),
        Option(id: "fluted-glass", name: "Fluted Glass"),
        Option(id: "schoolbook", name: "Schoolbook"),
        Option(id: "colorful", name: "Colorful"),
        Option(id: "canary", name: "Canary"),
        Option(id: "early-birds", name: "Early Birds"),
    ]

    /// An icon that can be picked: every mark on every background (whose ids include the five that shipped before,
    /// so a stored Midnight, Mono or Violet is still known), a ready-made picture, or one of `presets`.
    public static func isPreset(_ id: String) -> Bool {
        AppIconComposition.ids.contains(id) || readyMade.contains { $0.id == id } || presets.contains { $0.id == id }
    }

    /// What Settings calls an icon, as the Mac's AppIconManager names it; nil for an id it doesn't know.
    public static func name(of id: String) -> String? {
        if id == customID { return "Your own icon" }
        return AppIconComposition.name(of: id) ?? readyMade.first { $0.id == id }?.name
            ?? presets.first { $0.id == id }?.name
    }

    /// The icon to show for what was stored: a preset's id (a mark on a background included), the user's own while
    /// there is one, else Segments (nothing stored, a name a later version dropped, a custom icon since removed).
    public static func resolved(stored: String?, hasCustom: Bool) -> String {
        guard let stored else { return defaultID }
        if isPreset(stored) { return stored }
        return stored == customID && hasCustom ? customID : defaultID
    }

    /// The bundled picture of a preset, relative to the app's resources; nil for the user's own. A pick on the Auto
    /// background is the picture of the icon it shows now (`AppIconComposition.shown`): its mark on sand in Light,
    /// on midnight in Dark.
    public static func bundledFile(_ id: String, systemIsDark: Bool = false) -> String? {
        guard isPreset(id) else { return nil }
        return "app-icons/\(AppIconComposition.shown(id, systemIsDark: systemIsDark)).png"
    }

    /// An Auto pick's tile, as the Mac's Settings draws it: the left half of `light` (its icon in Light) and the
    /// right half of `dark`, both `width` pixels wide with 4 bytes a pixel. Nil when the two aren't the same size.
    public static func halved(light: [UInt8], dark: [UInt8], width: Int) -> [UInt8]? {
        guard width > 0, light.count == dark.count, light.count % (width * 4) == 0 else { return nil }
        var out = light
        let row = width * 4, half = width / 2 * 4
        for start in stride(from: 0, to: out.count, by: row) {
            out.replaceSubrange(start + half ..< start + row, with: dark[start + half ..< start + row])
        }
        return out
    }
}
