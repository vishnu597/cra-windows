import CraCore
import Foundation
import Observation
import WinUI

/// Favicons keyed by tab, section and host (FaviconKey): the Mac's FaviconCache. Chromium hands over PNG bytes
/// (CraCEFWin.h's favicon_loaded); they are kept in memory and in the data folder's Favicons
/// folder under the Mac's file names, so the sidebar shows them on launch before any tab has
/// loaded (Arc: SidebarItemsFaviconCache).
@MainActor
@Observable
final class Favicons {
    static let shared = Favicons()

    /// Library and the Spaces overview have aggregate revision keys. Ordinary
    /// rows subscribe only to the paths they had to consult, up to the first hit.
    private(set) var revision = 0
    @MainActor @Observable
    fileprivate final class Signal { var revision = 0 }

    @ObservationIgnored private var signals: [String: Signal] = [:]
    @ObservationIgnored private var icons: [String: Icon] = [:]
    @ObservationIgnored private var missing: Set<String> = []
    @ObservationIgnored private var check = FaviconStoreCheck()
    private static let writes = DispatchQueue(label: "cra.windows.favicons", qos: .utility)

    /// One icon and the bitmaps drawn from it.
    @MainActor
    private final class Icon {
        let pixels: Pixels
        /// A one-colour gray glyph (GitHub's octocat): true when dark, false when light.
        let glyphIsDark: Bool?
        /// The logo's colours clockwise from the top (FavoriteSelectionTint.sample), for the open
        /// favorite's outline.
        let selectionColors: [String]
        var original: WriteableBitmap?
        /// The glyph in the sidebar's text colour, by whether the sidebar is dark.
        var tinted: [Bool: WriteableBitmap] = [:]

        init(pixels: Pixels, glyphIsDark: Bool?, selectionColors: [String]) {
            self.pixels = pixels
            self.glyphIsDark = glyphIsDark
            self.selectionColors = selectionColors
        }
    }

