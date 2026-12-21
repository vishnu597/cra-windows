import CraCore
import Foundation
import Observation
import WinAppSDK
import WinSDK

/// What else is in the user's Downloads folder, in the list that hovering the Library button opens, as Arc does (#1747;
/// CraCore's `DownloadsFolderFeed`, the Mac's DownloadsFolderWatcher): the folder's top level, read off the UI thread on
/// each hover, and again whenever something in it is added, removed or renamed. Nothing reads the folder at launch: the
/// first hover starts it.
@MainActor
final class DownloadsFolderWatcherWin {
    static let shared = DownloadsFolderWatcherWin()

    private weak var store: SidebarStore?
    private var clock: WinScheduler?
    private var dispatcher: WinAppSDK.DispatcherQueue?
    /// The folder watched, as Windows writes it, and the event that ends its watch.
    private var watched: String?
    private var stop: UncheckedSendable<HANDLE>?
    private var pending: ScheduledWork?
    private var reading = false
    private var readAgain = false

    func start(store: SidebarStore, clock: WinScheduler, dispatcher: WinAppSDK.DispatcherQueue) {
        self.store = store
        self.clock = clock
        self.dispatcher = dispatcher
        let history = DownloadHistory.shared
        history.downloadsFolder = { WinShell.downloadsFolder ?? "" }
        // Hide from Cra keeps a file off the list and Library ▸ Media alike.
        history.hideFile = { [weak store] path in
            let path = Self.settingsPath(path)
            guard let store, !store.settings.mediaHidden.contains(path) else { return }
            store.settings.mediaHidden.append(path)
        }
        followHidden()
    }

    /// The list may show now: the first time, watch the folder; each time, read it, since the watch hears files come, go
    /// and be renamed, not a file changed where it is, and the list is ordered by that date.
    func wanted() {
        guard store != nil, let folder = WinShell.downloadsFolder, !folder.isEmpty else { return }
        if watched != folder { watch(folder) }
        read()
    }

    /// A file hidden here or on Library ▸ Media goes: read again without it.
    private func followHidden() {
        withObservationTracking { _ = store?.settings.mediaHidden } onChange: { [weak self] in
            onMain {
                _ = try? self?.dispatcher?.tryEnqueue { [weak self] in
                    onMain {
                        self?.followHidden()
                        if self?.watched != nil { self?.read() }
                    }
                }
            }
        }
    }

    // MARK: Watching

    /// A thread that sleeps until Windows says a name in the folder came, went or changed, or until `stop` is set.
    private func watch(_ folder: String) {
        if let stop { _ = SetEvent(stop.value) }
        stop = nil
        watched = folder
        guard let dispatcher, let event = CreateEventW(nil, true, false, nil) else { return }
        let names: DWORD = 0x1 | 0x2  // FILE_NOTIFY_CHANGE_FILE_NAME, FILE_NOTIFY_CHANGE_DIR_NAME
        let found: HANDLE? = folder.withCString(encodedAs: UTF16.self) { FindFirstChangeNotificationW($0, false, names) }
        guard let change = found, Int(bitPattern: change) != -1 else {
            print("Cra: downloads folder: can't watch it (\(GetLastError()))")
            _ = CloseHandle(event)
            return
        }
        stop = UncheckedSendable(value: event)
        let handles = UncheckedSendable(value: (change: change, stop: event))
        let queue = UncheckedSendable(value: dispatcher)
        Thread.detachNewThread {
            let (change, stop) = handles.value
            let both: [HANDLE?] = [stop, change]
            // 0 is `stop`, 1 the folder's; anything else is an error.
            while WaitForMultipleObjects(2, both, false, DWORD.max) == 1 {
                _ = try? queue.value.tryEnqueue { onMain { DownloadsFolderWatcherWin.shared.folderChanged() } }
                guard FindNextChangeNotification(change) else { break }
            }
            _ = FindCloseChangeNotification(change)
            // `stop` stays open: the watcher may still set it.
        }
    }

    /// A download or a copy writes in bursts: one read once it settles.
    private func folderChanged() {
        pending?.cancel()
        pending = clock?.after(0.3) { [weak self] in self?.read() }
    }

    // MARK: Reading

    private func read() {
        guard let store, let dispatcher, let folder = watched else { return }
        if reading { readAgain = true; return }
        reading = true
        let hidden = Set(store.settings.mediaHidden.map(Self.windowsPath))
        let queue = UncheckedSendable(value: dispatcher)
        DispatchQueue.global(qos: .utility).async {
            let files = Self.newest(in: folder, hidden: hidden)
            _ = try? queue.value.tryEnqueue { onMain { DownloadsFolderWatcherWin.shared.finished(files) } }
        }
    }

    private func finished(_ files: [DownloadsFolderFeed.File]) {
        reading = false
        let rows = DownloadsFolderFeed.entries(files)
        if rows != DownloadHistory.shared.folder {
            DownloadHistory.shared.folder = rows
            print("Cra: downloads folder in the list: \(rows.count)")
        }
        if readAgain {
            readAgain = false
            read()
        }
    }

    /// The folder's top level, one name at a time, each file or folder with the date it last changed. Links are left
    /// out, and so is what Explorer hides (desktop.ini).
    nonisolated private static func newest(in folder: String, hidden: Set<String>) -> [DownloadsFolderFeed.File] {
        var newest = DownloadsFolderFeed.Newest(hidden: hidden)
        // The folder as Windows writes it, so the rows' paths match the downloads' own (DownloadList.tray takes each file once).
        let prefix = folder.hasSuffix("\\") ? folder : folder + "\\"
        var data = WIN32_FIND_DATAW()
        let found: HANDLE? = (prefix + "*").withCString(encodedAs: UTF16.self) { FindFirstFileW($0, &data) }
        guard let search = found, Int(bitPattern: search) != -1 else { return [] }
        defer { _ = FindClose(search) }
        let hiddenOrSystem: DWORD = 0x2 | 0x4  // FILE_ATTRIBUTE_HIDDEN, FILE_ATTRIBUTE_SYSTEM
        let reparsePoint: DWORD = 0x400  // FILE_ATTRIBUTE_REPARSE_POINT; dwReserved0 is then its tag
        let links: [DWORD] = [0xA000_000C, 0xA000_0003]  // a symbolic link, a junction (not OneDrive's files)
        repeat {
            guard data.dwFileAttributes & hiddenOrSystem == 0,
                  data.dwFileAttributes & reparsePoint == 0 || !links.contains(data.dwReserved0) else { continue }
            let name = withUnsafeBytes(of: &data.cFileName) { raw in
                String(decoding: raw.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self)
            }
            let path = prefix + name
            // "." and ".." go with the dotted names.
            guard newest.wants(path) else { continue }
            // 100 ns steps since 1601.
            let ticks = UInt64(data.ftLastWriteTime.dwHighDateTime) << 32 | UInt64(data.ftLastWriteTime.dwLowDateTime)
            newest.add(.init(path: path, date: Date(timeIntervalSince1970: Double(ticks) / 10_000_000 - 11_644_473_600)))
        } while FindNextFileW(search, &data)
        return newest.files
    }

    // MARK: Paths

    /// A path as settings.json's hidden files have it: Library ▸ Media writes them as Foundation does (C:/Users/…).
    nonisolated private static func settingsPath(_ path: String) -> String { URL(fileURLWithPath: path, isDirectory: false).path }

    /// The same path as Windows writes it.
    nonisolated private static func windowsPath(_ path: String) -> String { path.replacingOccurrences(of: "/", with: "\\") }
}
