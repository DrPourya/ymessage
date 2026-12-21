import AppKit
import ApplicationServices
import Observation
import SwiftUI

/// Offers a texted one-time code under the field being typed in, like macOS does for codes in Messages.
/// The code is only ever typed when the user clicks it.
@MainActor @Observable
final class CodePanel {
    static let shared = CodePanel()
    fileprivate(set) var code = ""
    fileprivate(set) var sender = ""
    @ObservationIgnored private lazy var panel = FloatingPanel(content: CodeCard())
    @ObservationIgnored private var follower: Timer?
    fileprivate(set) var shownAt = Date.distantPast
    @ObservationIgnored private var closer: DispatchWorkItem?
    /// How long a text stays worth offering at all, and how long the card stays on screen.
    private static let freshFor: TimeInterval = 120
    static let onScreen: TimeInterval = 10

    @ObservationIgnored private var offered = Set<String>()

    /// Each text is offered once and only while fresh, so a resync never brings an old code back;
    /// the card closes itself after [onScreen] seconds, as the ring around its close button shows.
    func show(code: String, from sender: String, sentAt: Date, id: String) {
        guard sentAt.addingTimeInterval(Self.freshFor) > Date(), offered.insert(id).inserted else { return }
        self.code = code
        self.sender = sender
        Self.putOnPasteboard(code)
        shownAt = Date()
        follow()
        panel.orderFrontRegardless()
        follower?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        RunLoop.main.add(timer, forMode: .common)
        follower = timer
        let close = DispatchWorkItem { [weak self] in self?.hide() }
        closer?.cancel()
        closer = close
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.onScreen, execute: close)
    }

    func hide() {
        closer?.cancel()
        closer = nil
        follower?.invalidate()
        follower = nil
        panel.orderOut(nil)
        code = ""
    }

    func copy() {
        Self.putOnPasteboard(code)
        hide()
    }

    func fill() {
        let code = code
        guard Accessibility.isAllowed(ask: true) else { return copy() }
        hide()
        Accessibility.type(code)
    }

    static func putOnPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func follow() {
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let size = panel.fittingSize
        guard let field = Accessibility.focusedTextField() else {
            return panel.place(topLeft: NSPoint(x: area.midX - size.width / 2, y: area.maxY - 12))
        }
        let screen = NSScreen.screens.first { $0.frame.intersects(field) }?.visibleFrame ?? area
        let x = min(max(field.minX, screen.minX + 8), screen.maxX - size.width - 8)
        let fitsBelow = field.minY - 6 - size.height > screen.minY
        panel.place(topLeft: NSPoint(x: x, y: fitsBelow ? field.minY - 6 : field.maxY + 6 + size.height))
    }
}

private struct CodeCard: View {
    private var panel: CodePanel { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Button { panel.fill() } label: {
                Text(verbatim: "\u{2066}\(panel.code)\u{2069}")
                    .font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit().tracking(3)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .help("نوشتن کد در خانهٔ فعال")
            footer
        }
        .buttonStyle(.plain)
        .padding(12)
        .frame(width: 250)
        .panelCard()
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "message.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(.green, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text("کد یک‌بار مصرف").font(.system(size: 10)).foregroundStyle(.secondary)
                Text(verbatim: panel.sender).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { panel.hide() } label: { CountdownX(from: panel.shownAt) }.help("بستن").accessibilityLabel("بستن")
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Label("کپی شد · \u{2066}⌘V\u{2069}", systemImage: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.green)
                .padding(.horizontal, 9).frame(height: 24).background(.green.opacity(0.15), in: Capsule())
            Spacer(minLength: 8)
            Button { panel.copy() } label: {
                Label("کپی", systemImage: "doc.on.doc").font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10).frame(height: 24).liquidGlass(Capsule())
            }
            .help("کپی کد").accessibilityLabel("کپی کد")
        }
    }
}

/// The close button with a ring that runs out as the card's time does.
private struct CountdownX: View {
    let from: Date

    var body: some View {
        TimelineView(.animation) { context in
            let left = max(0, 1 - context.date.timeIntervalSince(from) / CodePanel.onScreen)
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 2)
                Circle().trim(from: 0, to: left).stroke(.secondary, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
            .frame(width: 20, height: 20)
        }
    }
}

@MainActor
private enum Accessibility {
    static func isAllowed(ask: Bool) -> Bool {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": ask] as CFDictionary)
    }

    /// The focused text field's frame in AppKit screen coordinates.
    static func focusedTextField() -> NSRect? {
        guard isAllowed(ask: false) else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        guard let focused = attribute(kAXFocusedUIElementAttribute, of: system), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        guard let role = attribute(kAXRoleAttribute, of: element) as? String, [kAXTextFieldRole, kAXComboBoxRole].contains(role),
              let position = attribute(kAXPositionAttribute, of: element), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = attribute(kAXSizeAttribute, of: element), CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size),
              size.width > 0, let primary = NSScreen.screens.first else { return nil }
        return NSRect(x: origin.x, y: primary.frame.maxY - origin.y - size.height, width: size.width, height: size.height)
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    /// One key press per digit, so pages with a separate box for each digit move along by themselves.
    static func type(_ text: String) {
        for (index, character) in text.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(index)) { press(character) }
        }
    }

    private static func press(_ character: Character) {
        let units = Array(String(character).utf16)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown)
            event?.flags = []
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event?.post(tap: .cghidEventTap)
        }
    }
}
