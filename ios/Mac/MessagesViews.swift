import SwiftUI
import YMCore

/// Messages for Mac's sizes: 40pt photo, 13pt bold name, two grey lines, the date top right, separators under the text only.
struct ConversationRow: View {
    let conversation: Conversation
    private var model: MacModel { .shared }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(contact: model.contact(for: conversation.address), size: 40)
                .overlay(alignment: .leading) {
                    if conversation.unread > 0 { Circle().fill(Color.accentColor).frame(width: 9, height: 9).offset(x: -13) }
                }
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.name(for: conversation.address)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if model.hidesAlerts(conversation.id) { Image(systemName: "bell.slash.fill").font(.system(size: 10)).foregroundStyle(.secondary) }
                    Spacer(minLength: 6)
                    if model.isPinned(conversation.id) { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.secondary) }
                    Text(Self.date(conversation.last.date)).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Text(MessageText.plain(conversation.last.body)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 6)
    }

    /// Today the time, earlier the short date, as the Messages list shows them.
    static func date(_ milliseconds: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        if Calendar.current.isDateInToday(date) { return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: english)) }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: english))
    }

    static let english = Locale(identifier: "en_US")
}

struct ThreadView: View {
    let conversation: Conversation
    @State private var sub: Int?
    @AppStorage(ChatBackground.key) private var background = ChatBackground.none
    private var model: MacModel { .shared }

    var body: some View {
        let messages = model.messages(in: conversation.id)
        ScrollView {
            LazyVStack(spacing: 0) {
                Text("پیامک • SMS").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).onWallpaper(background != .none).padding(.top, 8)
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    let previous = index > 0 ? messages[index - 1] : nil
                    let next = index + 1 < messages.count ? messages[index + 1] : nil
                    if previous == nil || message.date - previous!.date > 3_600_000 { DateLine(milliseconds: message.date, onWallpaper: background != .none) }
                    Bubble(message: message, translucent: background != .none, tail: next.map { $0.incoming != message.incoming || $0.date - message.date > 60_000 } ?? true)
                        .padding(.top, previous?.incoming == message.incoming ? 2 : 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .defaultScrollAnchor(.bottom)
        .background { background.view.ignoresSafeArea() }
        .safeAreaInset(edge: .top, spacing: 0) { ThreadHeader(conversation: conversation, sub: sub) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MessageField(sub: $sub) { model.sendSms(to: conversation.address, body: $0, sub: sub) }
        }
        .modifier(DarkWallpaper(on: background.isDark))
        .navigationTitle("")
        .onAppear { sub = model.replySim(conversation.id) }
    }
}

/// The photo over a capsule with the name and a chevron, centred at the top as in Messages; the chevron holds the actions.
private struct ThreadHeader: View {
    let conversation: Conversation
    let sub: Int?
    private var model: MacModel { .shared }

    var body: some View {
        VStack(spacing: 2) {
            Avatar(contact: model.contact(for: conversation.address), size: 34)
            Menu {
                Button("تماس", systemImage: "phone") { model.dial(conversation.address, sub: sub) }
                PersonItem(number: conversation.address)
                ChatBackgroundMenu()
            } label: {
                HStack(spacing: 3) {
                    Text(model.name(for: conversation.address)).font(.system(size: 13, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .liquidGlass(Capsule())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4).padding(.bottom, 6)
        .background(.bar.opacity(0.0))
    }
}

/// "Thu, Nov 12 at 6:56 PM", small and grey, as Messages separates hours.
private struct DateLine: View {
    let milliseconds: Int64
    let onWallpaper: Bool
    var body: some View {
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        let english = ConversationRow.english
        Text("\(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(english))) at \(date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: english)))")
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).onWallpaper(onWallpaper).padding(.top, 14).padding(.bottom, 4)
    }
}

/// Sent texts sit on the right in every language, as in Messages; the text inside follows its own direction.
private struct Bubble: View {
    let message: Sms
    let translucent: Bool
    let tail: Bool

    var body: some View {
        let mine = !message.incoming
        VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
            Text(Self.linked(message.body))
                .font(.system(size: 14))
                .textSelection(.enabled)
                .multilineTextAlignment(MessageText.isRightToLeft(message.body) ? .trailing : .leading)
                .environment(\.layoutDirection, MessageText.isRightToLeft(message.body) ? .rightToLeft : .leftToRight)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(mine ? .white : Color.primary)
                .tint(mine ? .white : Color.accentColor)
                .background {
                    let fill = mine ? Self.sent : Self.received
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(fill)
                        if tail { BubbleTail().fill(fill).scaleEffect(x: mine ? 1 : -1) }
                    }
                    // Grouped, so the tail does not show through the bubble it overlaps.
                    .compositingGroup().opacity(translucent ? 0.84 : 1)
                }
                .ownMenu { MessageMenu(message: message) }
            if message.box == SmsBox.failed {
                Button("فرستاده نشد؛ ارسال دوباره") { MacModel.shared.retry(message) }.buttonStyle(.plain).font(.caption).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: Self.maxWidth, alignment: mine ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private static let maxWidth: CGFloat = 420

    /// Messages' own SMS colours: green sent, grey received (lighter grey in light mode).
    static let sent = Color(red: 0.204, green: 0.780, blue: 0.349)
    private static let received = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(red: 0.231, green: 0.231, blue: 0.239, alpha: 1) : NSColor(red: 0.914, green: 0.914, blue: 0.922, alpha: 1) })

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func linked(_ body: String) -> AttributedString {
        let text = NSMutableAttributedString(string: MessageText.plain(body))
        detector?.enumerateMatches(in: text.string, range: NSRange(location: 0, length: text.length)) { match, _, _ in
            if let match, let url = match.url { text.addAttribute(.link, value: url, range: match.range) }
        }
        return AttributedString(text)
    }
}

/// Messages' little tail at the bottom right corner; drawn on its own so it never cuts a hole in the bubble.
private struct BubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.maxX, y = rect.maxY
        var path = Path()
        path.move(to: CGPoint(x: x - 6, y: y - 16))
        path.addCurve(to: CGPoint(x: x + 5, y: y), control1: CGPoint(x: x - 5, y: y - 6), control2: CGPoint(x: x, y: y - 1))
        path.addCurve(to: CGPoint(x: x - 14, y: y - 4), control1: CGPoint(x: x - 3, y: y + 1), control2: CGPoint(x: x - 9, y: y - 1))
        path.closeSubpath()
        return path
    }
}

/// Messages' field: a round + (the SIM choice lives there), the capsule, and an emoji button.
/// Return starts a new line; ⌘Return or the green arrow sends.
private struct MessageField: View {
    @Binding var sub: Int?
    let send: (String) -> Void
    @State private var text = ""
    @State private var height = ComposerText.minHeight

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                SimPicker(sub: $sub).pickerStyle(.inline)
            } label: {
                Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).frame(width: 32, height: 32)
                    .liquidGlass(Circle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            ComposerText(text: $text, height: $height, send: submit)
                .frame(height: height)
                .background(alignment: .leading) {
                    if text.isEmpty { Text("پیامک • SMS").font(.system(size: 14)).foregroundStyle(.tertiary).padding(.leading, 13).allowsHitTesting(false) }
                }
                .liquidGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: false)
            if hasText {
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 30)).foregroundStyle(.white, Bubble.sent)
                }.buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command)
            } else {
                Button { NSApp.orderFrontCharacterPalette(nil) } label: {
                    Image(systemName: "face.smiling.inverse").font(.system(size: 17)).frame(width: 32, height: 32)
                        .liquidGlass(Circle())
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard hasText else { return }
        send(text)
        text = ""
    }
}

