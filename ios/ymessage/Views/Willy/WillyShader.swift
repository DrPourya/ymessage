import MetalKit
import SwiftUI

#if os(iOS)
/// Where Willy sits on screen, in window points. Not observable on purpose: a scroll moves the light without
/// re-rendering the page around it.
final class WillyAnchor {
    var frame: CGRect = .zero { didSet { if frame != oldValue { moved?() } } }
    fileprivate var moved: (() -> Void)?
}

/// The plsV light, full screen, centred on [anchor]: the Android shader (ui/AuraShader.kt) in Metal, drawn at a third
/// of the size and scaled up (it is all soft light). Never clipped or masked.
struct WillyLightView: UIViewRepresentable {
    let mood: WillyMood
    let anchor: WillyAnchor

    func makeUIView(context: Context) -> WillyMetalView {
        let view = WillyMetalView(anchor: anchor)
        view.mood = mood
        return view
    }

    func updateUIView(_ view: WillyMetalView, context: Context) {
        view.mood = mood
    }
}

final class WillyMetalView: MTKView, MTKViewDelegate {
    var mood: WillyMood = .quiet { didSet { if mood != oldValue { setNeedsDisplay() } } }

    private let anchor: WillyAnchor
    private let engine = WillyEngine()
    private let still = UIAccessibility.isReduceMotionEnabled
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var lastFrame: CFTimeInterval = 0
    private let born = CACurrentMediaTime()

    init(anchor: WillyAnchor) {
        self.anchor = anchor
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        isOpaque = true
        autoResizeDrawable = false
        colorPixelFormat = .bgra8Unorm
        preferredFramesPerSecond = 30
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        delegate = self
        if let device {
            queue = device.makeCommandQueue()
            pipeline = Self.makePipeline(device: device, format: colorPixelFormat)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(run), name: UIApplication.didBecomeActiveNotification, object: nil)
        anchor.moved = { [weak self] in if self?.still == true { self?.setNeedsDisplay() } }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if still { setNeedsDisplay() }
    }

    /// Sized on every frame, not on layout: a call opens the app in the background before its views have a size, and
    /// a light drawn then would be one pixel stretched over the whole screen. False while there is nothing to draw on.
    private func fitDrawable() -> Bool {
        guard bounds.width >= 1, bounds.height >= 1 else { return false }
        // Not `contentScaleFactor`: MTKView rewrites it whenever `drawableSize` is set, so each frame would shrink the
        // drawable again, down to one pixel (the light then fills the whole screen).
        let scale = max(1, traitCollection.displayScale) / Self.downscale
        let size = CGSize(width: (bounds.width * scale).rounded(.up), height: (bounds.height * scale).rounded(.up))
        if drawableSize != size { drawableSize = size }
        return true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        run()
    }

    @objc private func run() {
        isPaused = window == nil || still
        enableSetNeedsDisplay = still
        if still { setNeedsDisplay() }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard fitDrawable(), let pipeline, let queue, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        // The drawable must be the size just asked for: any other (a stale 1 x 1 one) would be stretched over the screen.
        let texture = pass.colorAttachments[0].texture
        guard texture?.width == Int(drawableSize.width), texture?.height == Int(drawableSize.height) else {
            noteWrongSize(texture: texture)
            encoder.endEncoding()
            return
        }
        let nowAbs = CACurrentMediaTime()
        let dt = lastFrame == 0 || still ? 10 : Float(min(0.1, nowAbs - lastFrame))
        lastFrame = nowAbs
        engine.step(dt: dt, now: Float(nowAbs - born), mood: mood)
        var u = uniforms()
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<WillyUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private var lastNote: CFTimeInterval = 0

    /// Written to willy-log.txt (next to link-log.txt) at most every 30 s, to see on the phone how often it happens.
    private func noteWrongSize(texture: MTLTexture?) {
        let now = CACurrentMediaTime()
        guard now - lastNote > 30,
              let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        lastNote = now
        let line = "\(Date()) drawable \(texture?.width ?? 0)x\(texture?.height ?? 0), wanted \(drawableSize), bounds \(bounds.size), scale \(contentScaleFactor)\n"
        let url = dir.appendingPathComponent("willy-log.txt")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: url) }
    }

    private func uniforms() -> WillyUniforms {
        let w = Float(drawableSize.width), h = Float(drawableSize.height)
        let k = Float(drawableSize.width / max(bounds.width, 1))
        let a = anchor.frame
        let local = a == .zero ? CGPoint(x: bounds.midX, y: bounds.height * 0.12) : convert(CGPoint(x: a.midX, y: a.midY), from: nil)
        let cx = Float(local.x) * k, cy = Float(local.y) * k
        let dark = traitCollection.userInterfaceStyle == .dark
        let bg: SIMD3<Float> = dark ? .zero : SIMD3(242, 242, 247) / 255
        let c = engine.cur, fx = engine.fx
        return WillyUniforms(
            resCenter: SIMD4(w, h, cx, h - cy),
            a: SIMD4(c.a, 0), b: SIMD4(c.b, 0), c: SIMD4(c.c, 0), bg: SIMD4(bg, 0),
            p0: SIMD4(1, engine.t, engine.bp, dark ? 0 : 1),
            p1: SIMD4(c.energy * fx.energy, c.radius, c.turb, c.breath),
            p2: SIMD4(c.ring, min(1, c.merge), fx.wave, fx.waveA),
            p3: SIMD4(fx.lift, c.flick, c.dim, 0)
        )
    }

    private static let downscale: CGFloat = 3

    private static func makePipeline(device: MTLDevice, format: MTLPixelFormat) -> MTLRenderPipelineState? {
        guard let library = try? device.makeLibrary(source: willyMetal, options: nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "willyVertex")
        d.fragmentFunction = library.makeFunction(name: "willyFragment")
        d.colorAttachments[0].pixelFormat = format
        return try? device.makeRenderPipelineState(descriptor: d)
    }
}

