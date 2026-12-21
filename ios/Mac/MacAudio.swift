import AVFoundation
import Foundation
@_spi(YMApp) import YMCore

/// Two-way call audio on the Mac: microphone → codec → link, link → playout buffer → speakers.
/// State lives on `q`; the render thread only touches `playout`, `captureRing` and the ringback generator.
final class MacAudio: @unchecked Sendable {
    var send: (AudioFrame) -> Void = { _ in }
    var log: (String) -> Void = { _ in }

    private let q = DispatchQueue(label: "ymessage.audio", qos: .userInteractive)
    private let lock = UnfairLock()
    private var engine = AVAudioEngine()
    private var coder: VoiceCoder = PcmuCoder(rate: 16000)
    private var playout = PlayoutBuffer(rate: 16000)
    private let captureRing = SampleRing(capacity: 96000)
    private var converter: AVAudioConverter?
    private var pending: [Int16] = []
    private var pump: DispatchSourceTimer?
    private var configObserver: NSObjectProtocol?
    private var running = false
    private var wanted = false
    private var voiceProcessing = true
    private var rebuilds = 0
    private var uplinkSeq: UInt16 = 0
    private var lastSeq: UInt16?
    private var callActive = false
    private var phoneTakesUplink = true
    private var muted = false
    private var ringGate = RingbackGate()

    private static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    // MARK: Called by the model

    func dialed() {
        lock.withLock { ringGate.dialed(now: Self.now) }
        q.async { self.begin() }
    }

    func callChanged(_ call: CallInfo) {
        lock.withLock {
            ringGate.update(cid: call.cid, state: call.state, outgoing: !call.isIncoming, alerting: call.alerting, now: Self.now)
        }
    }

    func configure(_ start: AudioStart) {
        q.async {
            self.coder = Self.makeCoder(start)
            self.lastSeq = nil
            self.phoneTakesUplink = true
            self.teardown()
            self.begin()
        }
    }

    func stop() {
        lock.withLock { ringGate.stop() }
        q.async {
            self.wanted = false
            self.lastSeq = nil
            self.teardown()
        }
    }

    func setCallActive(_ on: Bool) { q.async { self.callActive = on } }
    func setPhoneTakesUplink(_ on: Bool) { q.async { self.phoneTakesUplink = on } }
    func setMuted(_ on: Bool) { q.async { self.muted = on } }
    func receive(_ frame: AudioFrame) {
        let arrival = DispatchTime.now().uptimeNanoseconds
        q.async { self.play(frame, at: arrival) }
    }

    private static func makeCoder(_ start: AudioStart) -> VoiceCoder {
        if start.codec == "opus", let opus = OpusCoder(rate: Double(start.rate), bitrate: start.bitrate ?? 32000) { return opus }
        return PcmuCoder(rate: Double(start.rate))
    }

    // MARK: Engine

    private func begin() {
        wanted = true
        rebuilds = 0
        build()
    }

    private func build() {
        guard wanted, !running else { return }
        do { try startEngine() } catch {
            log("call audio: engine failed (\(error)), voice processing \(voiceProcessing)")
            teardown()
            voiceProcessing = false
            rebuildSoon()
        }
    }

    private func rebuildSoon() {
        guard rebuilds < 10 else { return log("call audio: gave up restarting the engine") }
        rebuilds += 1
        q.asyncAfter(deadline: .now() + 0.2) { self.build() }
    }