/// The text box itself: a real Mac text view, so Return starts a new line where the cursor is,
/// each line takes its own direction (Persian right to left), and ⌘Return sends.
private struct ComposerText: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let send: () -> Void

    static let font = NSFont.systemFont(ofSize: 14)
    private static let inset = NSSize(width: 8, height: 8)
    private static let maxLines: CGFloat = 8

    private static let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
    static let minHeight = ceil(lineHeight + inset.height * 2)

    /// Grows with the wrapped text up to eight lines, then scrolls.
    fileprivate static func fit(_ view: NSTextView) -> CGFloat {
        guard let layout = view.layoutManager, let container = view.textContainer else { return minHeight }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height
        return min(max(ceil(used + inset.height * 2), minHeight), ceil(lineHeight * maxLines + inset.height * 2))
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        let view = scroll.documentView as! NSTextView
        view.delegate = context.coordinator
        view.font = Self.font
        view.textColor = .labelColor
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = Self.inset
        view.baseWritingDirection = .natural
        view.alignment = .natural
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let view = scroll.documentView as! NSTextView
        if view.string != text { view.string = text; DispatchQueue.main.async { height = Self.fit(view) } }
        context.coordinator.parent = self
    }

    /// Each line right to left when it starts in Persian, left to right otherwise, as Messages does.
    fileprivate static func orient(_ view: NSTextView) {
        guard let storage = view.textStorage else { return }
        let whole = storage.string as NSString
        var start = 0
        while start <= whole.length {
            let range = whole.paragraphRange(for: NSRange(location: min(start, max(whole.length - 1, 0)), length: 0))
            let line = whole.substring(with: range)
            let style = NSMutableParagraphStyle()
            let rtl = MessageText.isRightToLeft(line)
            style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            style.alignment = rtl ? .right : .left
            if range.length > 0 { storage.addAttribute(.paragraphStyle, value: style, range: range) }
            if NSMaxRange(range) >= whole.length { view.typingAttributes[.paragraphStyle] = style; break }
            start = NSMaxRange(range)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerText
        init(_ parent: ComposerText) { self.parent = parent }

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? NSTextView else { return }
            ComposerText.orient(view)
            parent.text = view.string
            parent.height = ComposerText.fit(view)
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)),
                  NSApp.currentEvent?.modifierFlags.contains(.command) == true else { return false }
            parent.send()
            return true
        }
    }
}

struct SimPicker: View {
    @Binding var sub: Int?

