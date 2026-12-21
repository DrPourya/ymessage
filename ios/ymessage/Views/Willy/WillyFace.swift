import SwiftUI

/// The faint face inside the light, as on Android (ui/AuraFace.kt): only eyes and a mouth, soft and behind the glow.
/// Expressions glide in 0.45 s; linked, it does something now and then; apart, it hangs its head and looks at the floor.
struct WillyFace: View {
    let mood: WillyMood
    @State private var brain = WillyFaceBrain()
    /// Seconds are counted from here: a Float of today's full clock only moves in steps of 64 s, which froze the face.
    @State private var start = Date()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { timeline in
            Canvas { ctx, size in
                let now = Float(max(0, timeline.date.timeIntervalSince(start)))
                let ink = scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.16)
                brain.draw(in: &ctx, size: size, now: now, target: mood, still: still, ink: ink)
            }
        }
        .blur(radius: 1.2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FaceMood { var smile: Float, joy: Float, open: Float, sad: Float }

/// Head offset, tilt (degrees), eye direction (-1...1), extra eye opening, right-eye wink, squash and yawn.
private struct Motion {
    var dx: Float = 0, dy: Float = 0, tilt: Float = 0, lx: Float = 0, ly: Float = 0
    var open: Float = 1, wink: Float = 0, sx: Float = 1, sy: Float = 1, yawn: Float = 0

    func mix(_ to: Motion, _ s: Float) -> Motion {
        Motion(dx: lerp(dx, to.dx, s), dy: lerp(dy, to.dy, s), tilt: lerp(tilt, to.tilt, s), lx: lerp(lx, to.lx, s),
               ly: lerp(ly, to.ly, s), open: lerp(open, to.open, s), wink: lerp(wink, to.wink, s), sx: lerp(sx, to.sx, s),
               sy: lerp(sy, to.sy, s), yawn: lerp(yawn, to.yawn, s))
    }
}

private final class WillyFaceBrain {
    private static let glideS: Float = 0.45, blendS: Float = 0.3, speed: Float = 2

    private var mood: WillyMood?
    private var shown = FaceMood(smile: 0.3, joy: 0, open: 1, sad: 0)
    private var from = FaceMood(smile: 0.3, joy: 0, open: 1, sad: 0)
    private var glideAt: Float = -1
    private var prev: WillyMood = .quiet
    private var at: Float = 0, prevAt: Float = 0
    private var acts: FaceActs?, prevActs: FaceActs?
    private var nextBlink: Float = 0, blinkAt: Float = -1

    func draw(in ctx: inout GraphicsContext, size: CGSize, now: Float, target: WillyMood, still: Bool, ink: Color) {
        if mood == nil { mood = target; shown = Self.moodOf(target); at = now; acts = Self.actsFor(target); nextBlink = now + 3.5 }
        if target != mood {
            from = shown; glideAt = now
            prev = mood ?? target; prevAt = at; prevActs = acts
            mood = target; at = now; acts = Self.actsFor(target)
        }
        let g = still || glideAt < 0 ? 1 : ease((now - glideAt) / Self.glideS)
        let m = Self.moodOf(target)
        shown = FaceMood(smile: lerp(from.smile, m.smile, g), joy: lerp(from.joy, m.joy, g),
                         open: lerp(from.open, m.open, g), sad: lerp(from.sad, m.sad, g))
        let mv = still ? Motion() : motionAt(now)
        let u = Float(size.width * 0.53) / 112
        let open = shown.open * mv.open * (1 - (still ? 0 : blink(now)))
        drawFace(&ctx, cx: Float(size.width / 2), cy0: Float(size.height / 2), u: u, open: open, mv: mv, tint: ink)
    }

    private func blink(_ now: Float) -> Float {
        if blinkAt < 0 && now >= nextBlink { blinkAt = now }
        if blinkAt < 0 { return 0 }
        let p = now - blinkAt
        if p >= 0.28 { blinkAt = -1; nextBlink = now + 3.5 + Float.random(in: 0..<3); return 0 }
        return p < 0.11 ? p / 0.11 : 1 - (p - 0.11) / 0.17
    }

    private func motionAt(_ now: Float) -> Motion {
        let cur = Self.motion(mood ?? .quiet, now * Self.speed, (now - at) * Self.speed, acts)
        let s = ease((now - at) / Self.blendS)
        if s >= 1 { return cur }
        return Self.motion(prev, now * Self.speed, (now - prevAt) * Self.speed, prevActs).mix(cur, s)
    }

    private func drawFace(_ c: inout GraphicsContext, cx: Float, cy0: Float, u: Float, open: Float, mv: Motion, tint: Color) {
        let sad = shown.sad, joy = shown.joy
        let cy = cy0 + 4 * u * sad
        var ctx = c
        ctx.translateBy(x: CGFloat(mv.dx * u + cx), y: CGFloat(mv.dy * u + cy))
        ctx.rotate(by: .degrees(Double(mv.tilt)))
        ctx.scaleBy(x: CGFloat(mv.sx), y: CGFloat(mv.sy))
        let line = StrokeStyle(lineWidth: CGFloat(3.6 * u), lineCap: .round)
        func p(_ x: Float, _ y: Float) -> CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
        func ink(_ share: Float) -> Color { tint.opacity(Double(min(1, max(0, share)))) }
        for side: Float in [-1, 1] {
            let ex = side * 22 * u + mv.lx * 4 * u
            let ey = -8 * u + mv.ly * 3 * u
            let wink = side > 0 ? mv.wink : 0
            if joy < 0.99 {
                let h = max(0.06, 12 * open * (1 - wink)) * u
                let r = CGRect(x: CGFloat(ex - 4.5 * u), y: CGFloat(ey - h / 2), width: CGFloat(9 * u), height: CGFloat(h))
                ctx.fill(Path(ellipseIn: r), with: .color(ink(1 - joy)))
            }
            if joy > 0.01 {
                let flat = max(wink, 0.9 * mv.yawn)
                var path = Path()
                path.move(to: p(ex - 6 * u, ey + 2 * u))
                path.addQuadCurve(to: p(ex + 6 * u, ey + 2 * u), control: p(ex, ey + (2 - 9 * (1 - flat)) * u))
                ctx.stroke(path, with: .color(ink(joy)), style: line)
            }
            if sad > 0.01 {
                var path = Path()
                path.move(to: p(ex - side * 7 * u, ey - 11 * u - 4 * u * sad))
                path.addLine(to: p(ex + side * 6 * u, ey - 10 * u))
                ctx.stroke(path, with: .color(ink(sad)), style: line)
            }
        }
        let y = 16 * u
        let w = 11 * u + 2 * u * abs(shown.smile)
        var mouth = Path()
        mouth.move(to: p(-w, y))
        mouth.addQuadCurve(to: p(w, y), control: p(0, y + 11 * u * shown.smile))
        ctx.stroke(mouth, with: .color(ink(1 - mv.yawn)), style: line)
        if mv.yawn > 0.01 {
            let h = 14 * u * mv.yawn
            let r = CGRect(x: CGFloat(-6 * u), y: CGFloat(y + 2 * u - h / 2), width: CGFloat(12 * u), height: CGFloat(h))
            ctx.stroke(Path(ellipseIn: r), with: .color(ink(mv.yawn)), style: line)
        }
    }

    private static func moodOf(_ m: WillyMood) -> FaceMood {
        switch m {
        case .connected: FaceMood(smile: 1, joy: 1, open: 1, sad: 0)
        case .apart: FaceMood(smile: -0.7, joy: 0, open: 0.75, sad: 1)
        case .waiting: FaceMood(smile: 0, joy: 0, open: 0.9, sad: 0)
        case .quiet: FaceMood(smile: 0.3, joy: 0, open: 1, sad: 0)
        }
    }

    private static func actsFor(_ m: WillyMood) -> FaceActs? {
        switch m {
        case .connected: FaceActs(busy: false)
        case .waiting: FaceActs(busy: true)
        default: nil
        }
    }

    private static func motion(_ m: WillyMood, _ t: Float, _ te: Float, _ acts: FaceActs?) -> Motion {
        base(m, t, te).with(acts?.at(te))
    }

    private static func base(_ m: WillyMood, _ t: Float, _ te: Float) -> Motion {
        switch m {
        case .waiting:
            let pulse = 1 + 0.025 * sin(t * 3)
            return Motion(dy: sin(t * 3) * 0.6, ly: -0.15, open: 0.6, sx: pulse, sy: pulse)
        case .connected:
            return Motion(dy: sin(t * 1.4) * 1.5, tilt: sin(t * 0.7) * 3, open: 1 - 0.15 * ease((te - FaceActs.boredS) / 20))
        case .apart:
            return Motion(dy: 3 + sin(t * 0.6), tilt: sin(t * 0.35) * 3, lx: glance(t, 7, 1.6) * 0.6, ly: 0.45, open: 0.9)
        case .quiet:
            return Motion(dy: sin(t * 1.2) * 1.4, tilt: sin(t * 0.5) * 3, lx: glance(t, 5.5, 1.3))
        }
    }

    private static func glance(_ t: Float, _ period: Float, _ hold: Float) -> Float {
        let p = t.truncatingRemainder(dividingBy: period)
        let side: Float = Int(floor(t / period)) % 2 == 0 ? -1 : 1
        return side * (ease(p / 0.5) - ease((p - 0.5 - hold) / 0.5))
    }
}

private enum FaceAct: CaseIterable {
    case look, lookAround, lookUp, wink, hop, sway, nod, yawn

    var dur: Float {
        switch self {
        case .look, .sway: 4
        case .lookAround: 5
        case .lookUp: 3.5
        case .wink: 1.2
        case .hop: 1.4
        case .nod: 2.4
        case .yawn: 7
        }
    }
}

private extension Motion {
    func with(_ a: (act: FaceAct, p: Float, side: Float)?) -> Motion {
        guard let a else { return self }
        let p = a.p
        let e = ease(p / 0.2) * (1 - ease((p - 0.8) / 0.2))
        let tau = 2 * Float.pi
        var m = self
        switch a.act {
        case .look: m.lx = a.side * e; m.tilt += a.side * 3 * e; m.dx += a.side * 1.5 * e
        case .lookAround: m.lx = sin(p * tau) * min(1, e * 2); m.ly = -0.3 * e
        case .lookUp: m.ly = -e; m.lx = 0.4 * a.side * e; m.dy -= e
        case .wink: m.wink = sin(p * .pi)
        case .hop:
            let h = sin(p * .pi)
            m.dy -= 6 * h; m.sy = 1 + 0.06 * h; m.sx = 1 - 0.04 * h
        case .sway: m.dx += sin(p * 2 * tau) * 3 * e; m.tilt += sin(p * 2 * tau) * 4 * e
        case .nod: m.dy += sin(p * 2 * tau) * 1.5 * e
        case .yawn:
            let y = ease(p / 0.35) * (1 - ease((p - 0.7) / 0.3))
            m.yawn = y; m.open = open * (1 - 0.85 * y); m.lx = lx * (1 - y); m.ly = ly * (1 - y) - 0.3 * y
            m.dy = dy - 2 * y; m.tilt = tilt * (1 - y) + sin(p * 30) * 0.6 * y; m.sy = sy + 0.04 * y
        }
        return m
    }
}

/// What the face does next, at random gaps, never the same thing twice in a row; a yawn only once bored.
private final class FaceActs {
    static let boredS: Float = 240
    private static let busyBoredS: Float = 30

    private let busy: Bool
    private var cur: FaceAct?
    private var curStart: Float = 0
    private var side: Float = 1
    private var last: FaceAct?
    private var sinceYawn = 99
    private var nextStart: Float

    init(busy: Bool) {
        self.busy = busy
        nextStart = busy ? Self.busyBoredS : 2.4 + (5 + Float.random(in: 0..<7))
    }

    private func gap() -> Float { busy ? 12 + Float.random(in: 0..<14) : 5 + Float.random(in: 0..<7) }

    private func pick(at: Float) -> FaceAct? {
        if busy { return Float.random(in: 0..<1) < 0.55 ? .yawn : nil }
        var pool: [(FaceAct, Float)] = [(.look, 3), (.lookAround, 2), (.lookUp, 1.5), (.wink, 1.5), (.sway, 1.5), (.nod, 1), (.hop, 0.6)]
        if at >= Self.boredS && sinceYawn >= 2 { pool.append((.yawn, 3)) }
        pool.removeAll { $0.0 == last }
        var r = Float.random(in: 0..<1) * pool.reduce(0) { $0 + $1.1 }
        for (a, w) in pool { r -= w; if r <= 0 { return a } }
        return pool.last?.0
    }

    func at(_ te: Float) -> (act: FaceAct, p: Float, side: Float)? {
        while true {
            if let a = cur {
                if te < curStart + a.dur { return (a, (te - curStart) / a.dur, side) }
                cur = nil
                nextStart = curStart + a.dur + gap()
                continue
            }
            if te < nextStart { return nil }
            guard let next = pick(at: nextStart) else { nextStart += gap(); continue }
            cur = next; curStart = nextStart; side = Bool.random() ? 1 : -1
            sinceYawn = next == .yawn ? 0 : sinceYawn + 1
            last = next
        }
    }
}

private func lerp(_ a: Float, _ b: Float, _ s: Float) -> Float { a + (b - a) * s }

private func ease(_ x: Float) -> Float { x <= 0 ? 0 : x >= 1 ? 1 : x * x * (3 - 2 * x) }
