import MetalKit
import SwiftUI
import YMCore

extension WillyMood {
    /// Linked: the happy blue light. Anything else: red and sad, as on the phone and iPhone.
    init(mac state: YMLink.State) { self = state.isConnected ? .connected : .apart }
}

/// Marks where the face sits in the scrolling page; the light asks it every frame, so both move as one.
final class WillyMacAnchor { weak var view: NSView? }

struct WillyMacAnchorView: NSViewRepresentable {
    let anchor: WillyMacAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

/// The plsV light behind a whole page, centred on the anchored face. Same shader as the iPhone.
struct WillyMacLight: NSViewRepresentable {
    let mood: WillyMood
    let anchor: WillyMacAnchor

    func makeNSView(context: Context) -> WillyMacMetalView { WillyMacMetalView() }

    func updateNSView(_ view: WillyMacMetalView, context: Context) {
        view.mood = mood
        view.anchor = anchor
    }
}

final class WillyMacMetalView: MTKView, MTKViewDelegate {
    var mood: WillyMood = .quiet
    var anchor: WillyMacAnchor?
    private var centre: CGPoint = .zero

    private let engine = WillyEngine()
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var lastFrame: CFTimeInterval = 0
    private let born = CACurrentMediaTime()
    private static let downscale: CGFloat = 3

    init() {
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        autoResizeDrawable = false
        colorPixelFormat = .bgra8Unorm
        preferredFramesPerSecond = 60
        delegate = self
        guard let device, let library = try? device.makeLibrary(source: willyMetal, options: nil) else { return }
        queue = device.makeCommandQueue()
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "willyVertex")
        d.fragmentFunction = library.makeFunction(name: "willyFragment")
        d.colorAttachments[0].pixelFormat = colorPixelFormat
        pipeline = try? device.makeRenderPipelineState(descriptor: d)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        isPaused = window == nil
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard bounds.width >= 1, bounds.height >= 1 else { return }
        let scale = (window?.backingScaleFactor ?? 2) / Self.downscale
        let size = CGSize(width: (bounds.width * scale).rounded(.up), height: (bounds.height * scale).rounded(.up))
        if drawableSize != size { drawableSize = size }
        guard let pipeline, let queue, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let now = CACurrentMediaTime()
        let dt = lastFrame == 0 ? 10 : Float(min(0.1, now - lastFrame))
        lastFrame = now
        followAnchor()
        engine.step(dt: dt, now: Float(now - born), mood: mood)
        var u = uniforms(scale: Float(scale))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<WillyUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    /// The face's middle in this view's points, top-left origin; kept when the face is not on screen yet.
    private func followAnchor() {
        guard let face = anchor?.view, face.window === window else { return }
        let f = face.convert(face.bounds, to: self)
        centre = CGPoint(x: f.midX, y: isFlipped ? f.midY : bounds.height - f.midY)
    }

    private func uniforms(scale k: Float) -> WillyUniforms {
        let w = Float(drawableSize.width), h = Float(drawableSize.height)
        let cx = Float(centre.x) * k, cy = Float(centre.y) * k
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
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
}
