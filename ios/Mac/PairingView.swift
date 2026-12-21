import AVFoundation
import SwiftUI
import Vision

struct PairingView: View {
    @State private var usesCamera = false
    @State private var isWrong = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "qrcode.viewfinder").font(.system(size: 56)).foregroundStyle(.green)
            Text("وصل کردن گوشی اندروید").font(.title)
            Text("در برنامهٔ اندروید، افزودن دستگاه را بزنید و کد QR را جلوی دوربین مک بگیرید.").foregroundStyle(.secondary)
            if usesCamera { QRCamera(found: pair).frame(width: 360, height: 240).clipShape(RoundedRectangle(cornerRadius: 16)) }
            else { Button("اسکن با دوربین", action: openCamera).buttonStyle(.borderedProminent) }
            if isWrong { Text("این کد جفت‌سازی درست نیست.").foregroundStyle(.red) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: openCamera)
    }

    private func openCamera() {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            DispatchQueue.main.async {
                usesCamera = allowed
                if !allowed { MacModel.shared.lastError = String(localized: "اجازهٔ دوربین را از تنظیمات مک، بخش Privacy › Camera بدهید.") }
            }
        }
    }

    private func pair(_ text: String) { isWrong = !MacModel.shared.pair(text) }
}

/// Mac webcams give no QR metadata through AVCaptureMetadataOutput, so frames go through Vision instead.
private struct QRCamera: NSViewRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Scanner { Scanner(found: found) }
    func updateNSView(_ view: NSView, context: Context) {}
    static func dismantleNSView(_ view: NSView, coordinator: Scanner) { coordinator.stop() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let preview = AVCaptureVideoPreviewLayer(session: context.coordinator.session)
        preview.videoGravity = .resizeAspectFill
        view.layer = preview
        view.wantsLayer = true
        context.coordinator.start()
        return view
    }

    final class Scanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
        let session = AVCaptureSession()
        private let found: (String) -> Void
        private let queue = DispatchQueue(label: "ymessage.camera")
        private var lastText: String?

        init(found: @escaping (String) -> Void) { self.found = found }

        func start() {
            queue.async { [self] in
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
                      session.canAddInput(input), session.canAddOutput(output) else { return }
                session.addInput(input)
                session.addOutput(output)
                output.setSampleBufferDelegate(self, queue: queue)
                session.startRunning()
            }
        }

        func stop() { queue.async { [self] in session.stopRunning() } }

        func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let frame = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            try? VNImageRequestHandler(cvPixelBuffer: frame).perform([request])
            guard let text = request.results?.compactMap(\.payloadStringValue).first, text != lastText else { return }
            lastText = text
            DispatchQueue.main.async { [found] in found(text) }
        }
    }
}
