import Foundation
import CraCore
import Testing

struct AppIconChoiceTests {
    /// Segments, Arc's icon set redrawn around Cra's C (upstream aa752f6e), then Cra's earlier alternates.
    @Test func presetsAreSegmentsThenArcsSetThenCrasAlternates() {
        #expect(AppIconChoice.presets.map(\.id) == ["segments", "original", "candy", "hologram", "neon", "fluted-glass", "schoolbook",
                                                     "colorful", "canary", "early-birds", "midnight", "mono", "violet"])
        #expect(AppIconChoice.presets.map(\.name) == ["Segments", "Original", "Candy", "Hologram", "Neon", "Fluted Glass", "Schoolbook",
                                                       "Colorful", "Canary", "Early Birds", "Midnight", "Mono", "Violet"])
        #expect(AppIconChoice.presets.first?.id == AppIconChoice.defaultID)
        #expect(AppIconChoice.storageKey == "appIcon")
    }

    @Test func storedChoiceResolves() {
        #expect(AppIconChoice.resolved(stored: nil, hasCustom: false) == "segments")
        #expect(AppIconChoice.resolved(stored: "violet", hasCustom: false) == "violet")
        #expect(AppIconChoice.resolved(stored: "custom", hasCustom: true) == "custom")
        #expect(AppIconChoice.resolved(stored: "custom", hasCustom: false) == "segments", "the image was removed")
        #expect(AppIconChoice.resolved(stored: "neon", hasCustom: false) == "neon")
        #expect(AppIconChoice.resolved(stored: "aurora", hasCustom: true) == "segments", "a name this version doesn't know")
    }

    @Test func bundledFilesAreThePresetsPictures() {
        #expect(AppIconChoice.bundledFile("mono") == "app-icons/mono.png")
        #expect(AppIconChoice.bundledFile("custom") == nil)
        #expect(AppIconChoice.bundledFile("neon") == "app-icons/neon.png")
        #expect(AppIconChoice.bundledFile("aurora") == nil)
    }

    /// Settings ▸ Icon on Windows (#1399): every mark on every background can be picked and stays picked.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func composedIconsResolveAndHavePictures() {
        #expect(AppIconChoice.resolved(stored: "mono-amber", hasCustom: false) == "mono-amber")
        #expect(AppIconChoice.resolved(stored: "violet-auto", hasCustom: false) == "violet-auto")
        #expect(AppIconChoice.resolved(stored: "candy", hasCustom: false) == "candy")
        #expect(AppIconChoice.bundledFile("original-coral") == "app-icons/original-coral.png")
        #expect(AppIconChoice.bundledFile("mono-auto", systemIsDark: false) == "app-icons/mono-sand.png")
        #expect(AppIconChoice.bundledFile("mono-auto", systemIsDark: true) == "app-icons/mono-midnight.png")
        #expect(AppIconChoice.bundledFile("segments-auto", systemIsDark: true) == "app-icons/midnight.png")
        #expect(AppIconChoice.bundledFile("segments-auto", systemIsDark: false) == "app-icons/segments.png")
        #expect(AppIconChoice.readyMade.map(\.id) == ["candy", "hologram", "neon", "fluted-glass", "schoolbook", "colorful",
                                                     "canary", "early-birds"])
        #expect(AppIconChoice.name(of: "mono-amber") == "Mono on Amber")
        #expect(AppIconChoice.name(of: "midnight") == "Midnight")
        #expect(AppIconChoice.name(of: "neon") == "Neon")
        #expect(AppIconChoice.name(of: "custom") == "Your own icon")
        // Every composed icon but the Auto ones, which show another's, has a picture on Windows or the Mac.
        #expect(AppIconComposition.ids.filter { !$0.hasSuffix("-auto") }.count == 32)
    }

    /// Every icon Settings lets Windows pick has a picture beside Cra.exe: the Mac's in resources/app-icons, the
    /// pairs the Mac draws at build time in Windows/Resources/app-icons (Windows/scripts/make-composed-app-icons.mjs).
    @Test func everyPickHasAPictureOnWindows() {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let ids = AppIconComposition.ids.flatMap { id in [false, true].compactMap { AppIconChoice.bundledFile(id, systemIsDark: $0) } }
            + AppIconChoice.readyMade.compactMap { AppIconChoice.bundledFile($0.id) }
        for file in Set(ids) {
            let name = String(file.split(separator: "/").last ?? "")
            let found = ["resources/app-icons", "Windows/Resources/app-icons"].contains {
                FileManager.default.fileExists(atPath: root.appendingPathComponent("\($0)/\(name)").path)
            }
            #expect(found, "\(name) has no picture")
        }
    }

    @Test func anAutoTileIsHalfLightHalfDark() {
        let light: [UInt8] = Array(repeating: 1, count: 4 * 4 * 2)
        let dark: [UInt8] = Array(repeating: 2, count: 4 * 4 * 2)
        let row: [UInt8] = Array(repeating: 1, count: 8) + Array(repeating: 2, count: 8)
        #expect(AppIconChoice.halved(light: light, dark: dark, width: 4) == row + row)
        #expect(AppIconChoice.halved(light: light, dark: [1], width: 4) == nil)
    }
}
