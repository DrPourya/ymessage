import Perception
import SwiftUI
@_spi(YMApp) import YMCore

/// Full-screen call UI laid out like the iOS 26 Phone call screen (measured on a 430pt iPhone): the caller's photo
/// tinted behind everything, "ymessage Audio – 00:45" over a large thin name, two rows of Liquid Glass buttons at
/// the bottom. iOS shows its own screen only for incoming calls; for a call started in an app there is no public way
/// to bring it up, so this one copies it. Actions go through CallKit so the system call state stays in sync.
struct InCallView: View {
    @Environment(\.appModel) private var model
    #if DEBUG
    @State private var keypad = ProcessInfo.processInfo.arguments.contains("-YMDemoKeypad")
    #else
    @State private var keypad = false
    #endif
    @State private var typed = ""
    @State private var poster: CallPoster?
    @State private var addingNumber: String?

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        if let call = model.callScreen {
            ZStack {
                CallBackdrop(poster: poster)
                VStack(spacing: 0) {
                    header(call).padding(.top, 42)
                    Spacer(minLength: 12)
                    if keypad {
                        KeypadPad(typed: $typed) { d in model.calls.dtmf(call.uuid, d) }
                            .padding(.bottom, 55)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    } else if call.state == "ringing" {
                        incomingControls(call).padding(.bottom, 26)
                    } else {
                        topRow(call).padding(.bottom, 28)
                    }
                    if call.state != "ringing" { bottomRow(call).padding(.bottom, 26) }
                }
                .padding(.horizontal, 24)
            }
            .foregroundStyle(.white)
            .preferredColorScheme(.dark)
            .addContactSheet($addingNumber)
            .animation(.easeInOut(duration: 0.2), value: keypad)
            .onChangeCompat(of: call.uuid) { _ in keypad = false; typed = "" }
            .task(id: call.number) {
                poster = CallPoster(photo: model.photo(for: call.number))
                // The small picture shows at once; the sharp one replaces it when read.
                if let full = await model.fullPhoto(for: call.number), let sharp = CallPoster(data: full) { poster = sharp }
            }
        }
    }

    private func header(_ call: CallScreen) -> some View {
        VStack(spacing: 10) {
            // The keypad hides the status line but keeps its place, so the name does not move.
            CallStatusText(call: call, app: CallStatusText.appName)
                .font(.system(size: 20, weight: .medium)).opacity(keypad ? 0 : 0.9)
                .accessibilityIdentifier("incall.status")
            if keypad && !typed.isEmpty {
                Text(typed).font(.system(size: 52, weight: .thin)).lineLimit(1).minimumScaleFactor(0.4)
                    .environment(\.layoutDirection, .leftToRight)
            } else {
                Text(call.name ?? model.formatted(call.number))
                    .font(.system(size: 60, weight: .thin))
                    .lineLimit(1).minimumScaleFactor(0.4)
            }
            if !keypad, let badge = LinkQualityBadge(callState: call.state, link: model.linkState) { badge }
            if !keypad, call.name == nil, model.canAddContact(call.number) {
                Button { addingNumber = call.number } label: { Label("Add to Contacts", systemImage: "person.badge.plus") }
                    .font(.system(size: 15, weight: .medium)).buttonStyle(.plain)
                    .accessibilityIdentifier("incall.addContact")
            }
            notices(call)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func notices(_ call: CallScreen) -> some View {
        if CallAudioNotice.forCall(state: call.state, helper: model.status?.helper) == .needsWifi {
            // The Android phone's audio helper is down and cannot start without Wi-Fi: the call has no audio at all.
            Label("No call audio: turn on Wi-Fi on the Android phone for a moment.", systemImage: "speaker.slash.fill")
                .font(.footnote.weight(.medium)).foregroundStyle(.yellow)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                .accessibilityIdentifier("incall.noAudio")
        }
        if let w = model.micWarning, call.state != "ended" {
            // The other side cannot hear this iPhone (#14): say it where the call is, not only in the Link tab.
            Label(Microphone.text(w), systemImage: "mic.slash.fill")
                .font(.footnote.weight(.medium)).foregroundStyle(.yellow)
                .multilineTextAlignment(.center).padding(.top, 4)
        }
    }

    /// Speaker (or Audio with an accessory), Hold where the Phone app has FaceTime, Mute.
    private func topRow(_ call: CallScreen) -> some View {
        HStack(spacing: CallMetrics.columnGap) {
            if call.routes.contains(where: { !$0.kind.isBuiltIn }) {
                AudioRouteMenu(call: call) { model.calls.selectRoute($0) }
            } else {
                CallKey(icon: "speaker.wave.2.fill", label: "Speaker", on: call.speaker) { model.calls.setSpeaker(!call.speaker) }
                    .accessibilityIdentifier("incall.speaker")
            }
            CallKey(icon: "pause.fill", label: "Hold", on: call.held) { model.calls.setHeld(call.uuid, !call.held) }
                .disabled(call.state != "active" && call.state != "holding")
                .accessibilityIdentifier("incall.hold")
            CallKey(icon: "mic.slash.fill", label: "Mute", on: call.muted) { model.calls.setMuted(call.uuid, !call.muted) }
                .accessibilityIdentifier("incall.mute")
        }
        .disabled(call.state == "ended")
    }

    /// More, End, Keypad; with the keypad open: End as a red ✕ and "Hide Keypad".
    private func bottomRow(_ call: CallScreen) -> some View {
        HStack(alignment: .top, spacing: CallMetrics.columnGap) {
            Group {
                if keypad { Color.clear.frame(width: CallMetrics.key, height: CallMetrics.key) }
                else { moreMenu(call).disabled(call.state == "ended") }
            }
            // During a busy / failure tone End stays: it stops the tone at once.
            CallKey(icon: keypad ? "xmark" : "phone.down.fill", label: keypad ? nil : "End", tint: .red) { model.calls.end(call.uuid) }
                .disabled(call.state == "ended" && call.endTone == nil)
                .accessibilityLabel(Text("End"))
                .accessibilityIdentifier("incall.end")
            if keypad {
                Button("Hide Keypad") { keypad = false }
                    .font(.system(size: 15)).buttonStyle(.plain)
                    .fixedSize()
                    .frame(width: CallMetrics.key, height: CallMetrics.key)
                    .accessibilityIdentifier("incall.keypad.hide")
            } else {
                CallKey(icon: "circle.grid.3x3.fill", label: "Keypad", on: false) { keypad = true }
                    .disabled(call.state == "ended")
                    .accessibilityIdentifier("incall.keypad")
            }
        }
    }

    private func moreMenu(_ call: CallScreen) -> some View {
        Menu {
            if let sim = model.simName(call.sub) { Section(sim) {} }
            Button { model.showCallScreen = false; model.callScreenDismissed = true; Router.shared.tab = .contacts } label: {
                Label("Contacts", systemImage: "person.crop.circle")
            }
            .accessibilityIdentifier("incall.contacts")
            Button {} label: { Label("Add Call", systemImage: "person.badge.plus") }
                .disabled(true)
                .accessibilityIdentifier("incall.add")
            Button { model.showCallScreen = false; model.callScreenDismissed = true } label: {
                Label("Hide Call Screen", systemImage: "chevron.down")
            }
            .accessibilityIdentifier("incall.hide")
        } label: {
            CallCircle(icon: "ellipsis", on: false)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("incall.more")
        .callLabel("More")
    }

    private func incomingControls(_ call: CallScreen) -> some View {
        HStack {
            CallKey(icon: "phone.down.fill", label: "Decline", tint: .red) { model.calls.end(call.uuid) }
                .accessibilityIdentifier("incall.decline")
            Spacer()
            CallKey(icon: "phone.fill", label: "Accept", tint: .green) { model.calls.answer(call.uuid) }
                .accessibilityIdentifier("incall.accept")
        }
        .padding(.horizontal, 22)
    }
}

/// Sizes measured on the Phone app's call screen (iOS 26, 430pt wide): 80pt buttons 128pt apart, labels 9pt below.
enum CallMetrics {
    static let key: CGFloat = 80
    static let columnGap: CGFloat = 48
}

/// The caller's photo and the colour the screen is tinted with, worked out once per call.
struct CallPoster {
    let image: UIImage
    let tint: Color

    init?(photo base64: String?) {
        guard let base64, let data = Data(base64Encoded: base64) else { return nil }
        self.init(data: data)
    }

    init?(data: Data) {
        guard let image = UIImage(data: data) else { return nil }
        self.image = image
        tint = Color(uiColor: Self.tint(of: image))
    }

    /// The photo's average colour, made bright and saturated enough to colour the whole screen like a poster.
    private static func tint(of image: UIImage) -> UIColor {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let pixel = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format)
            .image { _ in image.draw(in: CGRect(x: 0, y: 0, width: 1, height: 1)) }
        guard let data = pixel.cgImage?.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return .systemGray }
        let average = UIColor(red: CGFloat(bytes[0]) / 255, green: CGFloat(bytes[1]) / 255, blue: CGFloat(bytes[2]) / 255, alpha: 1)   // theme: ok, colour read from the caller's photo
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        average.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(0.75, s * 1.4 + 0.15), brightness: 0.95, alpha: 1)   // theme: ok, poster tint derived from the photo
    }
}

