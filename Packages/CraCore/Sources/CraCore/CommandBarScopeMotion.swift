import Foundation

/// What Tab into a scope (and Backspace out of it) does to the command bar, in time (Arc's CommandBarContainer, 1.171,
/// read from its binary; the Mac draws it with Core Animation in CommandBarView.bounce and showSplash, Windows frame by
/// frame from these numbers):
/// - the bar bounces: arc_commandBarBounce, a spring toward 0.95 (damping ratio 0.9, response 0.7) cut off after 0.1 s
///   and played back, so it dips about 1 % and is whole again at 0.2 s;
/// - a site's colour washes through the inside: 0.42 of the colour, holding for 0.17 s and gone after a second
///   (`innerSplashCurve`, sampled off a 100 fps recording of Arc).
public enum CommandBarScopeMotion {
    /// Each half of the bounce.
    public static let bounceDuration = 0.1
    /// The scale the spring heads for.
    public static let bounceTarget = 0.95
    public static let springDampingRatio = 0.9
    public static let springResponse = 0.7
    /// The colour inside the bar, at its strongest.
    public static let splashOpacity = 0.42
    public static let splashDuration = 1.0

    /// How much of the site's colour shows inside Arc's bar after Tab, relative to the start.
    public static let innerSplashCurve: [(time: Double, level: Double)] = [
        (0, 1), (0.17, 1), (0.21, 0.89), (0.27, 0.67), (0.33, 0.52), (0.39, 0.36), (0.45, 0.30), (0.51, 0.23),
        (0.57, 0.185), (0.69, 0.107), (0.75, 0.078), (0.87, 0.06), (0.93, 0.026), (1, 0),
    ]

    /// The scope changed: the bar bounces when it gained or lost one (Arc doesn't between two scopes).
    public static func bounces(from old: Bool, to new: Bool) -> Bool { old != new }

    /// The bar's scale `t` seconds into the bounce: 1 before and after it.
    public static func scale(at t: Double) -> Double {
        guard t > 0, t < 2 * bounceDuration else { return 1 }
        let run = t <= bounceDuration ? t : 2 * bounceDuration - t
        return 1 + (bounceTarget - 1) * springProgress(run)
    }

    /// The fraction of the way a unit-mass spring (CASpringAnimation's stiffness (2π/response)², damping
    /// 4π·ratio/response) has gone toward its target after `t` seconds from rest.
    public static func springProgress(_ t: Double) -> Double {
        let omega = 2 * .pi / springResponse
        let zeta = springDampingRatio
        let damped = omega * (1 - zeta * zeta).squareRoot()
        let decay = exp(-zeta * omega * t)
        return 1 - decay * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
    }

    /// The opacity of the site's colour inside the bar `t` seconds after Tab: the curve, scaled.
    public static func splash(at t: Double) -> Double {
        guard t >= 0, t < splashDuration else { return 0 }
        let curve = innerSplashCurve
        let x = t / splashDuration
        guard let next = curve.firstIndex(where: { $0.time >= x }), next > 0 else { return splashOpacity * curve[0].level }
        let a = curve[next - 1], b = curve[next]
        let f = (x - a.time) / (b.time - a.time)
        return splashOpacity * (a.level + (b.level - a.level) * f)
    }
}
