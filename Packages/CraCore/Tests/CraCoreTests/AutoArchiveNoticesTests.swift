import CraCore
import Foundation
import Testing

/// The Windows archive timer's real pending-count store, across idle passes and relaunches.
@MainActor
struct AutoArchiveNoticesTests {
    @Test func idlePassesAddUpAndAreDeliveredOnce() {
        let f = StoreFixture()
        let notices = AutoArchiveNotices(directory: f.directory)
        notices.archived(3)
        notices.archived(0)
        notices.archived(2)
        #expect(notices.pending == 5)
        #expect(!notices.deliver(userPresent: false) { _ in
            Issue.record("an idle app must not show the archive toast")
            return true
        })
        #expect(notices.deliver(userPresent: true) { text in text == "Auto archived 5 tabs" })
        #expect(notices.pending == 0)
        #expect(!notices.deliver(userPresent: true) { _ in
            Issue.record("the same tabs must not be announced twice")
            return true
        })
    }

    @Test func noVisibleWindowKeepsTheCountUntilItCanShow() {
        let f = StoreFixture()
        let notices = AutoArchiveNotices(directory: f.directory)
        notices.archived(1)
        #expect(!notices.deliver(userPresent: true) { _ in false })
        #expect(notices.pending == 1, "onboarding, a minimized window or no browser must not eat the count")
        #expect(notices.deliver(userPresent: true) { $0 == "Auto archived 1 tab" })
        #expect(notices.pending == 0)
    }

    @Test func anUndeliveredCountSurvivesRelaunchAndADeliveredOneStaysGone() {
        let f = StoreFixture()
        let before = AutoArchiveNotices(directory: f.directory)
        before.archived(4)
        before.flush()
        let after = AutoArchiveNotices(directory: f.directory)
        #expect(after.pending == 4)
        after.archived(2)
        #expect(after.deliver(userPresent: true) { $0 == "Auto archived 6 tabs" })
        after.flush()
        #expect(AutoArchiveNotices(directory: f.directory).pending == 0)
    }
}
