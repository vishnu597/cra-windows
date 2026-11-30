import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var openedURLs: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        openedURLs.append(contentsOf: urls)
    }
}

/// App policies tested without browser windows or Chromium.
@main
enum PolicyTests {
    private static var checks = 0

    @MainActor
    static func main() throws {
        extensionLaunch()
        sidebarWheel()
        sidebarShiftWheel()
        featureFlags()
        liveScheduler()
        try webHandoff()
        try defaultBrowserPicker()
        try openWithPDF()
        try iPhoneDefaultBrowser()
        try iPhoneWebContentLoadsHTTP()
        print("Policies: \(checks) checks passed")
    }

    // promise: #746
    private static func sidebarWheel() {
        func event(_ unit: CGScrollEventUnit, x: Int32, y: Int32 = 0, phase: NSEvent.Phase = [],
                   momentum: Int64 = 0) -> NSEvent {
            let wheel = CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!
            wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            wheel.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return NSEvent(cgEvent: wheel)!
        }

        var wheel = WheelSpaceSwitch()
        // Smoothing divides a side-wheel flick into small, phase-less pixel events.
        let flick = event(.pixel, x: -5)
        let steps = (0..<3).compactMap { frame in
            flick.sidebarWheelLines.map { wheel.step(dx: $0, inverted: false, at: 1 + Double(frame) * 0.01) }
        }
        expect(steps == [0, 0, 1], "a smoothed sideways flick accumulates in lines and switches one space")
        expect(event(.line, x: 2).sidebarWheelLines == 2, "a line wheel keeps its distance and direction")
        expect(event(.pixel, x: 0, y: 5).sidebarWheelLines == nil, "vertical smoothing scrolls the list")
        expect(event(.pixel, x: 5, phase: .changed).sidebarWheelLines == nil, "the trackpad swipe owns its phases")
        expect(event(.pixel, x: 5, momentum: 1).sidebarWheelLines == nil, "momentum cannot start a wheel switch")
    }

    // promise: #925
    private static func sidebarShiftWheel() {
        // Recent macOS versions turn a synthetic Shift wheel sideways before delivery.
        // Model the line event reported on macOS 15, where the vertical delta was left intact.
        final class VerticalWheel: NSEvent {
            var shift = false
            override var hasPreciseScrollingDeltas: Bool { false }
            override var scrollingDeltaX: CGFloat { 0 }
            override var scrollingDeltaY: CGFloat { -2 }
            override var modifierFlags: NSEvent.ModifierFlags { shift ? .shift : [] }
            override var phase: NSEvent.Phase { [] }
            override var momentumPhase: NSEvent.Phase { [] }
        }
        let wheel = VerticalWheel()
        expect(wheel.sidebarWheelLines == nil, "a plain vertical wheel scrolls the list")
        wheel.shift = true
        expect(wheel.sidebarWheelLines == -2, "Shift pages even when the wheel stays vertical")
    }

