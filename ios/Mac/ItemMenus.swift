import AppKit
import SwiftUI
import YMCore

/// What a menu asks before doing: these cannot be taken back, or stop someone from reaching the user.
enum MenuConfirmation: Equatable {
    case deleteConversation(Int64), deleteMessage(Int64), block([String])

    @MainActor var title: String {
        switch self {
        case .deleteConversation: String(localized: "این گفت‌وگو پاک شود؟")
        case .deleteMessage: String(localized: "این پیام پاک شود؟")
        case .block(let numbers): String(localized: "\(MacModel.shared.name(for: numbers.first ?? "")) مسدود شود؟")
        }
    }
    var detail: LocalizedStringKey {
        switch self {
        case .deleteConversation, .deleteMessage: "از گوشی و بقیهٔ دستگاه‌ها هم پاک می‌شود."
        case .block: "تماس و پیام‌هایش دیگر به شما نمی‌رسد."
        }
    }
    var action: LocalizedStringKey {
        switch self {
        case .deleteConversation: "حذف گفت‌وگو"
        case .deleteMessage: "حذف پیام"
        case .block: "مسدود کردن"
        }
    }

    @MainActor func perform() {
        switch self {
        case .deleteConversation(let thread): MacModel.shared.deleteConversation(thread)
        case .deleteMessage(let id): MacModel.shared.deleteMessage(id)
        case .block(let numbers): MacModel.shared.setBlocked(numbers, true)
        }
    }
}

/// Where a menu takes the main window. Each has its own id, so asking for the same place twice still goes there.
struct Destination: Equatable {
    enum Place: Equatable { case conversation, compose(String), contact(Contact.ID) }
    let id = UUID()
    let place: Place
}

struct ConversationMenu: View {
    let conversation: Conversation
    private var model: MacModel { .shared }

    var body: some View {
        let isPinned = model.isPinned(conversation.id)
        let hidesAlerts = model.hidesAlerts(conversation.id)
        if MacModel.canCall(conversation.address) {
            CallItem(numbers: [conversation.address])
            Divider()
        }
        Button(isPinned ? "برداشتن پین" : "پین کردن", systemImage: isPinned ? "pin.slash" : "pin") { model.setPinned(conversation.id, !isPinned) }
        PersonItem(number: conversation.address)
        if conversation.unread > 0 {
            Button("خوانده شد", systemImage: "message.badge") { model.markRead(thread: conversation.id) }
        }
        Button(hidesAlerts ? "نمایش هشدارها" : "پنهان کردن هشدارها", systemImage: hidesAlerts ? "bell" : "bell.slash") { model.setHidesAlerts(conversation.id, !hidesAlerts) }
        CopyNumberItem(numbers: [conversation.address])
        Divider()
        BlockItem(numbers: [conversation.address])
        Button("حذف گفت‌وگو", systemImage: "trash", role: .destructive) { model.confirming = .deleteConversation(conversation.id) }
    }
}

struct RecentMenu: View {
    let call: CallEntry

    var body: some View {
        if MacModel.canCall(call.num) {
            CallItem(numbers: [call.num])
            MessageItem(numbers: [call.num])
            Divider()
            PersonItem(number: call.num)
            CopyNumberItem(numbers: [call.num])
            Divider()
            BlockItem(numbers: [call.num])
        }
        Button("حذف از تماس‌های اخیر", systemImage: "trash", role: .destructive) { MacModel.shared.deleteRecent(call.id) }
    }
}

/// A contact's menu: in Contacts, and on a favourite.
struct ContactMenu: View {
    let contact: Contact

    var body: some View {
        let numbers = contact.phones.map(\.n)
        CallItem(numbers: numbers)
        MessageItem(numbers: numbers)
        if let mail = contact.emails.first, let url = URL(string: "mailto:\(mail)") {
            Button("ایمیل", systemImage: "envelope") { NSWorkspace.shared.open(url) }
        }
        Divider()
        FavouriteItem(contact: contact)
        ShowContactItem(contact: contact)
        CopyNumberItem(numbers: numbers)
        Divider()
        BlockItem(numbers: numbers)
    }
}

struct MessageMenu: View {
    let message: Sms
    private var model: MacModel { .shared }