/// The photo filling the screen in one colour, like a contact poster; without a photo a plain dark gradient.
struct CallBackdrop: View {
    let poster: CallPoster?

    var body: some View {
        ZStack {
            Color.black
            if let poster {
                GeometryReader { geo in
                    Image(uiImage: poster.image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                        .grayscale(1).colorMultiply(poster.tint)
                }
                Color.black.opacity(0.22)
            } else {
                LinearGradient(colors: [Color.gray.opacity(0.55), Color.gray.opacity(0.18)], startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
    }
}

/// "ymessage Audio – 00:42", "calling…", "On hold", "Call ended" – ticking once a second.
struct CallStatusText: View {
    let call: CallScreen
    /// Shown before the duration, as CallKit does ("<app> Audio – 00:42"); nil for the duration alone.
    var app: String? = nil

    static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ""
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(status(at: ctx.date)).monospacedDigit()
        }
    }

    private func status(at now: Date) -> String {
        switch call.state {
        case "dialing", "connecting": String(localized: "calling…")
        case "ringing": String(localized: "Incoming call")
        case "holding": String(localized: "On hold")
        case "ended":
            switch call.endTone {
            case .busy: String(localized: "Busy")
            case .congestion: String(localized: "Call failed")
            case nil: String(localized: "Call ended")
            }
        default:
            if let t = call.connectedAt {
                withApp(Duration.seconds(Int(now.timeIntervalSince(t))).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2))))
            } else { "" }
        }
    }

    private func withApp(_ duration: String) -> String {
        guard let app, !app.isEmpty else { return duration }
        return String(localized: "\(app) Audio – \(duration)")
    }
}

