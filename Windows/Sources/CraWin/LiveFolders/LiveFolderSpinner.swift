import Foundation
import WinAppSDK
import WindowsFoundation
import WinUI

/// The Mac's spinner on a live folder while it refreshes (a mini NSProgressIndicator where the refresh
/// button sits): the projection has no ProgressRing, so the refresh glyph turns, one turn a second,
/// at 30 frames a second while any folder in the sidebar is refreshing. The sidebar hands it the glyphs'
/// transforms as it builds and clears them as it builds again.
@MainActor
final class LiveFolderSpinner {
    private var transforms: [CompositeTransform] = []
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private var angle = 0.0

    /// A transform for a glyph `size` DIPs square, turning from the next frame.
    func transform(size: Double) -> CompositeTransform {
        let transform = CompositeTransform()
        transform.centerX = size / 2
        transform.centerY = size / 2
        transform.rotation = angle
        transforms.append(transform)
        start()
        return transform
    }

    /// The sidebar is drawn again: its old glyphs are gone.
    func reset() {
        transforms = []
        try? timer?.stop()
        timer = nil
    }

    private func start() {
        guard timer == nil, let queue = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil,
              let timer = try? queue.createTimer() else { return }
        timer.interval = TimeSpan(duration: 33 * 10_000)
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.tick() }
        try? timer.start()
        self.timer = timer
    }

    private func tick() {
        angle = (angle + 12).truncatingRemainder(dividingBy: 360)
        for transform in transforms { transform.rotation = angle }
    }
}
