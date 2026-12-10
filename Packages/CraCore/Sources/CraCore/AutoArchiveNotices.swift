import Foundation

/// Pending auto-archive counts in the app's own data folder. An overnight pass or restart must not
/// make tabs appear lost, and a hidden window must not consume the toast before anyone sees it.
@MainActor
public final class AutoArchiveNotices {
    private let file: JSONStore<Int>
    private var notice: AutoArchiveNotice

    public var pending: Int { notice.pending }

    public init(directory: URL) {
        file = JSONStore("auto-archive-notice.json", in: directory)
        notice = AutoArchiveNotice(pending: file.load(or: { 0 }))
    }

    /// `toastOn` false (Settings ▸ Tabs ▸ "Show a toast when tabs are archived" off, #1422): the tabs
    /// are archived without a count.
    public func archived(_ count: Int, toastOn: Bool = true) {
        guard count > 0, toastOn else { return }
        notice.archived(count)
        file.save(notice.pending)
    }

    /// `show` succeeds only once a visible browser actually presents the toast. Until then the
    /// count stays queued, including while onboarding or a Little Window is the only window.
    @discardableResult
    /// With the toast switched off (`toastOn` false) a count that waited is dropped, never said later.
    public func deliver(userPresent: Bool, toastOn: Bool = true, show: (String) -> Bool) -> Bool {
        guard toastOn else {
            if notice.pending > 0 {
                _ = notice.take(userPresent: userPresent, toastOn: false)
                file.save(notice.pending)
            }
            return false
        }
        var delivered = notice
        guard let text = delivered.take(userPresent: userPresent), show(text) else { return false }
        notice = delivered
        file.save(notice.pending)
        return true
    }

    /// As the app quits: finish the pending-count write before the process ends.
    public func flush() { file.flush() }
}