    static let folder: URL = {
        let u = WinPaths.supportDir.appendingPathComponent("Favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    func has(_ key: String?) -> Bool {
        guard let key else { return false }
        return exact(key) != nil
    }

    /// What to draw for `key` on a fill that is dark or light: the icon, or a one-colour glyph
    /// of the fill's own tone redrawn in white or black so it doesn't vanish (FaviconView).
    func bitmap(forKey key: String?, onDark dark: Bool) -> WriteableBitmap? {
        guard let icon = icon(key) else { return nil }
        if icon.glyphIsDark == dark {
            if let b = icon.tinted[dark] { return b }
            let ink: UInt8 = dark ? 255 : 0
            let b = icon.pixels.tinted(r: ink, g: ink, b: ink, opacity: dark ? 0.92 : 0.85).bitmap()
            icon.tinted[dark] = b
            return b
        }
        if icon.original == nil { icon.original = icon.pixels.bitmap() }
        return icon.original
    }

    /// The logo's colours for the open favorite's outline (the Mac's FaviconCache.selectionColors);
    /// nil before the icon has loaded.
    func selectionColors(forKey key: String?) -> [String]? {
        icon(key)?.selectionColors
    }

    func store(png: Data, forKey key: String, persist: Bool = true) {
        store(png: png, forKeys: [key], persist: persist)
    }

    /// Decode once per report and share the bitmap across a tab, its section, port
    /// and host. Compare premultiplied pixels so re-encoded PNGs don't repaint.
    func store(png: Data, forKeys keys: [String], persist: Bool) {
        guard let first = keys.first,
              let pixels = Pixels.decode(png, fitting: Self.maximumSide(first)) else { return }
        let fingerprint = Self.fingerprint(pixels)
        var fresh: Icon?
        var files: [(URL, Bool)] = []
        for key in keys {
            let change = check.report(fingerprint, forKey: key, persist: persist)
            if change == .store {
                let next = fresh ?? Self.makeIcon(png, key: key, pixels: pixels)
                fresh = next
                icons[key] = next
                missing.remove(key)
                signals[key]?.revision &+= 1
            }
            if persist {
                let file = Self.folder.appendingPathComponent(FaviconKey.fileName(key))
                files.append((file, change == .none))
            }
        }
        if fresh != nil { revision &+= 1 }
        guard !files.isEmpty else { return }
        // A previous write may have failed. Retry a missing file even on a repeat,
        // in report order so an earlier download cannot replace a newer one.
        Self.writes.async { [files] in
            var encoded: Data?
            for (file, onlyMissing) in files {
                if onlyMissing && FileManager.default.fileExists(atPath: file.path) { continue }
                if encoded == nil { encoded = pixels.png ?? png }
                try? encoded?.write(to: file, options: .atomic)
            }
        }
    }

    /// A pick from Change Icon…'s picker (#640) as a custom icon under a fresh key
    /// (TabCustomIcon): an emoji or a symbol drawn into a 256 pixel picture, or the picture
    /// itself fitted to one. nil for Remove, and for what can't be drawn.
    func importCustomIcon(_ picked: SpaceIcon) -> String? {
        guard let prefix = TabCustomIcon.keyPrefix(for: picked) else { return nil }
        let pixels: Pixels?
        switch picked {
        case .emoji(let e): pixels = Pixels.emoji(e, side: 256)
        case .symbol(let name): pixels = WinGlyph.known(name).flatMap { Pixels.symbol($0, side: 256) }
        case .image(let data): pixels = Pixels.decode(data, side: 256)
        case .none: pixels = nil
        }
        guard let png = pixels?.png else { return nil }
        let key = prefix + UUID().uuidString.lowercased()
        store(png: png, forKey: key)
        return key
    }

    /// A custom icon nothing uses any more: out of memory and off the disk. A site's icon stays.
    func removeCustomIcon(_ key: String) {
        guard key.hasPrefix(TabCustomIcon.imagePrefix) else { return }
        icons[key] = nil
        missing.insert(key)
        check.forget(key)
        signals[key]?.revision &+= 1
        revision &+= 1
        let file = Self.folder.appendingPathComponent(FaviconKey.fileName(key))
        Self.writes.async { try? FileManager.default.removeItem(at: file) }
    }

    private func icon(_ key: String?) -> Icon? {
        guard let key else { return nil }
        for candidate in FaviconKey.chain(of: key) {
            if let hit = exact(candidate) { return hit }
        }
        return nil
    }

    private func exact(_ key: String) -> Icon? {
        let signal = signals[key] ?? Signal()
        signals[key] = signal
        _ = signal.revision
        if let icon = icons[key] { return icon }
        guard !missing.contains(key) else { return nil }
        let file = Self.folder.appendingPathComponent(FaviconKey.fileName(key))
        guard let png = try? Data(contentsOf: file),
              let pixels = Pixels.decode(png, fitting: Self.maximumSide(key)) else {
            if missing.count >= 8192 { missing.removeAll(keepingCapacity: true) }
            missing.insert(key)
            return nil
        }
        let icon = Self.makeIcon(png, key: key, pixels: pixels)
        _ = check.report(Self.fingerprint(pixels), forKey: key, persist: true)
        icons[key] = icon
        return icon
    }

    private static func maximumSide(_ key: String) -> Int {
        key.hasPrefix(TabCustomIcon.imagePrefix) ? 256 : 64
    }

    private static func fingerprint(_ pixels: Pixels) -> Data {
        var bytes = Data(pixels.bgra)
        withUnsafeBytes(of: UInt32(pixels.width).littleEndian) { bytes.append(contentsOf: $0) }
        return Data(SHA256Hash.digest(bytes))
    }

    private static func makeIcon(_ png: Data, key: String, pixels: Pixels) -> Icon {
        // Custom icons (the Mac's "custom-…" keys) are drawn as picked, but for a picked symbol,
        // which turns light on a dark fill as a site's dark glyph does (TabCustomIcon.followsTheme).
        let small = Pixels.decode(png, side: 32)
        let drawnAsPicked = key.hasPrefix(TabCustomIcon.imagePrefix) && !TabCustomIcon.followsTheme(key: key)
        let tone = drawnAsPicked ? nil : small.flatMap { FaviconTone.glyphIsDark(rgba: $0.rgba) }
        // At 16 pixels, as the Mac samples it.
        let colors = Pixels.decode(png, side: 16).map { FavoriteSelectionTint.sample(rgba: $0.rgba, width: $0.width, height: $0.height) } ?? []
        return Icon(pixels: pixels, glyphIsDark: tone, selectionColors: colors)
    }
}
