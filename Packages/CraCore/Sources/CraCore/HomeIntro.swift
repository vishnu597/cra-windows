#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The home page coming in (the Mac's HomeSegmentsMark, RiseHomeView.sitesIn and extrasIn) as values at a moment, for a
/// shell that sets its views frame by frame (Windows' XAML): the mark's segments swing round the circle's centre into
/// place one after another, the site cards land behind them, then the page's extras. Seconds count from the light's first
/// frame (HomeLight).
public enum HomeIntro {
    /// How one part of the page is drawn at a moment; at rest nothing is moved.
    public struct Pose: Equatable, Sendable {
        /// Radians clockwise on screen.
        public var angle: Double
        public var opacity: Double
        public var scale: Double
        /// Points down the screen.
        public var dy: Double

        public init(angle: Double = 0, opacity: Double = 1, scale: Double = 1, dy: Double = 0) {
            self.angle = angle
            self.opacity = opacity
            self.scale = scale
            self.dy = dy
        }

        public static let rest = Pose()
    }

    /// The segments' swing.
    public static let swing = HomeMotion.Spring(response: 0.6, dampingFraction: 0.78)
    /// How long a segment takes to fade in.
    public static let segmentFade: Double = 0.22
    /// A site card waits this much smaller and lower.
    public static let siteScale: Double = 0.86
    public static let siteDrop: Double = 12
    /// An extra waits this much lower.
    public static let extraDrop: Double = 8

    /// How far along `spring` a move from 0 to 1 is `elapsed` seconds in: it can pass 1 and come back.
    public static func progress(_ spring: HomeMotion.Spring, elapsed: Double) -> Double {
        guard elapsed > 0 else { return 0 }
        var v = HomeMotion.Value(0)
        v.target = 1
        v.advance(by: elapsed, on: spring)
        return v.value
    }

    /// When segment `i` (HomeMark.segments order) sets off.
    public static func segmentDelay(_ i: Int) -> Double { 0.05 + Double(i) * 0.03 }

    /// Segment `i`, turned about the circle's centre: the top one starts furthest round, so they fan in and close the C
    /// one after another, anticlockwise on screen.
    public static func segment(_ i: Int, at t: Double) -> Pose {
        let e = t - segmentDelay(i)
        let from = 1.4 + Double(i) * 0.45
        return Pose(angle: from * (1 - progress(swing, elapsed: e)),
                    opacity: e <= 0 ? 0 : TimingCurve.easeOut.value(from: 0, to: 1, elapsed: e, duration: segmentFade))
    }

    /// Site card `i` from the left.
    public static func site(_ i: Int, at t: Double) -> Pose {
        let e = t - RiseLayout.sitesDelay - Double(i) * HomeMotion.stagger
        let p = progress(HomeMotion.bouncy, elapsed: e)
        return Pose(opacity: fade(e), scale: siteScale + (1 - siteScale) * p, dy: siteDrop * (1 - p))
    }

    /// Extra `i` from the top of the page (the greeting first), after a row of `sites` cards.
    public static func extra(_ i: Int, sites: Int, at t: Double) -> Pose {
        let e = t - extraDelay(i, sites: sites)
        return Pose(opacity: fade(e), dy: extraDrop * (1 - progress(HomeMotion.smooth, elapsed: e)))
    }

    static func extraDelay(_ i: Int, sites: Int) -> Double {
        RiseLayout.sitesDelay + Double(sites) * HomeMotion.stagger + 0.05 + Double(i) * 0.05
    }

    private static func fade(_ elapsed: Double) -> Double { min(1, max(0, progress(HomeMotion.smooth, elapsed: elapsed))) }

    /// When everything is at rest on a page of `sites` cards and `extras` extras.
    public static func duration(sites: Int, extras: Int) -> Double {
        let mark = segmentDelay(HomeMark.segments.count - 1) + HomeMotion.settle(swing)
        let cards = sites > 0
            ? RiseLayout.sitesDelay + Double(sites - 1) * HomeMotion.stagger + max(HomeMotion.settle(HomeMotion.bouncy), HomeMotion.settle(HomeMotion.smooth))
            : 0
        let rest = extras > 0 ? extraDelay(extras - 1, sites: sites) + HomeMotion.settle(HomeMotion.smooth) : 0
        return max(mark, cards, rest)
    }
}

/// A press on a card in the row of sites (the Mac's HomeSiteControl and RiseHomeView.dragTile): a click until the pointer
/// has moved more than 4 points, then a drag, the card following the pointer and the others leaving open the slot it
/// would land in.
public struct HomeSiteDrag: Equatable, Sendable {
    /// How far the pointer moves before the press is a drag.
    public static let threshold: Double = 4
    /// A dragged card's scale.
    public static let lift: Double = 1.08
    /// The others making room, and the dragged one settling in its slot.
    public static let slideSeconds: Double = 0.28
    public static let settleSeconds: Double = 0.32
    public static let curve = TimingCurve(0.2, 0.9, 0.25, 1)

    /// The card pressed, and the shown cards' frames, left to right.
    public let from: Int
    public let slots: [CGRect]
    public private(set) var isDragging = false
    /// The slot it would land in now.
    public private(set) var landing: Int
    /// How far the card is from its slot.
    public private(set) var offset = CGSize.zero

    /// Nil when `index` isn't one of the shown cards.
    public init?(index: Int, slots: [CGRect]) {
        guard slots.indices.contains(index) else { return nil }
        from = index
        landing = index
        self.slots = slots
    }

    /// The pointer is `dx`, `dy` points from where it was pressed. True when the other cards have to make room anew.
    public mutating func move(dx: Double, dy: Double) -> Bool {
        if !isDragging {
            guard (dx * dx + dy * dy).squareRoot() > Self.threshold else { return false }
            isDragging = true
        }
        offset = CGSize(width: dx, height: dy)
        let to = HomeSites.dropIndex(x: slots[from].midX + CGFloat(dx), slots: slots)
        guard to != landing else { return false }
        landing = to
        return true
    }

    /// The slot card `i` sits in while the dragged one would land in `landing`.
    public func slot(of i: Int) -> Int {
        if i == from { return landing }
        return HomeSites.moving(Array(slots.indices), from: from, to: landing).firstIndex(of: i) ?? i
    }

    /// The row in its new order; nil when nothing moved (a click, or a card put back).
    public func dropped<T>(_ row: [T]) -> [T]? {
        guard isDragging, landing != from else { return nil }
        return HomeSites.moving(row, from: from, to: landing)
    }
}
