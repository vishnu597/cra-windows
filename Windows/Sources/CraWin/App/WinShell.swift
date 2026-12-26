import CraCEFWin
import CraCore
import Foundation
import WinAppSDK
import WinSDK
import WindowsFoundation

/// The clipboard, Windows' Share window and the Save dialog (CraCEFWin.h, MARK: Shell): what
/// NSPasteboard, NSSharingServicePicker and NSSavePanel do on the Mac.
@MainActor
enum WinShell {
    @MainActor
    private final class ShareRequest {
        let url: String
        let title: String
        let owner: UInt
        let dispatcher: WinAppSDK.DispatcherQueue
        let isValid: @MainActor () -> Bool
        let onFailure: @MainActor () -> Void
        var attempts = 0
        var timer: DispatcherQueueTimer?

        init(url: String, title: String, owner: UInt, dispatcher: WinAppSDK.DispatcherQueue,
             isValid: @escaping @MainActor () -> Bool, onFailure: @escaping @MainActor () -> Void) {
            self.url = url
            self.title = title
            self.owner = owner
            self.dispatcher = dispatcher
            self.isValid = isValid
            self.onFailure = onFailure
        }
    }
    private static var pendingShare: ShareRequest?
    /// Watches the window a Share sheet opened over (`watchOwner`).
    private static var ownerWatch: DispatcherQueueTimer?

    @discardableResult
    static func copy(_ text: String) -> Bool {
        text.withCString { cra_clipboard_set_text($0) } != 0
    }

    /// The clipboard's text, nil when it holds none (NSPasteboard's string(forType: .string)).
    static func text() -> String? {
        guard let text = cra_clipboard_text() else { return nil }
        defer { cra_data_free(text) }
        return String(cString: text)
    }

