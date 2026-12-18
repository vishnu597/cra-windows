import Foundation
import Testing
@testable import CraCore

/// Windows lays the page out from the top left; the handle (#1762) must land where the Mac's does.
struct DevToolsHandleTopLeftTests {
    let frontend = CGSize(width: 1000, height: 600)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1762"))
    func dockedRightGivesTheStripNinePointsOfThePage() throws {
        let s = try #require(DevToolsHandle.split(topLeftRoom: CGRect(x: 0, y: 0, width: 600, height: 600), frontend: frontend))
        #expect(s.side == .right)
        #expect(s.page == CGRect(x: 0, y: 0, width: 591, height: 600))
        #expect(s.handle == CGRect(x: 591, y: 0, width: 10, height: 600))
        #expect(DevToolsHandle.devToolsSize(topLeftSplit: s, frontend: frontend) == 400)
        #expect(DevToolsHandle.bridgeCode(s.side) == 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1762"))
    func dockedBottomPutsTheStripUnderThePage() throws {
        let s = try #require(DevToolsHandle.split(topLeftRoom: CGRect(x: 0, y: 0, width: 1000, height: 400), frontend: frontend))
        #expect(s.side == .bottom)
        #expect(s.page == CGRect(x: 0, y: 0, width: 1000, height: 391))
        #expect(s.handle == CGRect(x: 0, y: 391, width: 1000, height: 10))
        #expect(DevToolsHandle.devToolsSize(topLeftSplit: s, frontend: frontend) == 200)
        // Dragged 30 down: DevTools 30 shorter.
        #expect(DevToolsHandle.size(from: 200, side: .bottom, dragDown: CGVector(dx: 0, dy: 30)) == 170)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1762"))
    func dockedLeftAndUndocked() throws {
        let s = try #require(DevToolsHandle.split(topLeftRoom: CGRect(x: 300, y: 0, width: 700, height: 600), frontend: frontend))
        #expect(s.side == .left)
        #expect(s.page == CGRect(x: 309, y: 0, width: 691, height: 600))
        #expect(s.handle == CGRect(x: 299, y: 0, width: 10, height: 600))
        #expect(DevToolsHandle.devToolsSize(topLeftSplit: s, frontend: frontend) == 300)
        #expect(DevToolsHandle.size(from: 300, side: .left, dragDown: CGVector(dx: 25, dy: 0)) == 325)
        #expect(DevToolsHandle.split(topLeftRoom: CGRect(origin: .zero, size: frontend), frontend: frontend) == nil, "nothing docked")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1762"))
    func dragSetsTheFrontendsOwnSplit() {
        #expect(DevToolsHandle.resizeScript(412.4).contains("setSidebarSize(412)"))
    }
}