#endif

struct WillyUniforms {
    var resCenter: SIMD4<Float>
    var a: SIMD4<Float>, b: SIMD4<Float>, c: SIMD4<Float>, bg: SIMD4<Float>
    var p0: SIMD4<Float>, p1: SIMD4<Float>, p2: SIMD4<Float>, p3: SIMD4<Float>
}

// The Android AGSL (ui/AuraShader.kt) without the call's voice rim: y flipped the same way, atan2 for atan(y, x).
let willyMetal = """
#include <metal_stdlib>
using namespace metal;

struct U { float4 resCenter; float4 a; float4 b; float4 c; float4 bg; float4 p0; float4 p1; float4 p2; float4 p3; };
struct V { float4 pos [[position]]; };

vertex V willyVertex(uint id [[vertex_id]]) {
    float2 p = float2(float((id << 1) & 2), float(id & 2));
    V v;
    v.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return v;
}

static float h(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
static float n(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(h(i), h(i + float2(1.0, 0.0)), f.x), mix(h(i + float2(0.0, 1.0)), h(i + float2(1.0, 1.0)), f.x), f.y);
}
static float waveRing(float2 p, float radius, float alpha, float lift, float t) {
    float2 v = p - float2(0.0, lift);
    float a = atan2(v.y, v.x);
    float dw = length(v) - radius * (1.0 + 0.018 * sin(a * 5.0 + t * 2.0));
    float open = smoothstep(-0.95, 0.35, sin(a));
    return exp(-dw * dw / 0.0011) * alpha * (0.25 + 0.75 * open);
}
static float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 3; i++) { v += a * n(p); p = p * 2.03 + 17.0; a *= 0.5; }
    return v;
}

fragment float4 willyFragment(V in [[stage_in]], constant U& u [[buffer(0)]]) {
    float2 res = u.resCenter.xy;
    float2 fc = float2(in.pos.x, res.y - in.pos.y);
    float m = min(res.x, res.y) * u.p0.x;
    float2 p = (fc - u.resCenter.zw) / m;
    float t = u.p0.y;
    float3 A = u.a.xyz, B = u.b.xyz, C = u.c.xyz;
    float energy = u.p1.x, radius = u.p1.y, turb = u.p1.z, breath = u.p1.w;
    float ringK = u.p2.x, merge = u.p2.y, wave = u.p2.z, waveA = u.p2.w;
    float lift = u.p3.x, flick = u.p3.y, dim = u.p3.z;
    float2 w = float2(fbm(p * 1.7 + t * 0.07), fbm(p * 1.7 - t * 0.06 + 4.3)) - 0.5;
    float2 q = p + w * turb * 0.55;
    float br = 1.0 + breath * sin(u.p0.z);
    float r = max(radius * br, 0.001);
    float2 c1 = float2(-merge * 0.34, 0.0) + 0.05 * float2(sin(t * 0.5), cos(t * 0.4));
    float2 c2 = float2(merge * 0.34, 0.0) + 0.05 * float2(cos(t * 0.45), sin(t * 0.55));
    float2 c3 = 0.13 * float2(sin(t * 0.31 + 1.0), cos(t * 0.27)) * (1.0 - merge * 0.5);
    float g1 = exp(-dot(q - c1, q - c1) / (r * r));
    float g2 = exp(-dot(q - c2, q - c2) / (r * r * 0.8));
    float g3 = exp(-dot(q - c3, q - c3) / (r * r * 0.45));
    float3 col = A * g1 + B * g2 * 0.9 + C * g3 * 0.75;
    float d = length(q);
    float ang = atan2(q.y, q.x);
    float rr = (d - r * 1.3) / (0.022 + 0.025 * turb);
    float ring = exp(-rr * rr) * (0.5 + 0.5 * sin(ang * 3.0 + t * 1.3 + n(q * 3.0 + t) * 3.0));
    col += mix(A, B, 0.5 + 0.5 * sin(ang + t)) * ring * ringK;
    if (waveA > 0.005) {
        float wr = waveRing(p, wave, waveA, lift, t);
        float glow = clamp(g1 + g2 * 0.9 + g3 * 0.75 + ring * ringK, 0.0, 1.0);
        col += mix(A, C, 0.5) * wr * (1.0 - smoothstep(0.04, 0.55, glow));
    }
    float fl = 1.0 - flick * smoothstep(0.3, 0.8, n(float2(t * 1.1, 3.0))) * 0.7;
    col *= energy * fl;
    float3 lum = float3(dot(col, float3(0.299, 0.587, 0.114)));
    col = mix(col, lum, dim);
    float gr = (h(fc + fract(t)) - 0.5) / 200.0;
    float3 bg = u.bg.xyz;
    if (u.p0.w > 0.5) {
        float peak = max(max(col.r, col.g), max(col.b, 0.001));
        float3 hue = clamp(col / peak, 0.0, 1.0);
        float amount = (1.0 - exp(-peak * 1.5)) * 0.72;
        return float4(bg * mix(float3(1.0), hue, amount) + gr, 1.0);
    }
    return float4(bg + (1.0 - exp(-col * 1.5)) + gr, 1.0);
}
"""