    /// An image, as PNG and as a bitmap.
    @discardableResult
    static func copy(png: Data) -> Bool {
        png.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            return cra_clipboard_set_png(base, raw.count) != 0
        }
    }

    /// Leave the caller's input callback before opening Share. A newer request supersedes
    /// an older busy one; its callbacks cannot reopen Share or report a stale failure.
    static func share(url: String, title: String, owner: UInt, dispatcher: WinAppSDK.DispatcherQueue,
                      isValid: @escaping @MainActor () -> Bool, onFailure: @escaping @MainActor () -> Void) {
        if let pendingShare { finishShare(pendingShare, failed: false) }
        let request = ShareRequest(url: url, title: title, owner: owner, dispatcher: dispatcher,
                                   isValid: isValid, onFailure: onFailure)
        pendingShare = request
        let queued = try? dispatcher.tryEnqueue { [weak request] in
            if let request { attemptShare(request) }
        }
        if queued != true { finishShare(request, failed: true) }
    }

    private static func attemptShare(_ request: ShareRequest) {
        guard pendingShare === request else { return }
        guard request.isValid() else { return finishShare(request, failed: false) }
        try? request.timer?.stop()
        request.timer = nil
        request.attempts += 1
        let result = request.url.withCString { u in
            request.title.withCString { t in cra_share_link_attempt(request.owner, u, t) }
        }
        // COM can pump messages: a newer request or a closed owner wins even if it happened
        // while this native call was returning.
        guard pendingShare === request else { return }
        guard request.isValid() else { return finishShare(request, failed: false) }
        let outcome: ShareRetry.Result
        switch result {
        case 1: outcome = .opened
        case 2: outcome = .busy
        default: outcome = .failed
        }
        switch ShareRetry.action(after: outcome, attempt: request.attempts) {
        case .opened:
            finishShare(request, failed: false)
            watchOwner(request)
        case .failed: finishShare(request, failed: true)
        case .retry(let delay):
            guard let timer = try? request.dispatcher.createTimer() else {
                return finishShare(request, failed: true)
            }
            do {
                request.timer = timer
                timer.interval = TimeSpan(duration: Int64(delay * 10_000_000))
                timer.isRepeating = false
                timer.tick.addHandler { [weak request] _, _ in
                    if let request { attemptShare(request) }
                }
                try timer.start()
            } catch {
                finishShare(request, failed: true)
            }
        }
    }

    /// The sheet disables the window it opens over. When it goes without enabling it again, or
    /// holds the front drawing nothing, the window would take no clicks or keys until Cra quits;
    /// when it never shows, the Share button would seem to do nothing. ShareRetry.OwnerWatch
    /// decides, every half second while the sheet may be up.
    private static func watchOwner(_ request: ShareRequest) {
        stopOwnerWatch()
        guard let owner = HWND(bitPattern: request.owner), let timer = try? request.dispatcher.createTimer() else { return }
        var watch = ShareRetry.OwnerWatch()
        timer.interval = TimeSpan(duration: Int64(ShareRetry.ownerCheckInterval * 10_000_000))
        timer.isRepeating = true
        // Holds the request: Share already let go of it (finishShare).
        timer.tick.addHandler { _, _ in
            guard IsWindow(owner) == true, request.isValid() else { return stopOwnerWatch() }
            let front = GetForegroundWindow() == GetAncestor(owner, UINT(GA_ROOT))
            let hidden = !front && cra_foreground_draws_nothing() != 0
            switch watch.next(ownerInFront: front, enabled: IsWindowEnabled(owner) == true, sheetHidden: hidden) {
            case .wait: break
            case .done: stopOwnerWatch()
            case .enable:
                print("Cra: Share left its window disabled; enabling it again")
                _ = EnableWindow(owner, true)
                stopOwnerWatch()
            case .notShown:
                print("Cra: Share reported success but no sheet showed")
                stopOwnerWatch()
                request.onFailure()
            }
        }
        ownerWatch = timer
        try? timer.start()
    }

    private static func stopOwnerWatch() {
        try? ownerWatch?.stop()
        ownerWatch = nil
    }

    private static func finishShare(_ request: ShareRequest, failed: Bool) {
        guard pendingShare === request else { return }
        try? request.timer?.stop()
        request.timer = nil
        pendingShare = nil
        if failed, request.isValid() { request.onFailure() }
    }

    /// A native menu at the pointer: `items` with nil for a separator, those in `disabled` greyed. It opens once the event
    /// it was asked in is over (cra_popup_menu); `done` then gets the chosen one's index, nil for none.
    static func popupMenu(owner: UInt, _ items: [String?], disabled: Set<Int> = [], done: @escaping @MainActor (Int?) -> Void) {
        let copies: [UnsafeMutablePointer<CChar>?] = items.map { item in
            guard let item else { return nil }
            let utf8 = item.utf8CString
            let copy = UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
            for (i, c) in utf8.enumerated() { copy[i] = c }
            return copy
        }
        defer { copies.forEach { $0?.deallocate() } }
        let pointers = copies.map { $0.map { UnsafePointer($0) } }
        let grey: [UInt8] = items.indices.map { disabled.contains($0) ? 1 : 0 }
        let context = Unmanaged.passRetained(MenuCall(done)).toOpaque()
        pointers.withUnsafeBufferPointer {
            cra_popup_menu(owner, $0.baseAddress, grey, $0.count, context) { context, chosen in
                guard let context else { return }
                let call = Unmanaged<MenuCall>.fromOpaque(context).takeRetainedValue()
                onMain { call.done(chosen > 0 ? Int(chosen) - 1 : nil) }
            }
        }
    }

    private final class MenuCall {
        let done: @MainActor (Int?) -> Void
        init(_ done: @escaping @MainActor (Int?) -> Void) { self.done = done }
    }

    /// Windows' Save dialog for a PNG, opening in Downloads; the chosen path, nil if cancelled.
    static func savePNG(owner: UInt, title: String, fileName: String) -> String? {
        save(owner: owner, title: title, fileName: fileName, typeName: "PNG image", fileExtension: "png")
    }

    /// Windows' Save dialog for one kind of file, in Downloads; the chosen path, nil if cancelled.
    static func save(owner: UInt, title: String, fileName: String, typeName: String, fileExtension: String) -> String? {
        let capacity = 4096
        var buffer = [CChar](repeating: 0, count: capacity)
        let chosen = title.withCString { t in
            fileName.withCString { f in
                typeName.withCString { n in
                    fileExtension.withCString { e in cra_save_file_dialog(owner, t, f, n, e, &buffer, capacity) }
                }
            }
        }
        guard chosen != 0 else { return nil }
        return String(cString: buffer)
    }

    /// Windows' Save dialog offering several kinds of file (name, extension without the dot), in
    /// Downloads, the first selected; the chosen path and the index of the kind selected, nil if
    /// cancelled.
    static func save(owner: UInt, title: String, fileName: String, types: [(name: String, fileExtension: String)]) -> (path: String, type: Int)? {
        guard !types.isEmpty else { return nil }
        let capacity = 4096
        var buffer = [CChar](repeating: 0, count: capacity)
        let copy: (String) -> UnsafeMutablePointer<CChar> = { text in
            let utf8 = text.utf8CString
            let copy = UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
            for (i, c) in utf8.enumerated() { copy[i] = c }
            return copy
        }
        let names = types.map { copy($0.name) }, extensions = types.map { copy($0.fileExtension) }
        defer { (names + extensions).forEach { $0.deallocate() } }
        let namePointers: [UnsafePointer<CChar>?] = names.map { UnsafePointer($0) }
        let extensionPointers: [UnsafePointer<CChar>?] = extensions.map { UnsafePointer($0) }
        var chosenType: Int32 = 0
        let chosen = title.withCString { t in
            fileName.withCString { f in
                namePointers.withUnsafeBufferPointer { n in
                    extensionPointers.withUnsafeBufferPointer { e in
                        cra_save_file_dialog_types(owner, t, f, n.baseAddress, e.baseAddress, types.count, &buffer, capacity, &chosenType)
                    }
                }
            }
        }
        guard chosen != 0 else { return nil }
        return (String(cString: buffer), Int(chosenType))
    }

    /// Windows' folder picker; the chosen folder, nil if cancelled.
    static func pickFolder(owner: UInt, title: String) -> URL? {
        pickFolderPath(owner: owner, title: title).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Windows' file picker for one existing file; the chosen file, nil if cancelled.
    static func pickFile(owner: UInt, title: String) -> URL? {
        let capacity = 4096
        var buffer = [CChar](repeating: 0, count: capacity)
        let chosen = title.withCString { t in cra_pick_file_dialog(owner, t, &buffer, capacity) }
        guard chosen != 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: false)
    }

    /// The home page's Choose a Picture… (#1684): an image file, owned by the window. Cancel changes nothing.
    static func pickPicture(owner: UInt) -> URL? {
        let capacity = 4096
        var buffer = [CChar](repeating: 0, count: capacity)
        let chosen = "Choose a Picture".withCString { title in
            "Pictures (*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff;*.heic;*.webp)".withCString { name in
                "*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff;*.heic;*.webp".withCString { extensions in
                    cra_pick_file_dialog_filtered(owner, title, name, extensions, &buffer, capacity)
                }
            }
        }
        guard chosen != 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: false)
    }

    /// The import's HTML picker, owned by the card that opened it. Cancel changes nothing.
    static func pickBookmarksFile(owner: UInt) -> URL? {
        let capacity = 4096
        var buffer = [CChar](repeating: 0, count: capacity)
        let chosen = "Choose a bookmarks HTML file".withCString { title in
            "Bookmarks HTML (*.html;*.htm)".withCString { name in
                "*.html;*.htm".withCString { extensions in
                    cra_pick_file_dialog_filtered(owner, title, name, extensions, &buffer, capacity)
                }
            }
        }
        guard chosen != 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: false)
    }

    /// Cra.exe's product version ("1.2.3", "0.0.0" for a local build), nil without one.
    static var appVersion: String? {
        var buffer = [CChar](repeating: 0, count: 64)
        return cra_app_version(&buffer, 64) != 0 ? String(cString: buffer) : nil
    }

    /// The user's Downloads folder as Windows writes it, nil when Windows can't say.
    static var downloadsFolder: String? {
        let capacity = 4096
        var buffer = [CChar](repeating: 0, count: capacity)
        return cra_downloads_folder(&buffer, capacity) != 0 ? String(cString: buffer) : nil
    }

    /// The same picker's answer as Windows writes it ("D:\\Work"), for settings that keep a path.
    static func pickFolderPath(owner: UInt, title: String) -> String? {
        let capacity = 4096
        var buffer = [CChar](repeating: 0, count: capacity)
        let chosen = title.withCString { t in cra_pick_folder_dialog(owner, t, &buffer, capacity) }
        guard chosen != 0 else { return nil }
        return String(cString: buffer)
    }
}
