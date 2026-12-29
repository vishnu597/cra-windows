import CraCore
import Foundation
import UWP
import WindowsFoundation
import WinUI

/// The first-run onboarding (the Mac's ImportFlow and OnboardingSteps, after Dia 1.54): a cover
/// page, the default browser, the import, pinned tabs, the space's colour and an outro, on one
/// card over the first browser window. `Onboarding.Flow` (CraCore) decides which steps show and
/// their order; the window it sits over does the work through the closures. It can't be
/// cancelled, only finished: quitting halfway shows it again on the next launch.
///
/// The Privacy step sets the same Standard or Strict choice as Settings.
@MainActor
final class OnboardingView {
    static let width = 600.0
    static let height = 470.0
    private static let marginLeft = 44.0
    private static let marginTop = 38.0

    struct Source {
        let source: WindowsImportSource
        let profiles: [ChromiumProfile]
    }

    /// What one import did: its summary, and what its passwords and sign-ins did; or an error.
    enum ImportOutcome {
        case done(summary: String, credentials: String?)
        case failed(String)
        case cancelled
    }

    // Wired by the browser window.
    /// The import: the browser, whether its passwords and sign-ins come, and the extensions picked.
    var importData: (WindowsImportSource, ImportPlan, Bool, [ExtensionImport.Candidate]) -> ImportOutcome = { _, _, _, _ in .failed("") }
    private var preview: WinImportPreview?
    var importBookmarksFile: () -> ImportOutcome = { .cancelled }
    /// The browser's extensions, and the IDs Cra has already (left off the list).
    var extensionsOf: (WindowsImportSource) -> (candidates: [ExtensionImport.Candidate], installed: Set<String>) = { _ in ([], []) }
    /// Most visited sites from `source` (nil: any browser on this PC), as candidates and the ones
    /// ticked to start with; their icons go into the favicon cache.
    var pinCandidates: (WindowsImportSource?) -> (candidates: [Onboarding.PinCandidate], ticked: Set<String>) = { _ in
        (Onboarding.presetPins, [])
    }
    var pin: ([Onboarding.PinCandidate]) -> Void = { _ in }
    var chooseTheme: (Int) -> Void = { _ in }
    var blocking: () -> AdBlockingLevel? = { .standard }
    var setBlocking: (AdBlockingLevel?) -> Void = { _ in }
    private var blockingPicker: ComboBox?
    /// Make it yours' layout choice: Settings ▸ Tabs ▸ Address bar.
    var addressBar: () -> AddressBarPlacement = { .sidebar }
    var setAddressBar: (AddressBarPlacement) -> Void = { _ in }
    /// The default browser step's choices: make Cra the default (Windows' own page opens), and
    /// open it at sign-in. An error to show, or nil.
    var applySystemOptions: (Bool, Bool?) -> String? = { _, _ in nil }
    var finish: () -> Void = {}

    let root = Grid()
    /// The step on show, inside the card's margins; the first launch's intro plays over the whole card.
    private let page = Grid()
    private var intro: FirstLaunchIntroWin?
    /// The cover's parts, which the intro brings in (FirstLaunchIntro.Cover).
    private var cover: [(part: FrameworkElement, shown: (FirstLaunchIntro.Cover) -> Double)] = []
    private let body = StackPanel()
    private let footer = Grid()
    private var flow = Onboarding.Flow(offersDefaultBrowser: false, offersPrivacy: false, offersPinnedTabs: false)
    private(set) var step: Onboarding.Step = .cover
    private var sources: [Source] = []
    private var imported: WindowsImportSource?
    private var importResult: [String] = []
    /// The picked browser's extensions Cra doesn't have, to pick from before it imports (the
    /// Mac's ImportFlow Extensions step), with how many it has already.
    private var extensionChoice: (source: WindowsImportSource, offer: ExtensionImport.Offer)?
    private var extensionBoxes: [(id: String, box: CheckBox)] = []
    private var candidates: [Onboarding.PinCandidate] = []
    private var ticked: Set<String> = []
    private var chosenTheme: Int?
    private var systemError: String?
    private var wantsDefault = true
    private var loginChoice = LoginItemChoice()
    private var launchOnSignIn: () -> Bool = { false }
    private var wantsCredentials = true
    /// Built per step and held: a WinRT control made from Swift is only a wrapper, its click
    /// handler gone once nothing in Swift holds it.
    private var controls: [Control] = []
    private var primary: Button?
    private var pinTiles: [String: Button] = [:]
    private let favicons: Favicons