    var body: some View {
        Button("کپی پیام", systemImage: "doc.on.doc") { NSPasteboard.general.copy(MessageText.plain(message.body)) }
        if let code = OTPExtractor.extract(message.body) {
            Button("کپی کد \(code)", systemImage: "number") { NSPasteboard.general.copy(code) }
        }
        if message.box == SmsBox.failed { Button("ارسال دوباره", systemImage: "arrow.clockwise") { model.retry(message) } }
        Divider()
        Button("حذف پیام", systemImage: "trash", role: .destructive) { model.confirming = .deleteMessage(message.id) }
    }
}

// MARK: Items the menus share

/// One button for one number, a submenu of numbers for several.
private struct NumberItem: View {
    let title: LocalizedStringKey
    let icon: String
    let numbers: [String]
    let action: (String) -> Void

    var body: some View {
        if numbers.count > 1 {
            Menu(title, systemImage: icon) { ForEach(numbers, id: \.self) { number in Button(MacModel.display(number)) { action(number) } } }
        } else if let number = numbers.first {
            Button(title, systemImage: icon) { action(number) }
        }
    }
}

private struct CallItem: View {
    let numbers: [String]
    var body: some View { NumberItem(title: "تماس", icon: "phone", numbers: numbers.filter(MacModel.canCall)) { MacModel.shared.dial($0) } }
}

private struct MessageItem: View {
    let numbers: [String]
    var body: some View { NumberItem(title: "پیام", icon: "message", numbers: numbers) { MacModel.shared.write(to: $0) } }
}

private struct CopyNumberItem: View {
    let numbers: [String]
    var body: some View { NumberItem(title: "کپی شماره", icon: "doc.on.doc", numbers: numbers) { NSPasteboard.general.copy($0) } }
}

private struct FavouriteItem: View {
    let contact: Contact

    var body: some View {
        let isFavourite = MacFavourites.contains(contact)
        Button(isFavourite ? "حذف از فیوریت‌ها" : "افزودن به فیوریت‌ها", systemImage: isFavourite ? "star.slash" : "star") {
            MacModel.shared.setFavourite(contact, !isFavourite)
        }
    }
}

private struct ShowContactItem: View {
    let contact: Contact
    var body: some View {
        Button("نمایش مخاطب", systemImage: "person.crop.circle") { MacModel.shared.destination = Destination(place: .contact(contact.id)) }
    }
}

/// Favourite and card for a saved number; saving it for an unknown one.
struct PersonItem: View {
    let number: String
    private var model: MacModel { .shared }

    var body: some View {
        if let contact = model.contact(for: number) {
            FavouriteItem(contact: contact)
            ShowContactItem(contact: contact)
        } else if MacModel.canCall(number) {
            Button("افزودن به مخاطبین…", systemImage: "person.badge.plus") { model.savingNumber = number }
        }
    }
}

private struct BlockItem: View {
    let numbers: [String]
    private var model: MacModel { .shared }

    var body: some View {
        if !numbers.isEmpty {
            if numbers.allSatisfy(model.isBlocked) {
                Button("رفع مسدودی", systemImage: "hand.raised.slash") { model.setBlocked(numbers, false) }
            } else {
                Button("مسدود کردن", systemImage: "hand.raised", role: .destructive) { model.confirming = .block(numbers) }
            }
        }
    }
}

extension NSPasteboard {
    func copy(_ text: String) { clearContents(); setString(text, forType: .string) }
}

// MARK: A menu of one item inside a List row

extension View {
    /// This view's own right-click menu. SwiftUI gives a `contextMenu` inside a List row to the whole row, so it
    /// outlined every favourite and always acted on the first one; over selectable text it never shows.
    func ownMenu(@ViewBuilder _ menu: @escaping () -> some View) -> some View {
        overlay { MenuArea(makeMenu: { NSHostingMenu(rootView: menu()) }) }
    }
}

private struct MenuArea: NSViewRepresentable {
    let makeMenu: () -> NSMenu

    func makeNSView(context: Context) -> MenuView { MenuView(makeMenu: makeMenu) }
    func updateNSView(_ view: MenuView, context: Context) { view.makeMenu = makeMenu }

    final class MenuView: NSView {
        var makeMenu: () -> NSMenu

        init(makeMenu: @escaping () -> NSMenu) { self.makeMenu = makeMenu; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used from a nib") }

        /// Takes only the clicks that open a menu; every other click reaches what is below.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, Self.opensMenu(event) else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) { NSMenu.popUpContextMenu(makeMenu(), with: event, for: self) }
        override func mouseDown(with event: NSEvent) { NSMenu.popUpContextMenu(makeMenu(), with: event, for: self) }

        private static func opensMenu(_ event: NSEvent) -> Bool {
            event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        }
    }
}
