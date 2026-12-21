import SwiftUI
import YMCore

struct RecentRow: View {
    let call: CallEntry
    private var model: MacModel { .shared }

    var body: some View {
        HStack(spacing: 8) {
            Avatar(contact: model.contact(for: call.num), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name(for: call.num)).foregroundStyle(call.isMissed ? .red : .primary).lineLimit(1)
                Label(kind, systemImage: call.isOutgoing ? "phone.arrow.up.right" : "phone.arrow.down.left").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            ShortDate(milliseconds: call.date).font(.caption).foregroundStyle(.secondary)
            Button { model.dial(call.num, sub: call.sub) } label: {
                Image(systemName: "phone.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(width: 30, height: 30).background(.quaternary, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain).help("تماس").accessibilityLabel("تماس")
        }
        .padding(.vertical, 3)
    }

    private var kind: String { call.isMissed ? String(localized: "بی‌پاسخ") : call.isOutgoing ? String(localized: "خروجی") : String(localized: "ورودی") }
}

/// The right-hand panel of a recent call: the contact's card, or a card with just the number when it is not a contact.
struct CallDetail: View {
    let call: CallEntry
    private var model: MacModel { .shared }

    var body: some View {
        ContactView(contact: model.contact(for: call.num) ?? Contact(id: -call.id, name: MacModel.display(call.num), phones: [Phone(n: call.num)]))
    }
}

/// The keypad in a small popover, like the dialer of macOS Phone. A carrier (USSD) code swaps it for the carrier's answers.
struct DialView: View {
    @State private var number = ""
    @State private var sub: Int?
    @Environment(\.dismiss) private var dismiss
    private var model: MacModel { .shared }

    var body: some View {
        Group {
            if model.ussdLines.isEmpty { dialer } else { UssdView() }
        }
        .padding(16).frame(width: 260)
    }

    private var dialer: some View {
        VStack(spacing: 12) {
            TextField("شماره", text: $number).textFieldStyle(.plain).font(.title)
                .multilineTextAlignment(.center).onSubmit(dial)
                .environment(\.layoutDirection, .leftToRight)
                .onChange(of: number) { _, typed in number = MacModel.dialable(typed) }
            if canSave { saveButton }
            Keypad(press: type)
            SimPicker(sub: $sub)
            HStack(spacing: 14) {
                Color.clear.frame(width: 56, height: 56)
                Button(action: dial) {
                    Image(systemName: "phone.fill").font(.system(size: 22))
                        .frame(width: 56, height: 56).liquidGlass(Circle())
                }.buttonStyle(.plain).disabled(number.isEmpty)
                eraseButton
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    /// Erases the last digit; held down it keeps erasing.
    private var eraseButton: some View {
        Button(action: erase) {
            Image(systemName: "delete.left").font(.system(size: 20)).foregroundStyle(.secondary)
                .frame(width: 56, height: 56).contentShape(Rectangle())
        }
        .buttonStyle(.plain).buttonRepeatBehavior(.enabled)
        .help("پاک کردن").accessibilityLabel("پاک کردن")
        .opacity(number.isEmpty ? 0 : 1).disabled(number.isEmpty)
    }

    private func dial() { if !number.isEmpty { model.dial(number, sub: sub) } }

    /// The field's editor while it has the caret, so the keypad types and erases where the caret is.
    private var editor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    private func type(_ key: String) {
        if let editor { editor.insertText(key, replacementRange: editor.selectedRange()) } else { number += key }
    }

    private func erase() {
        if let editor { editor.deleteBackward(nil) } else { number = String(number.dropLast()) }
    }

    private var canSave: Bool { number.count >= 3 && !UssdCode.isValid(number) && model.contact(for: number) == nil }

    private var saveButton: some View {
        Button("افزودن به مخاطبین…", systemImage: "person.badge.plus") {
            let typed = number
            dismiss()
            model.savingNumber = typed
        }
        .buttonStyle(.link)
    }
}

/// The conversation with the carrier after a USSD code: its answers, and a reply while its menu is open.
private struct UssdView: View {
    @State private var reply = ""
    @FocusState private var replying: Bool
    private var model: MacModel { .shared }

    var body: some View {
        VStack(spacing: 12) {
            ForEach(model.ussdLines) { line in
                Text(verbatim: line.text).font(.system(size: 13, weight: line.fromMe ? .semibold : .regular))
                    .foregroundStyle(line.failed ? .red : line.fromMe ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: line.fromMe ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .environment(\.layoutDirection, Self.isPersian(line.text) ? .rightToLeft : .leftToRight)
            }
            if model.ussdPending {
                ProgressView().controlSize(.small)
                Text("در انتظار جواب اپراتور…").font(.caption).foregroundStyle(.secondary)
            }
            if model.ussdSessionOpen, !model.ussdPending {
                HStack {
                    TextField("پاسخ", text: $reply).textFieldStyle(.roundedBorder).focused($replying).onSubmit(sendReply)
                        .onAppear { replying = true }
                        .onChange(of: reply) { _, typed in reply = MacModel.dialable(typed) }
                    Button("ارسال", action: sendReply).disabled(reply.isEmpty)
                }
            }
            Button("بستن") { model.closeUssd() }
        }
    }

    private static func isPersian(_ text: String) -> Bool { text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } }
    private func sendReply() { model.replyUssd(reply); reply = "" }
}

/// Contact card like macOS Phone: the photo as a blurred poster, glass action buttons, glass cards.
struct ContactView: View {
    let contact: Contact
    private var photo: NSImage? { contact.photo.flatMap { Data(base64Encoded: $0) }.flatMap(NSImage.init(data:)) }
    private var lastCall: CallEntry? {
        let keys = Set(contact.phones.map { PhoneNumber.matchKey($0.n) })
        return MacModel.shared.data.recents.first { keys.contains(PhoneNumber.matchKey($0.num)) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                hero
                if let call = lastCall { historyCard(call) }
                ForEach(contact.phones, id: \.n) { phone in
                    infoCard(label: phone.label ?? String(localized: String.LocalizationValue(phone.type)), value: MacModel.display(phone.n), icon: "phone.fill") { MacModel.shared.dial(phone.n) }
                }
                ForEach(contact.emails, id: \.self) { mail in
                    infoCard(label: String(localized: "ایمیل"), value: mail, icon: "envelope.fill") { openMail(mail) }
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 24)
        }
        .background { poster }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(12)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var poster: some View {
        if let photo {
            ZStack(alignment: .top) {
                Image(nsImage: photo).resizable().scaledToFill().blur(radius: 40).overlay(.black.opacity(0.35))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).clipped()
        } else {
            LinearGradient(colors: [Color(red: 0.36, green: 0.30, blue: 0.62), Color(red: 0.12, green: 0.12, blue: 0.28)], startPoint: .top, endPoint: .bottom)
        }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            Group {
                if let photo {
                    Image(nsImage: photo).resizable().scaledToFill().frame(width: 170, height: 170).clipShape(Circle())
                        .padding(6).liquidGlass(Circle(), interactive: false)
                } else {
                    Group {
                        if initials.isEmpty { Image(systemName: "person.fill").font(.system(size: 70)) }
                    else { Text(initials).font(.system(size: 64, weight: .medium, design: .rounded)) }
                }
                    .foregroundStyle(.white).frame(width: 170, height: 170).liquidGlass(Circle(), interactive: false)
                }
            }
            .padding(.top, 50)
            Spacer(minLength: 0)
            Text(contact.name).font(.system(size: 26, weight: .semibold)).foregroundStyle(.white).shadow(radius: 6)
            if let number, MacModel.shared.contact(for: number) == nil, MacModel.canCall(number) {
                Button("افزودن به مخاطبین…", systemImage: "person.badge.plus") { MacModel.shared.savingNumber = number }
                    .buttonStyle(.link)
            }
            HStack(spacing: 14) {
                action("message.fill", "پیام", enabled: number != nil) { number.map(MacModel.shared.write(to:)) }
                action("phone.fill", "تماس", enabled: number != nil) { if let number { MacModel.shared.dial(number) } }
                action("video.fill", "ویدیو", enabled: false) {}
                action("envelope.fill", "ایمیل", enabled: !contact.emails.isEmpty) { if let m = contact.emails.first { openMail(m) } }
            }
        }
        .frame(height: 420, alignment: .bottom)
    }

    private var number: String? { contact.phones.first?.n }
    private var initials: String { String(contact.name.split(separator: " ").prefix(2).compactMap(\.first).filter(\.isLetter)) }

    private func action(_ icon: String, _ label: LocalizedStringKey, enabled: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(.white)
                .frame(width: 46, height: 46).liquidGlass(Circle())
        }
        .buttonStyle(.plain).help(label).disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }

    private func historyCard(_ call: CallEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("تاریخچهٔ تماس").font(.system(size: 14, weight: .semibold))
            Divider()
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.kind(call.type)).font(.system(size: 13, weight: .medium))
                    Text("\(call.dur) ثانیه").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Date(timeIntervalSince1970: Double(call.date) / 1000).formatted(date: .numeric, time: .shortened))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: false)
    }

    private func infoCard(label: String, value: String, icon: String, run: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
                Text(verbatim: value).font(.system(size: 15)).textSelection(.enabled)
            }
            Spacer()
            Button(action: run) { Image(systemName: icon).font(.system(size: 12)).frame(width: 30, height: 30).liquidGlass(Circle()) }
                .buttonStyle(.plain)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: false)
    }

    private func openMail(_ mail: String) { if let url = URL(string: "mailto:\(mail)") { NSWorkspace.shared.open(url) } }

    private static func kind(_ type: Int) -> String {
        switch type { case 1: String(localized: "تماس ورودی"); case 2: String(localized: "تماس خروجی"); case 3: String(localized: "بی‌پاسخ"); default: String(localized: "تماس") }
    }
}

