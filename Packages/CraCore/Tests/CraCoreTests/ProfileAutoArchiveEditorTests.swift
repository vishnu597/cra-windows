import CraCore
import Foundation
import Testing

/// Profile archive edits go through the store, so Default can preserve every known profile's timer.
@MainActor
struct ProfileAutoArchiveEditorTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/693"))
    func editingDefaultKeepsAnUnusedProfilesTimerAfterRelaunch() {
        let clock = ManualScheduler(now: Date(timeIntervalSinceReferenceDate: 1_000_000))
        let f = StoreFixture(clock: clock)
        f.store.setAutoArchive(.after(.sevenDays), profileID: nil)
        let work = f.store.createProfile(name: "Work")
        // Work has no Space yet: Default's edit still preserves the timer it inherited.
        f.store.setAutoArchive(.after(.twelveHours), profileID: nil)
        var workSpace = f.store.createSpace(title: "Work", emoji: "", focus: false)
        workSpace.profileID = work.id
        f.store.updateSpace(workSpace)
        let home = f.store.createTab(url: "https://example.test/personal", select: false)
        let job = f.store.createTab(url: "https://example.test/job", in: workSpace.id, select: false)
        let g = f.reopened()
        #expect(g.store.settings.autoArchive(profileID: nil) == .after(.twelveHours))
        #expect(g.store.settings.autoArchive(profileID: work.id) == .after(.sevenDays))
        clock.advance(by: 13 * 3600)
        #expect(g.store.runAutoArchive() == 1)
        #expect(g.store.item(home.id) == nil)
        #expect(g.store.item(job.id) != nil, "changing Default must not shorten Work's timer")
        clock.advance(by: 7 * 86400)
        #expect(g.store.runAutoArchive() == 1)
        #expect(g.store.item(job.id) == nil)
        #expect(Set(g.store.archive.map(\.id)) == [home.id, job.id])
        #expect(g.sound)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/693"), arguments: AutoArchiveThreshold.allCases.map(\.rawValue))
    func profileChoicesSurviveTheStoresFiles(rawValue: String) throws {
        let threshold = try #require(AutoArchiveThreshold(rawValue: rawValue))
        let f = StoreFixture()
        let work = f.store.createProfile(name: "Work")
        let school = f.store.createProfile(name: "School")
        f.store.setAutoArchive(.after(threshold), profileID: work.id)
        f.store.setAutoArchive(.never, profileID: school.id)
        let g = f.reopened()
        #expect(g.store.settings.autoArchive(profileID: work.id) == .after(threshold))
        #expect(g.store.settings.autoArchive(profileID: school.id) == .never)
        #expect(g.store.settings.autoArchive(profileID: nil) == .after(.twelveHours))
        #expect(g.store.profiles.map(\.id) == [work.id, school.id])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/693"))
    func turningDefaultOffAndOnKeepsItsDurationAndTheOtherProfilesTimers() {
        let clock = ManualScheduler(now: Date(timeIntervalSinceReferenceDate: 1_000_000))
        let f = StoreFixture(clock: clock)
        f.store.setAutoArchive(.after(.ninetyDays), profileID: nil)
        let work = f.store.createProfile(name: "Work")
        f.store.setAutoArchive(.never, profileID: nil)
        let school = f.store.createProfile(name: "School")
        #expect(f.store.settings.autoArchive == .ninetyDays, "turning cleanup off keeps its selected duration")
        f.store.setAutoArchive(.after(f.store.settings.autoArchive), profileID: nil)
        let g = f.reopened()
        #expect(g.store.settings.autoArchiveEnabled)
        #expect(g.store.settings.autoArchive(profileID: nil) == .after(.ninetyDays))
        #expect(g.store.settings.autoArchive(profileID: work.id) == .after(.ninetyDays))
        #expect(g.store.settings.autoArchive(profileID: school.id) == .never,
                "a profile created while Default was off must keep Never when Default turns on")
        var schoolSpace = g.store.createSpace(title: "School", emoji: "", focus: false)
        schoolSpace.profileID = school.id
        g.store.updateSpace(schoolSpace)
        let tab = g.store.createTab(url: "https://example.test/homework", in: schoolSpace.id, select: false)
        clock.advance(by: 181 * 86400)
        #expect(g.store.runAutoArchive() == 0)
        #expect(g.store.item(tab.id) != nil)
        #expect(g.sound)
    }
}