/// The call's audio menu once a headset, car or other accessory is available (like the Phone app's "Audio"):
/// iPhone, Speaker and each accessory, with the current one checked. It follows routes chosen elsewhere.
struct AudioRouteMenu: View {
    let call: CallScreen
    let select: (String) -> Void

    static func icon(_ k: RouteKind) -> String {
        switch k {
        case .receiver: "iphone"
        case .speaker: "speaker.wave.2.fill"
        case .bluetooth: "headphones"
        case .car: "car.fill"
        case .wired: "headphones"
        case .usb: "cable.connector"
        case .airPlay: "airplayaudio"
        case .other: "speaker.wave.2.fill"
        }
    }

    var body: some View {
        Menu {
            ForEach(call.routes) { r in
                let name = r.id == RouteOption.speakerID ? String(localized: "Speaker") : r.name
                Button { select(r.id) } label: {
                    Label(name, systemImage: r.id == call.selectedRoute ? "checkmark" : Self.icon(r.kind))
                }
            }
        } label: {
            CallCircle(icon: Self.icon(call.route == .receiver ? .speaker : call.route), on: !call.route.isBuiltIn || call.speaker)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Audio"))
        .callLabel("Audio")
    }
}

/// One call button: a Liquid Glass circle (it stretches under the finger like the system's) with its label below.
struct CallKey: View {
    let icon: String
    var label: LocalizedStringKey?
    var on = false
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) { CallCircle(icon: icon, on: on, tint: tint) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            .callLabel(label)
    }
}

