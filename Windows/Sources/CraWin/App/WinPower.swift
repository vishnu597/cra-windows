import WinSDK

/// The Mac's PowerSource: whether the PC runs on its battery, for Power saving mode's "On battery"
/// (#1068). A desktop without a battery, or a status Windows can't read, counts as plugged in.
enum WinPower {
    static var onBattery: Bool {
        var status = SYSTEM_POWER_STATUS()
        guard GetSystemPowerStatus(&status) else { return false }
        return status.ACLineStatus == 0  // 0 offline (battery), 1 online, 255 unknown
    }
}
