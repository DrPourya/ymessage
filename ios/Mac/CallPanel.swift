import AppKit
import AVFoundation
import SwiftUI
import YMCore

/// The ringing and in-call card in the screen's top right corner.
@MainActor
final class CallPanel {
    static let shared = CallPanel()
    private lazy var panel = FloatingPanel(content: CallCard(onResize: { [weak self] in self?.place() }))

    func setVisible(_ visible: Bool) {
        guard visible else { return panel.orderOut(nil) }
        guard !panel.isVisible else { return }
        place()
        panel.orderFrontRegardless()
    }

    private func place() {
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.place(topLeft: NSPoint(x: area.maxX - panel.fittingSize.width - 12, y: area.maxY - 12))
    }
}

private struct CallCard: View {
    let onResize: () -> Void
    @State private var showsKeypad = false
    private var model: MacModel { .shared }

    var body: some View {
        VStack(spacing: 14) {
            if let call = model.panelCall {
                header(call)
                if let badge = LinkQualityBadge(callState: call.state, link: model.linkState) {
                    badge.onAppear { DispatchQueue.main.async(execute: onResize) }
                }
                if model.contact(for: call.num) == nil, MacModel.canCall(call.num) {
                    Button("افزودن به مخاطبین…", systemImage: "person.badge.plus") { saveContact(call.num) }
                        .buttonStyle(.link).onAppear { DispatchQueue.main.async(execute: onResize) }
                }
                if showsKeypad && !call.isRinging { Keypad { model.sendDigit($0, in: call) } }
            }
        }
        .padding(14)
        .frame(width: 340)
        .panelCard()
        .onChange(of: showsKeypad) { DispatchQueue.main.async(execute: onResize) }
        .onChange(of: model.panelCall?.cid) { showsKeypad = false }
    }

    /// The name is asked for in the main window, which may be closed or behind other apps during a call.
    private func saveContact(_ number: String) {
        AppDelegate.showMainWindow()
        model.savingNumber = number
    }

    private func header(_ call: CallInfo) -> some View {
        HStack(spacing: 10) {
            Avatar(contact: model.contact(for: call.num), size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.contact(for: call.num)?.name ?? call.name ?? MacModel.display(call.num)).font(.headline).lineLimit(1)
                CallStatus(call: call, sim: model.simName(call.sub)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if !call.isRinging {
                RoundButton(icon: model.muted ? "mic.slash.fill" : "mic.fill", label: String(localized: "بی‌صدا"), color: model.muted ? .accentColor : .primary) { model.setMuted(!model.muted) }
                RoundButton(icon: "circle.grid.3x3.fill", label: String(localized: "صفحه‌کلید"), color: .primary) { showsKeypad.toggle() }
            }
            RoundButton(icon: "phone.down.fill", label: call.isRinging ? String(localized: "رد تماس") : String(localized: "پایان تماس"), color: .red) { model.hangUp(call) }
            if call.isRinging { RoundButton(icon: "phone.fill", label: String(localized: "جواب دادن"), color: .green) { model.answer(call) } }
        }
    }
}

private struct CallStatus: View {
    let call: CallInfo
    let sim: String?

    var body: some View {
        if call.state == "active", let since = call.since {
            Text(Date(timeIntervalSince1970: Double(since) / 1000), style: .timer).monospacedDigit()
        } else { Text([title, sim].compactMap { $0 }.joined(separator: " · ")) }
    }

    private var title: String {
        switch call.state {
        case "ringing": String(localized: "تماس ورودی")
        case "active": String(localized: "در حال مکالمه")
        case "holding": String(localized: "در انتظار")
        default: String(localized: "در حال تماس…")
        }
    }
}

struct RoundButton: View {
    let icon: String
    let label: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
                .frame(width: 34, height: 34).liquidGlass(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct Keypad: View {
    let press: (String) -> Void
    private static let letters = ["2": "ABC", "3": "DEF", "4": "GHI", "5": "JKL", "6": "MNO", "7": "PQRS", "8": "TUV", "9": "WXYZ", "0": "+"]
    private static let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["*", "0", "#"]]

    var body: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 10) {
            ForEach(Self.rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { key in
                        Button { press(key) } label: {
                            VStack(spacing: -2) {
                                Text(verbatim: key).font(.system(size: 24, weight: .regular))
                                Text(verbatim: Self.letters[key] ?? "").font(.system(size: 8, weight: .bold)).tracking(1.5)
                            }
                            .frame(width: 56, height: 56).liquidGlass(Circle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// Plays macOS's own ringtone from where the system keeps it.
@MainActor
final class Ringer {
    static let shared = Ringer()
    private var player: AVAudioPlayer?
    private static let ringtone = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Reflection.m4r")

    /// `quietly`: a second call while talking.
    func start(quietly: Bool) {
        guard player == nil else { return }
        player = try? AVAudioPlayer(contentsOf: Self.ringtone)
        player?.numberOfLoops = -1
        player?.volume = quietly ? 0.15 : 1
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }
}