    var body: some View {
        if MacModel.shared.sims.count > 1 {
            Picker("سیم‌کارت", selection: $sub) {
                Text("پیش‌فرض").tag(Int?.none)
                ForEach(MacModel.shared.sims) { Text($0.name).tag(Int?.some($0.sub)) }
            }.labelsHidden().fixedSize()
        }
    }
}

struct ComposeView: View {
    @State var recipient = ""
    @State private var sub: Int?
    private var model: MacModel { .shared }

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("به:").foregroundStyle(.secondary); TextField("نام یا شماره", text: $recipient).textFieldStyle(.plain) }.padding(12)
            Divider()
            List(suggestions, id: \.number) { item in
                Button { recipient = item.number } label: { HStack { Text(item.name); Spacer(); Text(MacModel.display(item.number)).foregroundStyle(.secondary) } }.buttonStyle(.plain)
            }
            MessageField(sub: $sub) { text in
                guard recipient.contains(where: \.isNumber) else { return model.lastError = String(localized: "اول گیرنده را انتخاب کنید.") }
                model.sendSms(to: recipient, body: text, sub: sub)
            }
        }
        .navigationTitle("پیام تازه")
    }

    private var suggestions: [(name: String, number: String)] {
        guard !recipient.isEmpty else { return [] }
        return model.contacts.filter { SearchText.matches(recipient, names: [$0.name], numbers: $0.phones.map(\.n)) }.prefix(20)
            .flatMap { contact in contact.phones.map { (contact.name, $0.n) } }
    }
}

private extension View {
    /// Small grey labels get a glass pill over a wallpaper, where they would otherwise be hard to read.
    @ViewBuilder func onWallpaper(_ on: Bool) -> some View {
        if on { padding(.horizontal, 10).padding(.vertical, 3).liquidGlass(Capsule(), interactive: false) } else { self }
    }
}

private struct DarkWallpaper: ViewModifier {
    let on: Bool
    @Environment(\.colorScheme) private var system
    func body(content: Content) -> some View { content.environment(\.colorScheme, on ? .dark : system) }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}

/// The chat wallpaper, as in Messages: a plain colour or a picture the user picks.
enum ChatBackground: String, CaseIterable {
    case none, violet, ocean, hazel, orange, royal, twilight, lagoon, frost, picture

    static let key = "chatBackground"
    private static var pictureURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ymessage/chat-background")
    }

    var title: String {
        switch self {
        case .none: String(localized: "بدون پس‌زمینه")
        case .violet: String(localized: "بنفش")
        case .ocean: String(localized: "اقیانوس")
        case .hazel: String(localized: "سپیده")
        case .orange: String(localized: "نارنجی")
        case .royal: String(localized: "سرمه‌ای")
        case .twilight: String(localized: "شامگاه")
        case .lagoon: String(localized: "ژرفا")
        case .frost: String(localized: "نیمه‌شب")
        case .picture: String(localized: "عکس…")
        }
    }

    /// Two or three stops, from the MIT-licensed uiGradients collection.
    private var gradient: [UInt32] {
        switch self {
        case .violet: [0x4776E6, 0x8E54E9]
        case .ocean: [0x2193B0, 0x6DD5ED]
        case .hazel: [0x77A1D3, 0x79CBCA, 0xE684AE]
        case .orange: [0xFF8008, 0xFFC837]
        case .royal: [0x141E30, 0x243B55]
        case .twilight: [0x0F0C29, 0x302B63, 0x24243E]
        case .lagoon: [0x0F2027, 0x203A43, 0x2C5364]
        case .frost: [0x000428, 0x004E92]
        case .none, .picture: []
        }
    }

    /// Dark wallpapers need light text and bubbles on top, whatever the system appearance.
    var isDark: Bool { [.royal, .twilight, .lagoon, .frost].contains(self) }

    @ViewBuilder var view: some View {
        switch self {
        case .none: Color.clear
        case .violet, .ocean, .hazel, .orange, .royal, .twilight, .lagoon, .frost:
            LinearGradient(colors: gradient.map(Color.init(rgb:)), startPoint: .topLeading, endPoint: .bottomTrailing)
        case .picture:
            if let image = NSImage(contentsOf: Self.pictureURL) { Image(nsImage: image).resizable().scaledToFill() } else { Color.clear }
        }
    }

    /// The wallpaper washed out, behind the sidebar, as Messages tints it.
    @ViewBuilder var sidebarTint: some View {
        if self != .none { view.blur(radius: 60).opacity(0.35).clipped() }
    }

    /// Copies the chosen picture next to the app's data so it stays after the original moves.
    static func pickPicture() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        try? FileManager.default.createDirectory(at: pictureURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: pictureURL)
        return (try? FileManager.default.copyItem(at: url, to: pictureURL)) != nil
    }
}

struct ChatBackgroundMenu: View {
    @AppStorage(ChatBackground.key) private var background = ChatBackground.none

    var body: some View {
        Menu("پس‌زمینه", systemImage: "photo") {
            ForEach(ChatBackground.allCases, id: \.self) { choice in
                Button(choice.title) {
                    if choice != .picture || ChatBackground.pickPicture() { background = choice }
                }
            }
        }
    }
}
