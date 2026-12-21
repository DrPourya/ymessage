import AVFoundation
import Foundation
import YMCore

/// 20 ms mono voice codec.
protocol VoiceCoder: AnyObject {
    var id: AudioFrame.Codec { get }
    var rate: Double { get }
    func encode(_ pcm: [Int16]) -> Data?
    func decode(_ data: Data) -> [Int16]
    /// The codec's own concealment for one lost 20 ms frame (nil: none).
    func conceal() -> [Int16]?
}

extension VoiceCoder { func conceal() -> [Int16]? { nil } }

final class PcmuCoder: VoiceCoder {
    let id = AudioFrame.Codec.pcmu
    /// 8 kHz as G.711 is meant; 16 kHz when the Android phone sends µ-law at its helper's rate (DownlinkRate).
    let rate: Double
    init(rate: Double = 8000) { self.rate = rate }
    func encode(_ pcm: [Int16]) -> Data? { G711.encode(pcm) }
    func decode(_ data: Data) -> [Int16] { G711.decode(data) }
}

/// Opus through AudioToolbox (raw RFC 6716 packets, interoperable with Android's MediaCodec Opus).
final class OpusCoder: VoiceCoder {
    let id = AudioFrame.Codec.opus
    let rate: Double
    private let pcmFormat: AVAudioFormat
    private let opusFormat: AVAudioFormat
    private let encoder: AVAudioConverter
    private let decoder: AVAudioConverter
    /// libopus decoder when available: the same packets, plus packet-loss concealment that continues the voice
    /// (AudioToolbox has none). AudioToolbox decodes only if libopus cannot start.
    private let lib: LibOpusDecoder?

    init?(rate: Double = 16000, bitrate: Int = 32000) {
        self.rate = rate
        guard let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true) else { return nil }
        var asbd = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
                                               mFramesPerPacket: UInt32(rate / 50), mBytesPerFrame: 0, mChannelsPerFrame: 1,
                                               mBitsPerChannel: 0, mReserved: 0)
        guard let opus = AVAudioFormat(streamDescription: &asbd),
              let enc = AVAudioConverter(from: pcm, to: opus),
              let dec = AVAudioConverter(from: opus, to: pcm) else { return nil }
        enc.bitRate = bitrate
        pcmFormat = pcm; opusFormat = opus; encoder = enc; decoder = dec
        lib = LibOpusDecoder(rate: Int(rate))
    }

    func encode(_ pcm: [Int16]) -> Data? {
        guard !pcm.isEmpty, let buf = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(pcm.count)) else { return nil }
        buf.frameLength = AVAudioFrameCount(pcm.count)
        pcm.withUnsafeBufferPointer { buf.int16ChannelData![0].update(from: $0.baseAddress!, count: pcm.count) }
        let out = AVAudioCompressedBuffer(format: opusFormat, packetCapacity: 2, maximumPacketSize: 1500)
        var fed = false
        var err: NSError?
        _ = encoder.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buf
        }
        guard out.packetCount > 0, let desc = out.packetDescriptions?[0] else { return nil }
        return Data(bytes: out.data.advanced(by: Int(desc.mStartOffset)), count: Int(desc.mDataByteSize))
    }

    func decode(_ data: Data) -> [Int16] {
        guard !data.isEmpty else { return [] }
        if let lib { return lib.decode(data) }
        let cb = AVAudioCompressedBuffer(format: opusFormat, packetCapacity: 1, maximumPacketSize: max(1, data.count))
        data.withUnsafeBytes { cb.data.copyMemory(from: $0.baseAddress!, byteCount: data.count) }
        cb.packetDescriptions?[0] = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0,
                                                                 mDataByteSize: UInt32(data.count))
        cb.packetCount = 1
        cb.byteLength = UInt32(data.count)
        guard let out = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(rate / 50 * 3)) else { return [] }
        var fed = false
        var err: NSError?
        _ = decoder.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return cb
        }
        return Array(UnsafeBufferPointer(start: out.int16ChannelData![0], count: Int(out.frameLength)))
    }
}

extension OpusCoder {
    func conceal() -> [Int16]? { lib.map { $0.conceal(samples: Int(rate / 50)) }.flatMap { $0.isEmpty ? nil : $0 } }
}