    private func startEngine() throws {
        engine = AVAudioEngine()
        playout = PlayoutBuffer(rate: coder.rate)
        captureRing.clear()
        pending.removeAll()
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { try connectMicrophone() }
        connectSpeaker()
        engine.prepare()
        try engine.start()
        running = true
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.q.async { self?.deviceChanged() }
        }
        startPump()
        log("call audio: started at \(Int(coder.rate)) Hz, voice processing \(voiceProcessing)")
    }

    private func connectMicrophone() throws {
        let input = engine.inputNode
        if voiceProcessing {
            try input.setVoiceProcessingEnabled(true)
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: coder.rate, channels: 1, interleaved: true) else {
            return log("call audio: no microphone")
        }
        converter = AVAudioConverter(from: mono, to: target)
        let ring = captureRing
        let sink = AVAudioSinkNode { _, frames, buffers in
            let first = buffers.pointee.mBuffers
            if let samples = first.mData?.assumingMemoryBound(to: Float.self) {
                ring.write(samples, Int(frames), stride: max(1, Int(first.mNumberChannels)))
            }
            return noErr
        }
        engine.attach(sink)
        engine.connect(input, to: sink, format: format)
    }

    private func connectSpeaker() {
        let rate = coder.rate
        let playout = playout
        var ringback = RingbackTone(rate: rate)
        let source = AVAudioSourceNode(format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!) { [weak self] _, _, frames, buffers in
            guard let out = UnsafeMutableAudioBufferListPointer(buffers)[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            playout.pull(into: out, count: Int(frames))
            if let self, self.lock.withLock({ self.ringGate.plays(now: Self.now) }) { ringback.fill(out, count: Int(frames)) }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: source.outputFormat(forBus: 0))
    }

    private func startPump() {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: q)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.drainCapture() }
        timer.resume()
        pump = timer
    }

    /// Headphones plugged in, AirPods connected: the engine stopped itself and its formats are stale.
    private func deviceChanged() {
        guard running, !engine.isRunning else { return }
        teardown()
        rebuildSoon()
    }

    private func teardown() {
        pump?.cancel()
        pump = nil
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine.stop()
        converter = nil
        running = false
    }

    // MARK: Frames

    private func play(_ frame: AudioFrame, at arrival: UInt64) {
        guard running, frame.codec == coder.id else { return }
        var missing = 0
        if let lastSeq {
            let gap = Int(Int16(bitPattern: frame.seq &- lastSeq))
            guard gap > 0 else { return }
            missing = min(gap - 1, 50)
        }
        lastSeq = frame.seq
        // Concealment continues from the last decoded frame, so it runs before this one is decoded.
        if (1...2).contains(missing) {
            for _ in 0..<missing {
                guard let filler = coder.conceal() else { break }
                playout.push(filler, at: arrival, concealed: true)
                missing -= 1
            }
        }
        let pcm = coder.decode(frame.payload)
        if Self.loudness(pcm) > 300 { lock.withLock { if ringGate.armed { ringGate.farEndHeard() } } }
        playout.push(pcm, at: arrival, missing: missing)
    }

    private static func loudness(_ pcm: [Int16]) -> Double {
        (pcm.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, pcm.count))).squareRoot()
    }

    private func drainCapture() {
        guard running, let converter else { return }
        let count = captureRing.available
        guard count > 0, let captured = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(count)) else { return }
        captured.frameLength = AVAudioFrameCount(captureRing.read(into: captured.floatChannelData![0], count))
        let capacity = Double(count) * converter.outputFormat.sampleRate / converter.inputFormat.sampleRate + 16
        guard let resampled = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(capacity)) else { return }
        var fed = false
        converter.convert(to: resampled, error: nil) { _, status in
            status.pointee = fed ? .noDataNow : .haveData
            defer { fed = true }
            return fed ? nil : captured
        }
        guard callActive, phoneTakesUplink else { return pending.removeAll() }
        pending.append(contentsOf: UnsafeBufferPointer(start: resampled.int16ChannelData![0], count: Int(resampled.frameLength)))
        sendFullFrames()
    }

    private func sendFullFrames() {
        let size = Int(coder.rate / 50)
        while pending.count >= size {
            let samples = muted ? [Int16](repeating: 0, count: size) : Array(pending.prefix(size))
            pending.removeFirst(size)
            guard let payload = coder.encode(samples) else { continue }
            send(AudioFrame(codec: coder.id, seq: uplinkSeq, payload: payload))
            uplinkSeq &+= 1
        }
    }
}

/// 425 Hz, one second on and four off: the ringback of Iranian and most European networks.
private struct RingbackTone {
    let rate: Double
    private var clock = 0

    init(rate: Double) { self.rate = rate }

    mutating func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        let on = Int(rate), period = Int(rate * 5), ramp = Int(rate * 0.005)
        for i in 0..<count {
            let position = clock % period
            let envelope = position >= on ? 0 : Double(min(position, on - position, ramp)) / Double(ramp)
            out[i] = Float(0.12 * envelope * sin(2 * .pi * 425 * Double(position) / rate))
            clock += 1
        }
    }
}