/// Starred contacts from the phone, then the ones starred only on this Mac.
enum MacFavourites {
    private static let key = "localFavourites"

    static var local: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func list(_ contacts: [Contact]) -> [Contact] {
        let mine = Set(local)
        return contacts.filter(\.starred) + contacts.filter { !$0.starred && mine.contains(matchKey($0)) }
    }

    static func contains(_ contact: Contact) -> Bool { contact.starred || local.contains(matchKey(contact)) }

    /// Adds or removes a contact on this Mac's own list (the phone's stars go through `MacModel.setFavourite`).
    static func set(_ contact: Contact, _ on: Bool) {
        let id = matchKey(contact)
        let all = local.filter { $0 != id } + (on ? [id] : [])
        UserDefaults.standard.set(all, forKey: key)
    }

    private static func matchKey(_ contact: Contact) -> String { PhoneNumber.matchKey(contact.phones.first?.n ?? "\(contact.id)") }
}

/// Phone-style cards at the top of Calls.
struct FavouriteCards: View {
    let contacts: [Contact]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 10) {
            ForEach(contacts) { contact in
                Button { if let n = contact.phones.first?.n { MacModel.shared.dial(n) } } label: {
                    VStack(spacing: 4) {
                        Avatar(contact: contact, size: 52).textBubble(MacModel.shared.bubble(for: contact))
                        Text(contact.name).font(.caption).lineLimit(1)
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .ownMenu { ContactMenu(contact: contact) }
            }
        }
        .padding(.vertical, 6)
    }
}

/// Messages-style pinned circles at the top of the conversation list.
struct FavouriteCircles: View {
    let contacts: [Contact]
    @Bindable private var model = MacModel.shared

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 12) {
            ForEach(contacts) { contact in
                Button { open(contact) } label: {
                    VStack(spacing: 4) {
                        Avatar(contact: contact, size: 62).textBubble(model.bubble(for: contact))
                        Text(contact.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .ownMenu { ContactMenu(contact: contact) }
            }
        }
        .padding(.vertical, 6)
    }

    private func open(_ contact: Contact) {
        let keys = Set(contact.phones.map { PhoneNumber.matchKey($0.n) })
        model.openThread = model.conversations.first { keys.contains(PhoneNumber.matchKey($0.address)) }?.id
    }
}

extension View {
    /// The start of a text that just arrived, over the top of a favourite's picture, as Messages does on its pins.
    func textBubble(_ text: String?) -> some View {
        overlay(alignment: .top) {
            if let text {
                Text(text).font(.system(size: 10)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.blue, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .frame(width: 88)
                    .offset(y: -6)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: text)
    }
}