/// The glass circle of a call button; white with a dark symbol while it is on.
struct CallCircle: View {
    let icon: String
    let on: Bool
    var tint: Color?

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 27, weight: .medium))
            .foregroundStyle(on ? Color.black : Color.white)
            .frame(width: CallMetrics.key, height: CallMetrics.key)
            .callGlass(tint: tint, on: on)
    }
}

/// The label under a call button, outside the button or menu so a menu cannot move its circle.
private struct CallLabel: ViewModifier {
    let label: LocalizedStringKey?
    @Environment(\.isEnabled) private var enabled

    @ViewBuilder func body(content: Content) -> some View {
        let column = VStack(spacing: 9) {
            content
            // A key without a label keeps the label's height, so the ✕ on the keypad sits where End does.
            Text(label ?? " ").font(.system(size: 15)).opacity(label == nil ? 0 : 1)
                .accessibilityHidden(true)
        }
        .opacity(enabled ? 1 : 0.45)
        .accessibilityElement(children: .combine)
        if let label { column.accessibilityLabel(Text(label)) } else { column }
    }
}

/// DTMF keypad on the call screen: the Phone app's glass keys with their letters.
struct KeypadPad: View {
    @Binding var typed: String
    let send: (String) -> Void
    private let keys: [[(String, String)]] = [
        [("1", ""), ("2", "ABC"), ("3", "DEF")],
        [("4", "GHI"), ("5", "JKL"), ("6", "MNO")],
        [("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ")],
        [("*", ""), ("0", "+"), ("#", "")],
    ]

    var body: some View {
        VStack(spacing: 23) {
            ForEach(keys.indices, id: \.self) { r in
                HStack(spacing: CallMetrics.columnGap) {
                    ForEach(keys[r], id: \.0) { k in
                        Button {
                            typed.append(k.0)
                            send(k.0)
                        } label: {
                            VStack(spacing: -2) {
                                Text(k.0).font(.system(size: 38, weight: .regular))
                                if !k.1.isEmpty { Text(k.1).font(.system(size: 10, weight: .bold)).tracking(2) }
                            }
                            .frame(width: CallMetrics.key, height: CallMetrics.key)
                            .callGlass(tint: nil, on: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("dtmf.\(k.0)")
                    }
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

private extension View {
    func callLabel(_ label: LocalizedStringKey?) -> some View { modifier(CallLabel(label: label)) }

    /// Interactive Liquid Glass circle on iOS 26; a material circle before it. A key that is on is solid white.
    @ViewBuilder func callGlass(tint: Color?, on: Bool) -> some View {
        if on {
            background(Color.white, in: Circle())
        } else if #available(iOS 26, *) {
            glassEffect(tint.map { Glass.regular.tint($0).interactive() } ?? .regular.interactive(), in: Circle())
        } else if let tint {
            background(tint, in: Circle())
        } else {
            background(.ultraThinMaterial, in: Circle())
        }
    }
}

/// Green strip on top of the app while a call runs with the call screen hidden.
struct ReturnToCallBanner: View {
    @Environment(\.appModel) private var model

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        if let call = model.callScreen, !model.showCallScreen, call.state != "ended" {
            Button {
                model.callScreenDismissed = false
                model.showCallScreen = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "phone.fill")
                    Text("Touch to return to call").font(.footnote.weight(.semibold))
                    Spacer()
                    CallStatusText(call: call).font(.footnote)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color.green)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("call.return")
        }
    }
}
