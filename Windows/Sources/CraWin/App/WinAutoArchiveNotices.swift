import CraCore
import Foundation
import WinSDK

/// The Mac's auto-archive notice on Windows: wait for Cra in front and recent input, without
/// activating a window. The one-second poll exists only while a count waits to be read.
@MainActor
final class WinAutoArchiveNotices {
    private let notices: AutoArchiveNotices
    private let clock: Scheduler
    private weak var windows: WindowList?
    private var returning: ScheduledWork?
    /// Settings ▸ Tabs ▸ "Show a toast when tabs are archived" (`AppSettings.autoArchiveToast`, #1422).
    private let toastOn: @MainActor () -> Bool

    init(windows: WindowList, clock: Scheduler, directory: URL, toastOn: @escaping @MainActor () -> Bool) {
        self.windows = windows
        self.clock = clock
        self.toastOn = toastOn
        notices = AutoArchiveNotices(directory: directory)
    }

    /// Also called with zero at launch, to resume a count left by the previous run. Wait for the
    /// first tick so the restored windows and any onboarding card have finished opening.
    func archived(_ count: Int) {
        notices.archived(count, toastOn: toastOn())
        guard notices.pending > 0, returning == nil else { return }
        returning = clock.every(1) { [weak self] in self?.showIfPresent() }
    }

    func flush() { notices.flush() }

    private func showIfPresent() {
        var process: DWORD = 0
        if let front = GetForegroundWindow() { _ = GetWindowThreadProcessId(front, &process) }
        var input = LASTINPUTINFO()
        input.cbSize = UINT(MemoryLayout<LASTINPUTINFO>.size)
        // DWORD subtraction wraps just as GetTickCount does, once every 49.7 days.
        let idle = GetLastInputInfo(&input) ? Double(GetTickCount() &- input.dwTime) / 1000 : .infinity
        let present = AutoArchiveNotice.userPresent(appActive: process == GetCurrentProcessId(), idleSeconds: idle)
        notices.deliver(userPresent: present, toastOn: toastOn()) { [weak self] text in
            self?.windows?.windowInUse?.showAutoArchiveNotice(text) ?? false
        }
        if notices.pending == 0 {
            returning?.cancel()
            returning = nil
        }
    }
}
