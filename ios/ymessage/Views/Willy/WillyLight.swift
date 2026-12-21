import Foundation

/// Willy («ویلی»), the plsV light with a face, as on the Android phone (ui/AuraLight.kt): one set of numbers per mood,
/// eased so a change of mood reads as a slow breath, never a blink.
enum WillyMood: Equatable {
    case quiet, waiting, connected, apart

    /// Moods a ring goes out on reaching and comes back in on leaving.
    var isLinked: Bool { self == .connected }
}

struct WillyParams {
    var a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>
    var energy: Float = 0.6, radius: Float = 0.25, turb: Float = 0.5, breath: Float = 0.07, rate: Float = 0.9
    var ring: Float = 0.3, merge: Float = 0, flick: Float = 0, dim: Float = 0, speed: Float = 0.35, ease: Float = 1.2

    private static let teal = SIMD3<Float>(0.08, 0.62, 0.95)
    private static let violet = SIMD3<Float>(0.55, 0.35, 1)
    private static let blue = SIMD3<Float>(0.3, 0.42, 1)
    private static let cyan = SIMD3<Float>(0.2, 0.88, 1)
    private static let red = SIMD3<Float>(1, 0.26, 0.3)
    private static let rose = SIMD3<Float>(0.95, 0.2, 0.5)
    private static let amber = SIMD3<Float>(1, 0.5, 0.28)

    static func target(_ mood: WillyMood) -> WillyParams {
        var p = WillyParams(a: blue, b: violet, c: cyan)
        switch mood {
        case .quiet: break
        case .waiting:
            (p.a, p.b, p.c) = (cyan, blue, violet)
            p.radius = 0.22; p.energy = 0.95; p.merge = 0.45; p.breath = 0.1; p.rate = 1.1; p.ring = 0.45; p.speed = 0.28
        case .connected:
            (p.a, p.b, p.c) = (blue, teal, SIMD3(0.5, 0.45, 1))
            p.energy = 0.85; p.radius = 0.33; p.turb = 0.55; p.breath = 0.08; p.rate = 0.7; p.ring = 0.35; p.speed = 0.3
        case .apart:
            (p.a, p.b, p.c) = (red, rose, amber)
            p.energy = 0.75; p.radius = 0.24; p.turb = 0.45; p.breath = 0.06; p.rate = 0.5; p.ring = 0.25; p.speed = 0.2; p.ease = 1
        }
        return p
    }
}

/// Steps the light towards its mood each frame and plays the ring when the phones link or part.
final class WillyEngine {
    private(set) var cur = WillyParams.target(.quiet)
    private(set) var t = Float.random(in: 0..<50)
    private(set) var bp: Float = 0
    let fx = WillyFx()
    private var prevMood: WillyMood?

    func step(dt: Float, now: Float, mood: WillyMood) {
        let g = WillyParams.target(mood)
        if let prev = prevMood, prev != mood {
            if mood.isLinked { fx.start(.connect, now: now) } else if prev.isLinked { fx.start(.disconnect, now: now) }
        }
        prevMood = mood
        fx.step(now: now)
        let k = 1 - exp(-dt * g.ease)
        func e(_ x: Float, _ y: Float) -> Float { x + (y - x) * k }
        cur.energy = e(cur.energy, g.energy); cur.radius = e(cur.radius, g.radius); cur.turb = e(cur.turb, g.turb)
        cur.breath = e(cur.breath, g.breath); cur.rate = e(cur.rate, g.rate); cur.ring = e(cur.ring, g.ring)
        cur.merge = e(cur.merge, g.merge); cur.flick = e(cur.flick, g.flick); cur.dim = e(cur.dim, g.dim)
        cur.speed = e(cur.speed, g.speed)
        cur.a += (g.a - cur.a) * k; cur.b += (g.b - cur.b) * k; cur.c += (g.c - cur.c) * k
        t += dt * cur.speed
        bp += dt * cur.rate
    }
}

/// The one-off ring: out from the light on linking, faintly back in on parting. Every output starts and ends neutral.
final class WillyFx {
    enum Kind { case connect, disconnect }

    private(set) var energy: Float = 1, wave: Float = 0, waveA: Float = 0, lift: Float = 0
    private var kind: Kind?
    private var startedAt: Float = 0

    func start(_ kind: Kind, now: Float) { self.kind = kind; startedAt = now }

    func step(now: Float) {
        (energy, wave, waveA, lift) = (1, 0, 0, 0)
        guard let kind else { return }
        let el = now - startedAt
        switch kind {
        case .connect:
            let u = el / 3.2
            if u >= 1 { self.kind = nil; return }
            let out = 1 - pow(1 - u, 4)
            wave = 0.14 + 1.25 * out
            waveA = 0.8 * pow(1 - u, 2) * min(1, u * 6)
            lift = 0.06 * out
            energy = 1 + 0.18 * sin(.pi * u) * (1 - u)
        case .disconnect:
            let u = el / 1.9
            if u >= 1 { self.kind = nil; return }
            let s = u * u * (3 - 2 * u)
            let bump = sin(.pi * u)
            wave = 0.14 + 0.95 * (1 - s)
            waveA = 0.5 * bump
            lift = 0.03 * (1 - s)
            energy = 1 - 0.25 * bump
        }
    }
}