    @MainActor
    private static func webHandoff() throws {
        let plist = try Data(contentsOf: URL(fileURLWithPath: "resources/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        expect((info?["NSUserActivityTypes"] as? [String])?.contains(NSUserActivityTypeBrowsingWeb) == true,
               "macOS can offer Cra for web Handoff")

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let receiver = AppDelegate()
        let delegate: NSApplicationDelegate = receiver
        let web = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        let other = NSUserActivity(activityType: "com.example.other")
        expect(delegate.application?(app, willContinueUserActivityWithType: web.activityType) == true, "accept a web Handoff")
        expect(delegate.application?(app, willContinueUserActivityWithType: other.activityType) == false, "decline unrelated activities")

        func resume(_ activity: NSUserActivity) -> Bool? {
            delegate.application?(app, continue: activity, restorationHandler: { _ in })
        }
        expect(resume(web) == false, "a missing webpage cannot be continued")
        web.webpageURL = URL(string: "https:/missing-host")
        expect(resume(web) == false, "a web address without a host is ignored")
        let urls = ["http://example.test/", "https://example.test/a%20b?q=1#part"].map { URL(string: $0)! }
        other.webpageURL = urls[0]
        expect(resume(other) == false, "a webpage on an unrelated activity is ignored")
        for url in urls {
            web.webpageURL = url
            expect(resume(web) == true, "continue a handed-off web page")
        }
        expect(receiver.openedURLs == urls, "only the accepted pages reach normal URL opening, once each and intact")
    }

    // promise: #452
    /// #452: System Settings ▸ Desktop & Dock ▸ Default web browser lists only the apps that open
    /// http and https links and both public.html and public.xhtml files (DesktopSettings.appex asks
    /// LSOpenWithMenuConstructor for that set). With public.html alone, Cra was missing from it.
    private static func defaultBrowserPicker() throws {
        let plist = try Data(contentsOf: URL(fileURLWithPath: "resources/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        let schemes = (info?["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        expect(schemes.contains("http") && schemes.contains("https"), "Cra opens http and https links")
        let types = (info?["CFBundleDocumentTypes"] as? [[String: Any]] ?? [])
            .filter { ($0["CFBundleTypeRole"] as? String) == "Viewer" }
            .flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        expect(types.contains("public.html"), "Cra views HTML files")
        expect(types.contains("public.xhtml"), "Cra views XHTML files, so the system's default browser picker lists it")
    }

    /// Finder's Open With lists Cra for a PDF, which opens in Chrome's PDF viewer, as a link from
    /// another app does. Cra is only an Alternate for it: Preview stays the PDF app a double-click opens.
    private static func openWithPDF() throws {
        let plist = try Data(contentsOf: URL(fileURLWithPath: "resources/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        let pdf = (info?["CFBundleDocumentTypes"] as? [[String: Any]] ?? [])
            .filter { ($0["LSItemContentTypes"] as? [String] ?? []).contains("com.adobe.pdf") }
        expect(pdf.count == 1, "Cra declares PDF documents once, so Open With lists it")
        expect(pdf.first?["CFBundleTypeRole"] as? String == "Viewer", "Cra only views PDFs")
        expect(pdf.first?["LSHandlerRank"] as? String == "Alternate", "Cra never takes over PDFs from Preview")
    }

    // promise: #504 #536
    /// #504: iOS lists an app under Settings ▸ Apps ▸ Default Apps ▸ Browser App, and gives the
    /// app's own Settings page its "Default Browser App" row, only when the app is signed with
    /// Apple's managed `com.apple.developer.web-browser` entitlement (granted to the team 18 Nov
    /// 2026, request 2557T8YX24). Without it "Set Cra as Default Browser" led to a page with nothing
    /// to pick. Apple also asks for http and https in the Info.plist, and the entitlement rules out
    /// Universal Links (associated domains). #536: the same entitlement is what lets WebKit pass a
    /// site's passkey request to iOS; without it every passkey sign-in failed (PasskeyTests).
    private static func iPhoneDefaultBrowser() throws {
        let entitlementsData = try Data(contentsOf: URL(fileURLWithPath: "iOS/Support/Cra.entitlements"))
        let entitlements = try PropertyListSerialization.propertyList(from: entitlementsData, format: nil) as? [String: Any]
        expect(entitlements?["com.apple.developer.web-browser"] as? Bool == true,
               "the iPhone app is signed as a web browser, so iOS lets people make it the default")
        expect(entitlements?["com.apple.developer.associated-domains"] == nil,
               "a default-browser app claims no Universal Links")
        let plist = try Data(contentsOf: URL(fileURLWithPath: "iOS/Support/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        let schemes = (info?["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        expect(schemes.contains("http") && schemes.contains("https"), "the iPhone app opens http and https links")
    }

    // promise: #568
    /// #568: every http:// address opened as a blank white page on the iPhone. With no
    /// NSAppTransportSecurity entry iOS refuses plain-http loads in the web view too (error -1022).
    /// NSAllowsArbitraryLoadsInWebContent is Apple's key for browsers: it lets web views load http
    /// as Arc Search, Safari and Cra for Mac do, while the app's own requests stay under ATS. The
    /// broader NSAllowsArbitraryLoads would let those through as well, and iOS ignores the
    /// web-content key when it is set.
    private static func iPhoneWebContentLoadsHTTP() throws {
        let plist = try Data(contentsOf: URL(fileURLWithPath: "iOS/Support/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        let ats = info?["NSAppTransportSecurity"] as? [String: Any]
        expect(ats?["NSAllowsArbitraryLoadsInWebContent"] as? Bool == true, "the iPhone app's web views load http:// pages")
        expect(ats?["NSAllowsArbitraryLoads"] == nil, "the app's own requests stay https-only")
    }

    /// #41: a click never reaches an extension turned off in chrome://extensions (Chromium crashed
    /// on it). #22: nor one the page's profile doesn't have; that click does nothing.
    // promise: #22 #41
    private static func extensionLaunch() {
        typealias E = ExtensionLaunch.Extension
        let popup = E(id: "pop", popupPath: "popup.html", optionsPath: "options.html")
        let options = E(id: "opt", popupPath: nil, optionsPath: "settings.html")
        let bare = E(id: "bare")
        let off = E(id: "off", popupPath: "popup.html", enabled: false)
        let all = [popup, options, bare, off]
        expect(ExtensionLaunch.decide("pop", available: all, hasPage: true) == .runAction, "with a page, Chrome runs the action")
        expect(ExtensionLaunch.decide("off", available: all, hasPage: true) == .nothing,
               "a click never reaches an extension turned off in chrome://extensions")
        expect(ExtensionLaunch.decide("off", available: all, hasPage: false) == .nothing, "not even without a page")
        expect(ExtensionLaunch.fallback(off) == .nothing, "nor when Chrome's action failed")
        expect(ExtensionLaunch.decide("gone", available: all, hasPage: true) == .nothing, "an extension of another profile does nothing")
        expect(ExtensionLaunch.decide("pop", available: all, hasPage: false) == .popupWindow(url: "chrome-extension://pop/popup.html"),
               "no page: the popup page in its own window")
        expect(ExtensionLaunch.decide("opt", available: all, hasPage: false) == .openTab(url: "chrome-extension://opt/settings.html"),
               "no popup: the options page in a tab")
        expect(ExtensionLaunch.decide("bare", available: all, hasPage: false) == .openTab(url: "chrome://extensions/?id=bare"),
               "neither: Chrome's details page for it")
    }

    /// The app's clock: work runs whether or not the caller keeps the handle, and only cancel()
    /// stops it. SharingService's first usage report, 30 s after launch, was dropped because its
    /// handle wasn't kept, so 0.1.38 sent no stats until six hours in.
    @MainActor
    private static func liveScheduler() {
        let clock = LiveScheduler()
        var dropped = false, kept = false, cancelled = false
        _ = clock.after(0.05) { dropped = true }
        let handle = clock.after(0.05) { kept = true }
        clock.after(0.05) { cancelled = true }.cancel()
        let until = Date().addingTimeInterval(2)
        while !(dropped && kept), Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        expect(kept, "kept work runs")
        expect(dropped, "work whose handle was let go still runs")
        expect(!cancelled, "cancelled work doesn't run")
        _ = handle
    }

    private static func featureFlags() {
        expect(FeatureFlags(parsing: "").backdrop == .layer, "the calibrated backdrop layer is the default")
        expect(FeatureFlags(parsing: "backdrop=material").backdrop == .material, "CRA_FLAGS picks the material path")
        expect(FeatureFlags(parsing: "x=1&backdrop=material&y").backdrop == .material, "other keys around it are ignored")
        expect(FeatureFlags(parsing: "backdrop=glass").backdrop == .layer && FeatureFlags(parsing: "backdrop").backdrop == .layer,
               "an unknown value or a bare key keeps the default")
        expect(FeatureFlags(parsing: "backdrop=material").summary == "backdrop=material sidebarSlide=live", "the log line names the paths")
        // #613: ⌘S resizes the page as the sidebar slides, as Arc does; frozen keeps #317's page sized up front.
        expect(FeatureFlags(parsing: "").sidebarSlide == .live, "the sidebar's slide resizes the page live by default (Arc's)")
        expect(FeatureFlags(parsing: "sidebarSlide=frozen&backdrop=material").sidebarSlide == .frozen, "CRA_FLAGS picks the frozen slide")
        expect(FeatureFlags(parsing: "sidebarSlide=fast").sidebarSlide == .live, "an unknown slide keeps the default")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