    private static let card = UI.brush(OnboardingTones.card)
    private static let row = UI.brush(OnboardingTones.row)
    private static let rowOn = UI.brush(OnboardingTones.picked)
    private static let ring = UI.brush(255, 255, 255)
    private static let bodyText = UI.brush("#B8B9C4")
    private static let white = UI.brush(255, 255, 255)
    private static let muted = UI.brush("#8F929E")

    init(favicons: Favicons = .shared) {
        self.favicons = favicons
        root.background = Self.card
        root.requestedTheme = .dark
        root.children.append(page)
        page.padding = Thickness(left: Self.marginLeft, top: Self.marginTop, right: 44, bottom: 28)
        for height in [UI.star, UI.auto] { page.rowDefinitions.append(UI.row(height)) }
        body.orientation = .vertical
        page.children.append(body)
        try? Grid.setRow(footer, 1)
        for width in [UI.auto, UI.star, UI.auto] { footer.columnDefinitions.append(UI.column(width)) }
        page.children.append(footer)
        root.keyDown.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            let key = Int32(truncatingIfNeeded: args.key.rawValue)
            if key == 0x1B, let intro = self.intro {  // Escape: the intro has no button for it
                intro.skip()
                args.handled = true
                return
            }
            guard key == 0x0D, let primary = self.primary else { return }  // Return
            if primary.isEnabled { self.pressPrimary() }
            args.handled = true
        }
    }

    /// Starts at the cover. `isDefaultBrowser` and `launchesAtLogin` set the default browser
    /// step's boxes (it shows only while Cra isn't the default). `playsIntro`: the first launch's intro comes before
    /// the cover, once `beginIntro()` says the card is on screen.
    func start(flow: Onboarding.Flow, sources: [Source], launchesAtLogin: @escaping () -> Bool, playsIntro: Bool) {
        self.flow = flow
        self.sources = sources
        wantsDefault = true
        loginChoice = LoginItemChoice()
        launchOnSignIn = launchesAtLogin
        show(.cover)
        guard playsIntro else { return }
        let intro = FirstLaunchIntroWin(mark: Self.markImage(size: 56, pixels: 512))
        intro.onFrame = { [weak self] in self?.reveal($0) }
        intro.onEnd = { [weak self] in self?.endIntro() }
        root.children.append(intro.root)
        self.intro = intro
        reveal(.hidden)
    }

    /// The card is on screen: the intro's clock starts.
    func beginIntro() { intro?.begin() }

    private func endIntro() {
        guard intro != nil else { return }
        intro = nil
        reveal(.shown)
        root.children.removeAtEnd()  // the intro, over the page
        focus()
    }

    /// The cover's parts as far in as the intro has them: up from 8 DIPs below as they fade in.
    private func reveal(_ c: FirstLaunchIntro.Cover) {
        for (part, shown) in cover {
            let v = shown(c)
            part.opacity = v
            let move = CompositeTransform()
            move.translateY = 8 * (1 - v)
            part.renderTransform = move
        }
    }

    /// Cra's mark in colour, `size` DIPs, from a picture `pixels` wide.
    private static func markImage(size: Double, pixels: Int) -> WinUI.Image? {
        guard let data = ShareCraSheet.markPNG(), let bitmap = Pixels.decode(data, side: pixels)?.bitmap() else { return nil }
        return UI.image(bitmap, size: size)
    }

    /// The step's main button takes the keyboard.
    func focus() {
        _ = try? primary?.focus(.programmatic)
    }

    // MARK: Steps

    private var primaryAction: () -> Void = {}

    /// Get Started is there, unseen, while the intro plays: it waits for the cover.
    private func pressPrimary() { if intro == nil { primaryAction() } }

    private func show(_ next: Onboarding.Step) {
        step = next
        body.children.clear()
        footer.children.clear()
        controls = []
        pinTiles = [:]
        extensionBoxes = []
        primary = nil
        switch next {
        case .cover: showCover()
        case .defaultBrowser: showDefaultBrowser()
        case .privacy: showPrivacy()
        case .importData: showImport()
        case .pinnedTabs: showPinnedTabs()
        case .personalization: showPersonalization()
        case .outro: showOutro()
        }
        focus()
    }

    private func advance() {
        guard let next = flow.next(after: step) else { return finish() }
        show(next)
    }

    private func showCover() {
        cover = []
        // The intro lands its mark on this one's place (FirstLaunchIntro.Place.windowsCard).
        let place = FirstLaunchIntro.Place.windowsCard.coverMark
        if let mark = Self.markImage(size: Double(place.width), pixels: 168) {
            mark.horizontalAlignment = .left
            mark.margin = Thickness(left: Double(place.minX) - Self.marginLeft, top: Double(place.minY) - Self.marginTop, right: 0, bottom: 0)
            body.children.append(mark)
            cover.append((mark, { $0.mark }))
        }
        let heading = title("A calmer way\nto browse", size: 34, top: 18)
        body.children.append(heading)
        cover.append((heading, { $0.title }))
        let words = paragraph("Cra is a browser with a sidebar instead of a tab strip. Spaces, pinned tabs, a command bar that learns, and an archive that tidies up after you.")
        body.children.append(words)
        cover.append((words, { $0.body }))
        setButtons(primary: "Get Started", back: false) { [weak self] in self?.advance() }
        if let primary { cover.append((primary, { $0.button })) }
    }

    private func showDefaultBrowser() {
        body.children.append(title("Make Cra your default browser"))
        body.children.append(paragraph("Links from other apps then open in Cra. Windows asks you to pick Cra yourself, in Settings ▸ Default apps."))
        let list = StackPanel()
        list.orientation = .vertical
        list.spacing = 10
        list.margin = Thickness(left: 0, top: 26, right: 0, bottom: 0)
        list.children.append(checkbox("Make Cra your default browser", on: wantsDefault) { [weak self] in self?.wantsDefault = $0 })
        let displayed = loginChoice.isOn(current: launchOnSignIn())
        list.children.append(checkbox("Open Cra when you sign in to Windows", on: displayed) { [weak self] on in
            guard let self else { return }
            // The checkbox reports its new value. A Startup Apps change since the last
            // redraw must not reverse the choice made here.
            if self.loginChoice.isOn(current: displayed) != on { self.loginChoice.toggle(current: displayed) }
        })
        body.children.append(list)
        if let systemError { body.children.append(paragraph(systemError)) }
        setButtons(primary: "Continue", back: true) { [weak self] in
            guard let self else { return }
            // After a refusal has been shown, Continue moves on instead of asking again.
            if self.systemError == nil,
               let error = self.applySystemOptions(self.wantsDefault, self.loginChoice.change(current: self.launchOnSignIn())) {
                self.systemError = error
                return self.show(.defaultBrowser)
            }
            self.advance()
        }
    }

    /// Dia's DisclosureView, as the Mac's PrivacyStep: the ad blocker. The Mac's second row,
    /// sharing usage stats, waits for a Windows sender (Cra sends nothing from Windows).
    private func showPrivacy() {
        body.children.append(title("Privacy in Cra,\nyou’re in control"))
        body.children.append(paragraph("Cra works fully signed out. Your spaces, tabs and archive are plain files on your PC."))
        let list = StackPanel()
        list.orientation = .vertical
        list.spacing = 4
        list.margin = Thickness(left: 0, top: 26, right: 0, bottom: 0)
        let levels: [AdBlockingLevel?] = [.standard, .strict, nil]
        let picker = ComboBox()
        blockingPicker = picker
        for title in ["Standard", "Strict", "Off"] { picker.items.append(L10n.lookup(title)) }
        picker.selectedIndex = Int32(levels.firstIndex(of: blocking()) ?? 0)
        picker.minWidth = 180
        try? AutomationProperties.setName(picker, L10n.tr("Block ads and trackers"))
        picker.selectionChanged.addHandler { [weak self, weak picker] _, _ in
            guard let self, let picker, levels.indices.contains(Int(picker.selectedIndex)) else { return }
            self.setBlocking(levels[Int(picker.selectedIndex)])
        }
        list.children.append(UI.text(L10n.tr("Block ads and trackers"), trimmed: false))
        list.children.append(picker)
        let caption = UI.text("Standard uses built-in lists. Strict adds EasyList, EasyPrivacy and extra page rules.",
                              size: 12, color: Self.muted, trimmed: false)
        caption.textWrapping = .wrap
        caption.margin = Thickness(left: 28, top: 0, right: 0, bottom: 0)
        list.children.append(caption)
        body.children.append(list)
        setButtons(primary: "Continue", back: true) { [weak self] in self?.advance() }
    }

    private func showImport() {
        body.children.append(title("Bring your stuff over"))
        if !importResult.isEmpty {
            for line in importResult { body.children.append(paragraph(line)) }
            setButtons(primary: "Continue", back: false) { [weak self] in self?.advance() }
            return
        }
        if let choice = extensionChoice { return showExtensions(choice) }
        if sources.isEmpty {
            body.children.append(paragraph("Cra didn’t find \(WindowsImportSource.names) data on this PC. You can choose a bookmarks HTML file instead."))
        }
        body.children.append(paragraph("Pick a browser or choose a bookmarks HTML file. Each profile comes over as a Space, with its bookmarks bar pinned and its open tabs in Today. Arc’s Spaces, favorites and archive come over as they are."))
        if !sources.isEmpty {
            let credentials = checkbox("Passwords and sign-ins", on: wantsCredentials) { [weak self] in self?.wantsCredentials = $0 }
            credentials.margin = Thickness(left: 0, top: 14, right: 0, bottom: 0)
            body.children.append(credentials)
        }
        let list = StackPanel()
        list.orientation = .vertical
        list.spacing = 6
        for choice in WindowsImportChoice.offered(sources.map(\.source)) {
            let profiles: [ChromiumProfile]
            if case .browser(let source) = choice { profiles = sources.first { $0.source == source }?.profiles ?? [] }
            else { profiles = [] }
            let button = sourceButton(choice, profiles: profiles)
            list.children.append(button)
            controls.append(button)
        }
        let scroll = ScrollViewer()
        scroll.maxHeight = 170
        scroll.margin = Thickness(left: 0, top: 16, right: 0, bottom: 0)
        scroll.content = list
        body.children.append(scroll)
        setButtons(primary: "Skip", back: true) { [weak self] in self?.advance() }
    }

    private func sourceButton(_ choice: WindowsImportChoice, profiles: [ChromiumProfile]) -> Button {
        let stack = StackPanel()
        stack.orientation = .vertical
        stack.children.append(UI.text(choice.name, size: 14, color: Self.white, trimmed: false))
        let detail = choice.detail(profiles: profiles.map(\.name))
        stack.children.append(UI.text(detail, size: 12, color: Self.muted, trimmed: true))
        let button = Button()
        button.content = stack
        button.horizontalAlignment = .stretch
        button.horizontalContentAlignment = .left
        button.padding = Thickness(left: 14, top: 9, right: 14, bottom: 9)
        button.background = Self.row
        button.clickMode = .release
        try? AutomationProperties.setName(button, "Import from \(choice.name)")
        button.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            switch choice {
            case .browser(let source): self.pick(source)
            case .bookmarksFile: self.showImportOutcome(self.importBookmarksFile())
            }
        }
        return button
    }

    /// A browser was picked: its extensions to pick from first, when it has any Cra doesn't, as
    /// Import from Another Browser does.
    private func pick(_ source: WindowsImportSource) {
        let browser = extensionsOf(source)
        let offer = ExtensionImport.offer(browser.candidates, installed: browser.installed)
        do {
            preview = try WinImportPreview(source)
        } catch {
            showImportOutcome(.failed((error as? LocalizedError)?.errorDescription ?? "Could not read the selected browser."))
            return
        }
        extensionChoice = (source, offer)
        show(.importData)
    }

    /// The extensions page: one box per extension, the ones on in the browser ticked; Back goes
    /// to the browsers again.
    private func showExtensions(_ choice: (source: WindowsImportSource, offer: ExtensionImport.Offer)) {
        body.children.append(title("Import from \(choice.source.name)", size: 16, top: 10))
        let list = StackPanel()
        list.orientation = .vertical
        list.spacing = 2
        if let preview { list.children.append(preview.root) }
        if !choice.offer.fresh.isEmpty { list.children.append(paragraph(ExtensionImport.offerWords(alreadyIn: choice.offer.alreadyIn))) }
        for e in choice.offer.fresh {
            let name = e.version.isEmpty ? e.name : "\(e.name) \(e.version)"
            let box = checkbox(e.isEnabled ? name : "\(name) (turned off)", on: choice.offer.ticked.contains(e.id)) { _ in }
            try? AutomationProperties.setName(box, e.name)
            list.children.append(box)
            extensionBoxes.append((e.id, box))
        }
        let scroll = ScrollViewer()
        scroll.maxHeight = 170
        scroll.margin = Thickness(left: 0, top: 14, right: 0, bottom: 0)
        scroll.content = list
        body.children.append(scroll)
        setButtons(primary: "Import", back: true, backAction: { [weak self] in
            self?.extensionChoice = nil
            self?.preview = nil
            self?.show(.importData)
        }) { [weak self] in
            guard let self else { return }
            let picked = Set(self.extensionBoxes.filter { $0.box.isChecked == true }.map(\.id))
            self.extensionChoice = nil
            self.runImport(choice.source, extensions: choice.offer.fresh.filter { picked.contains($0.id) })
        }
    }

    private func runImport(_ source: WindowsImportSource, extensions: [ExtensionImport.Candidate]) {
        guard let plan = preview?.selected else { return }
        preview = nil
        let outcome = importData(source, plan, wantsCredentials, extensions)
        if case .done = outcome { imported = source }
        showImportOutcome(outcome)
    }

    private func showImportOutcome(_ outcome: ImportOutcome) {
        switch outcome {
        case .cancelled: return
        case .done(let summary, let words):
            importResult = [summary] + (words.map { [$0] } ?? [])
        case .failed(let error):
            importResult = [error.isEmpty ? "Cra couldn’t import the selected data." : error]
        }
        show(.importData)
    }

    private func showPinnedTabs() {
        if candidates.isEmpty {
            let offered = pinCandidates(imported)
            candidates = offered.candidates
            ticked = offered.ticked
        }
        body.children.append(title("Pin the sites you use most"))
        body.children.append(paragraph("They go in your favorites at the top of the sidebar, one click away."))
        let grid = Grid()
        grid.margin = Thickness(left: 0, top: 20, right: 0, bottom: 0)
        grid.columnSpacing = 8
        grid.rowSpacing = 8
        let columns = 4
        for _ in 0..<columns { grid.columnDefinitions.append(UI.column(UI.star)) }
        for _ in 0..<((candidates.count + columns - 1) / columns) { grid.rowDefinitions.append(UI.row(UI.pixels(52))) }
        for (i, candidate) in candidates.enumerated() {
            let tile = pinTile(candidate)
            try? Grid.setColumn(tile, Int32(i % columns))
            try? Grid.setRow(tile, Int32(i / columns))
            grid.children.append(tile)
            controls.append(tile)
            pinTiles[candidate.host] = tile
        }
        body.children.append(grid)
        setButtons(primary: "Continue", back: true) { [weak self] in
            guard let self else { return }
            self.pin(self.candidates.filter { self.ticked.contains($0.host) })
            self.advance()
        }
    }

    private func pinTile(_ candidate: Onboarding.PinCandidate) -> Button {
        let on = ticked.contains(candidate.host)
        let stack = StackPanel()
        stack.orientation = .horizontal
        stack.spacing = 8
        if let key = FaviconKey.key(for: candidate.url), let bitmap = favicons.bitmap(forKey: key, onDark: true) {
            let image = UI.image(bitmap, size: 16)
            image.verticalAlignment = .center
            stack.children.append(image)
        }
        let name = UI.text(candidate.name, size: 13, color: Self.white, trimmed: true)
        name.verticalAlignment = .center
        stack.children.append(name)
        let button = Button()
        button.content = stack
        button.horizontalAlignment = .stretch
        button.verticalAlignment = .stretch
        button.horizontalContentAlignment = .left
        button.padding = Thickness(left: 12, top: 0, right: 8, bottom: 0)
        let tones = OnboardingTones.tile(picked: on)
        let ring = tones.ringed ? Self.ring : UI.clear
        button.background = UI.brush(tones.fill)
        button.borderBrush = ring
        let hover = UI.brush(tones.hoverFill)
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = button.resources.insert(key, hover) }
        for key in ["ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed"] { _ = button.resources.insert(key, ring) }
        button.borderThickness = Thickness(left: 1.5, top: 1.5, right: 1.5, bottom: 1.5)
        button.clickMode = .release
        try? AutomationProperties.setName(button, "\(on ? "Unpin" : "Pin") \(candidate.name)")
        button.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            if self.ticked.contains(candidate.host) { self.ticked.remove(candidate.host) } else { self.ticked.insert(candidate.host) }
            self.show(.pinnedTabs)
            if let again = self.pinTiles[candidate.host] { _ = try? again.focus(.programmatic) }
        }
        return button
    }

    private func showPersonalization() {
        body.children.append(title("Make it yours"))
        body.children.append(paragraph("Pick the colour that feels right for your space. You can change it later from the space’s menu."))
        let row = StackPanel()
        row.orientation = .horizontal
        row.spacing = 5
        row.margin = Thickness(left: 0, top: 28, right: 0, bottom: 0)
        for (i, theme) in SpaceTheme.presets.enumerated() {
            let swatch = swatch(theme, index: i)
            row.children.append(swatch)
            controls.append(swatch)
        }
        body.children.append(row)
        // Dia's tab layouts are Cra's two address bar places (Settings ▸ Tabs ▸ Address bar, #305).
        let ask = paragraph("Choose where the address bar goes:")
        ask.margin = Thickness(left: 0, top: 26, right: 0, bottom: 0)
        body.children.append(ask)
        let layouts = StackPanel()
        layouts.orientation = .horizontal
        layouts.spacing = 12
        layouts.margin = Thickness(left: 0, top: 10, right: 0, bottom: 0)
        for placement in AddressBarPlacement.allCases {
            let tile = layoutTile(placement)
            layouts.children.append(tile)
            controls.append(tile)
        }
        body.children.append(layouts)
        setButtons(primary: "Continue", back: true) { [weak self] in self?.advance() }
    }

    /// One of the two layouts: its name and where it puts the address bar, ringed when picked.
    private func layoutTile(_ placement: AddressBarPlacement) -> Button {
        let on = addressBar() == placement
        let words = StackPanel()
        words.orientation = .vertical
        words.spacing = 2
        words.children.append(UI.text(placement.title, size: 14, color: Self.white, trimmed: false))
        words.children.append(UI.text(placement.detail, size: 12, color: Self.muted, trimmed: false))
        let ring = Border()
        ring.child = words
        ring.width = 200
        ring.padding = Thickness(left: 14, top: 10, right: 14, bottom: 10)
        ring.background = on ? Self.rowOn : Self.row
        ring.borderBrush = on ? Self.ring : UI.clear
        ring.borderThickness = Thickness(left: 2, top: 2, right: 2, bottom: 2)
        ring.cornerRadius = CornerRadius(topLeft: 10, topRight: 10, bottomRight: 10, bottomLeft: 10)
        let button = Button()
        button.content = ring
        button.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        button.background = UI.clear
        button.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        button.clickMode = .release
        try? AutomationProperties.setName(button, "\(placement.title): the address bar \(placement.detail.lowercased())\(on ? ", chosen" : "")")
        button.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            self.setAddressBar(placement)
            self.show(.personalization)
            let i = SpaceTheme.presets.count + (AddressBarPlacement.allCases.firstIndex(of: placement) ?? 0)
            if i < self.controls.count { _ = try? self.controls[i].focus(.programmatic) }
        }
        return button
    }

    private func swatch(_ theme: SpaceTheme, index: Int) -> Button {
        let on = chosenTheme == index
        let dot = Border()
        dot.width = 34
        dot.height = 34
        dot.cornerRadius = CornerRadius(topLeft: 17, topRight: 17, bottomRight: 17, bottomLeft: 17)
        dot.background = UI.brush(theme.colors.last ?? theme.colors.first ?? "#808080")
        dot.borderBrush = UI.brush(theme.colors.first ?? "#808080")
        dot.borderThickness = Thickness(left: 5, top: 5, right: 5, bottom: 5)
        // The ring is drawn by a Border of its own: the button's own border belongs to its
        // pointer-over and pressed states (PR #38's PC test saw it grey).
        let ring = Border()
        ring.child = dot
        ring.padding = Thickness(left: 2, top: 2, right: 2, bottom: 2)
        ring.borderBrush = on ? Self.ring : UI.clear
        ring.borderThickness = Thickness(left: 2, top: 2, right: 2, bottom: 2)
        ring.cornerRadius = CornerRadius(topLeft: 21, topRight: 21, bottomRight: 21, bottomLeft: 21)
        let button = Button()
        button.content = ring
        button.padding = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        button.background = UI.clear
        button.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        button.cornerRadius = CornerRadius(topLeft: 21, topRight: 21, bottomRight: 21, bottomLeft: 21)
        button.clickMode = .release
        try? AutomationProperties.setName(button, "Theme colour \(index + 1)\(on ? ", chosen" : "")")
        button.click.addHandler { [weak self] _, _ in
            guard let self else { return }
            self.chosenTheme = index
            self.chooseTheme(index)
            self.show(.personalization)
            if index < self.controls.count { _ = try? self.controls[index].focus(.programmatic) }
        }
        return button
    }

    private func showOutro() {
        let t = title("Welcome to your new\nhome on the internet", size: 32, top: 70)
        t.horizontalAlignment = .center
        t.textAlignment = .center
        body.children.append(t)
        let tip = paragraph("Ctrl+T opens the command bar: type to search, open a tab or run any command.")
        tip.horizontalAlignment = .center
        tip.textAlignment = .center
        body.children.append(tip)
        setButtons(primary: "Start browsing", back: false, centred: true) { [weak self] in self?.finish() }
    }

    // MARK: Pieces

    private func checkbox(_ title: String, on: Bool, _ changed: @escaping (Bool) -> Void) -> CheckBox {
        let box = CheckBox()
        let label = UI.text(title, size: 14, color: Self.white, trimmed: false)
        label.textWrapping = .wrap
        box.content = label
        box.isChecked = on
        try? AutomationProperties.setName(box, title)
        box.click.addHandler { [weak box] _, _ in
            guard let box else { return }
            changed(box.isChecked == true)
        }
        controls.append(box)
        return box
    }

    /// The footer's buttons. Back goes to the step before, or does `backAction` when given.
    private func setButtons(primary title: String, back: Bool, centred: Bool = false, backAction: (() -> Void)? = nil,
                            _ action: @escaping () -> Void) {
        primaryAction = action
        let previous = flow.previous(before: step)
        if back, backAction != nil || previous != nil {
            let button = Button()
            button.content = UI.text(L10n.tr("Back"), trimmed: false)
            button.minWidth = 80
            button.clickMode = .release
            button.click.addHandler { [weak self] _, _ in
                if let backAction { backAction() } else if let previous { self?.show(previous) }
            }
            footer.children.append(button)
            controls.append(button)
        }
        let button = Button()
        button.content = UI.text(title, trimmed: false)
        button.minWidth = centred ? 220 : 120
        button.background = UI.brush(OnboardingTones.primary)
        button.foreground = Self.card
        let hover = UI.brush(OnboardingTones.primaryHover)
        for key in ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"] { _ = button.resources.insert(key, hover) }
        for key in ["ButtonForegroundPointerOver", "ButtonForegroundPressed"] { _ = button.resources.insert(key, Self.card) }
        button.clickMode = .release
        button.click.addHandler { [weak self] _, _ in self?.pressPrimary() }
        if centred {
            button.horizontalAlignment = .center
            try? Grid.setColumn(button, 1)
        } else {
            try? Grid.setColumn(button, 2)
        }
        footer.children.append(button)
        controls.append(button)
        primary = button
    }

    private func title(_ text: String, size: Double = 26, top: Double = 0) -> TextBlock {
        let t = UI.text(text, size: size, color: Self.white, trimmed: false)
        t.fontFamily = FontFamily("Georgia")
        t.textWrapping = .wrap
        t.margin = Thickness(left: 0, top: top, right: 0, bottom: 0)
        return t
    }

    private func paragraph(_ text: String) -> TextBlock {
        let t = UI.text(text, size: 14, color: Self.bodyText, trimmed: false)
        t.textWrapping = .wrap
        t.margin = Thickness(left: 0, top: 14, right: 0, bottom: 0)
        return t
    }
}
