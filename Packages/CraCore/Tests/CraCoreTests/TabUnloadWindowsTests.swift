import CraCore
import Foundation
import Testing

/// Windows' Unload Tab: a command bar command without a key, as on the Mac (TabUnload).
struct TabUnloadWindowsTests {
    @Test func unloadTabIsAWindowsCommandWithoutAKey() {
        let windows = Dictionary(uniqueKeysWithValues: KeyBindingDefaults.windows.map { ($0.id, $0) })
        #expect(windows["unloadTab"]?.shortcuts == [])
        #expect(windows["unloadTab"]?.inCommandBar == true)
        #expect(windows["unloadTab"]?.name == "Unload Tab")
    }
}
