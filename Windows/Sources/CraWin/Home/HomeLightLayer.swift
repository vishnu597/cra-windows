import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// The home page's first-time light (CraCore HomeLight; the Mac's HomePowerUp, drawn by Metal there): the wash over the
/// page and the light round the search bar, under everything the page holds but its background, and never in the way of a click. The
/// pictures are worked out off the UI thread; a frame asked for while the last is still being drawn is skipped.
@MainActor
final class HomeLightLayer {
    let root = Grid()
    private let page = WinUI.Image()
    private let halo = WinUI.Image()
    private var pageBitmap: WriteableBitmap?
    private var haloBitmap: WriteableBitmap?
    private var artist: Artist?
    private var busy = false
    /// The first picture is on the page: the light's time 0 can start.
    private(set) var ready = false

    /// The light for one page and bar, made and drawn on a queue of its own.
    private final class Artist: @unchecked Sendable {
        struct Setup: Equatable, Sendable {
            var width: Double
            var height: Double
            var bar: CGRect
            var colors: [RGB]
            var dark: Bool
        }
        static let queue = DispatchQueue(label: "cra.home.light", qos: .userInteractive)
        let setup: Setup
        /// Only on `queue`.
        private var made: (wash: HomeLight.Wash, halo: HomeLight.Halo)?

        init(_ setup: Setup) { self.setup = setup }

        func frame(at time: Double) -> (wash: Pixels?, halo: Pixels?) {
            let m = made ?? (HomeLight.Wash(width: setup.width, height: setup.height, colors: setup.colors),
                             HomeLight.Halo(barWidth: Double(setup.bar.width), barHeight: Double(setup.bar.height),
                                            colors: setup.colors, dark: setup.dark))
            made = m
            return (m.wash.frame(at: time).map { Pixels(width: m.wash.width, height: m.wash.height, bgra: $0) },
                    m.halo.frame(at: time).map { Pixels(width: m.halo.width, height: m.halo.height, bgra: $0) })
        }
    }

    init() {
        root.isHitTestVisible = false
        for image in [page, halo] {
            image.stretch = .fill
            image.horizontalAlignment = .left
            image.verticalAlignment = .top
            root.children.append(image)
        }
        root.visibility = .collapsed
    }

    /// The light for a page `width` × `height` with its search bar at `bar`: from nothing, or moved while it plays.
    func set(width: Double, height: Double, bar: CGRect, colors: [RGB], dark: Bool) {
        let setup = Artist.Setup(width: width, height: height, bar: bar, colors: colors, dark: dark)
        guard setup != artist?.setup else { return }
        artist = Artist(setup)
        let inset = HomeLight.haloInset
        page.width = width
        page.height = height
        halo.width = Double(bar.width) + inset * 2
        halo.height = Double(bar.height) + inset * 2
        halo.margin = Thickness(left: Double(bar.minX) - inset, top: Double(bar.minY) - inset, right: 0, bottom: 0)
        root.visibility = .visible
    }

    /// The light `time` seconds in.
    func draw(at time: Double) {
        guard !busy, let artist, let dispatcher = (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil else { return }
        busy = true
        let queue = UncheckedSendable(value: dispatcher)
        let arrived: @MainActor (Pixels?, Pixels?) -> Void = { [weak self] wash, ring in
            guard let self else { return }
            self.busy = false
            // Stopped, or the page changed its size meanwhile.
            guard self.artist === artist else { return }
            Self.show(wash, on: self.page, &self.pageBitmap)
            Self.show(ring, on: self.halo, &self.haloBitmap)
            self.ready = true
        }
        let done = UncheckedSendable(value: arrived)
        Artist.queue.async {
            let frame = artist.frame(at: time)
            _ = try? queue.value.tryEnqueue { onMain { done.value(frame.wash, frame.halo) } }
        }
    }

    func stop() {
        artist = nil
        ready = false
        root.visibility = .collapsed
        page.source = nil
        halo.source = nil
        pageBitmap = nil
        haloBitmap = nil
    }

    /// `pixels` in the bitmap already on screen when it is the same size, so a frame makes no new one.
    private static func show(_ pixels: Pixels?, on image: WinUI.Image, _ bitmap: inout WriteableBitmap?) {
        guard let pixels else {
            image.source = nil
            bitmap = nil
            return
        }
        if let shown = bitmap, Int(shown.pixelWidth) == pixels.width, Int(shown.pixelHeight) == pixels.height, pixels.write(to: shown) { return }
        bitmap = pixels.bitmap()
        image.source = bitmap
    }
}
