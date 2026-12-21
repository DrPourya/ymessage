# Module ymessage-core

The ymessage protocol for Kotlin and Java on any JVM 17 runtime and on Android: the pieces both ends of a ymessage link
use, independent of the transport (Bluetooth LE, a socket, memory). Wire format: `protocol/PROTOCOL.md`.

A session: parse a [online.ymessage.core.PairingCode], run [online.ymessage.core.CentralHandshake] (client) against
[online.ymessage.core.PeripheralHandshake] (phone) over [online.ymessage.core.Record]s read with
[online.ymessage.core.RecordReader], then exchange [online.ymessage.core.Message]s and [online.ymessage.core.AudioFrame]s sealed by
[online.ymessage.core.SecureSession]. Guide and examples: `docs/SDK-kotlin.md`.

# Package online.ymessage.core

Framing ([online.ymessage.core.Record], [online.ymessage.core.RecordReader]), P-256 keys and the handshake, the AES-GCM
record layer, the control message envelope and its type names ([online.ymessage.core.T]), body types (SMS, contacts,
calls) and the audio frame.

# Package online.ymessage.audio

Voice codecs for 20 ms mono PCM16 frames: [online.ymessage.audio.OpusCodec] (Concentus, pure Java) and
[online.ymessage.audio.PcmuCodec] (G.711 µ-law), plus a linear resampler.
