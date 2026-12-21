import Perception
import SwiftUI
import YMCore

struct ContactsView: View {
    @Environment(\.appModel) private var model
    @State private var search = ""
    @State private var adding = false

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        NavigationStack {
            List {
                ForEach(ContactBook.sections(filtered)) { section in
                    Section(section.id) {
                        ForEach(section.contacts) { c in
                            NavigationLink { ContactDetailView(contact: c) } label: { ContactRow(contact: c) }
                                .withoutChevron()
                                .accessibilityIdentifier("contact.\(c.id)")
                                .contextMenu {
                                    if let p = c.phones.first {
                                        Button { model.call(p.n, rememberedFor: p.n) } label: { Label("Call", systemImage: "phone") }
                                    }
                                    FavouriteMenuButton(contact: c)
                                }
                        }
                    }
                    .letterIndex(section.id)
                }
            }
            .listStyle(.plain)
            .compactSections()
            .accessibilityIdentifier("contacts.list")
            .overlay {
                if model.contactBook.isEmpty { EmptyStateView("No contacts", systemImage: "person.crop.circle") }
            }
            .searchable(text: $search, prompt: Text("Search contacts"))
            .scrollDismissesKeyboard(.immediately)
            .refreshable { model.requestSync() }
            .onAppear { model.loadIPhoneContacts() }
            .navigationTitle("Contacts")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { hideKeyboard(); adding = true } label: { Label("New contact", systemImage: "person.badge.plus") }
                    } label: { Image(systemName: "plus").accessibilityLabel(Text("Add")) }
                    .tint(.primary)
                    .accessibilityIdentifier("contacts.add")
                }
            }
            .sheet(isPresented: $adding) { AddContactView().environment(\.appModel, AppModel.shared).environment(\.router, Router.shared) }
        }
    }

    private var filtered: [Contact] {
        guard !search.isEmpty else { return model.contactBook }
        return model.contactBook.filter { c in
            SearchText.matches(search, names: [c.name] + c.emails, numbers: c.phones.map(\.n))
        }
    }
}

/// Picture and name, the last name in bold as Contacts writes it.
/// "Add to Favorites" in a long-press menu, as Phone and Contacts offer it. Given a number, its contact is looked up
/// only when the menu is built; an unknown number shows nothing.
struct FavouriteMenuButton: View {
    @Environment(\.appModel) private var model
    var contact: Contact?
    var number: String?

    var body: some View {
        WithPerceptionTracking {
            if let c = contact ?? number.flatMap(model.contact(for:)) {
                let on = model.isFavourite(c)
                Button { model.setFavourite(c, !on) } label: {
                    Label(on ? "Remove from Favorites" : "Add to Favorites", systemImage: on ? "star.slash" : "star")
                }
                .disabled(!c.isOnThisPhone && !model.linkState.isConnected)
            }
        }
    }
}

struct ContactRow: View {
    let contact: Contact

    private var name: Text {
        guard let space = contact.name.lastIndex(of: " ") else { return Text(contact.name).fontWeight(.semibold) }
        let last = contact.name.index(after: space)
        return Text(contact.name[..<last]) + Text(contact.name[last...]).fontWeight(.semibold)
    }

    var body: some View {
        HStack(spacing: 12) {
            Avatar(name: contact.name, photo: contact.photo, size: 40)
            name.lineLimit(1)
        }
    }
}

private extension View {
    /// The A–Z strip at the edge of the list (iOS 26 and later).
    @ViewBuilder func letterIndex(_ letter: String) -> some View {
        if #available(iOS 26, *) { sectionIndexLabel(Text(letter)) } else { self }
    }
}

/// A number's label as the Android phone keeps it: its own text, else its type ("Mobile", "Work").
struct PhoneLabel: View {
    let phone: Phone

    var body: some View { Text(verbatim: Self.text(phone)) }

    /// The contact's own label, else the number's localized type ("mobile", "home"…).
    static func text(_ phone: Phone) -> String {
        if let label = phone.label, !label.trimmingCharacters(in: .whitespaces).isEmpty { return label }
        return NSLocalizedString(phone.type.capitalized, comment: "")
    }
}

extension Contact {
    /// A number with no saved contact, opened from Recents: Phone shows the same page with the number as its name.
    static func unsaved(_ number: String) -> Contact { Contact(id: .min, name: number, phones: [Phone(n: number)]) }
    var isSaved: Bool { id != .min }
}

/// A contact's page as Phone shows it on iOS 26: the poster (photo, or a glass circle on a plain gradient), the
/// name, four round actions, the call history, the numbers and e-mails in one card, then favourite and block.
/// `calls`: the Recents line that was tapped, shown as the history; nil shows the last call with this contact.
struct ContactDetailView: View {
    @Environment(\.appModel) private var model
    /// The contact as it was when the row was tapped; the live copy follows edits and re-syncs.
    let original: Contact
    let calls: [CallEntry]?
    @State private var editing = false
    @State private var confirmBlock = false
    @State private var confirmDelete = false
    @State private var addingNumber: String?
    @State private var deleteFailure: String?
    @Environment(\.dismiss) private var dismiss

    init(contact: Contact, calls: [CallEntry]? = nil) { original = contact; self.calls = calls }
    private var contact: Contact {
        guard original.isSaved else { return original.phones.first.flatMap { model.contact(for: $0.n) } ?? original }
        return model.contactBook.first { $0.id == original.id && $0.name == original.name } ?? model.data.contacts.first { $0.id == original.id } ?? original
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    private var number: String? { contact.phones.first?.n }
    private var poster: CallPoster? { CallPoster(photo: contact.isSaved ? contact.photo : number.flatMap { model.photo(for: $0) }) }
    private var name: String { contact.isSaved ? contact.name : model.displayName(number ?? "") }
    private var allCalls: [CallEntry] {
        let keys = Set(contact.phones.map { PhoneNumber.matchKey($0.n) })
        return model.data.recents.filter { keys.contains(PhoneNumber.matchKey($0.num)) }
    }
    private var shownCalls: [CallEntry] { calls ?? Array(allCalls.prefix(1)) }
    private var blocked: Bool { contact.phones.contains { model.isBlocked($0.n) } }

    @ViewBuilder private var bodyContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                actions
                if !shownCalls.isEmpty { historyCard }
                if !contact.phones.isEmpty || !contact.emails.isEmpty { detailsCard }
                if contact.isSaved || !contact.phones.isEmpty { moreCard }
                if contact.isSaved { deleteCard }
            }
            .padding(.horizontal, 20).padding(.bottom, 40)
        }
        .background { ContactPosterBackground(poster: poster).ignoresSafeArea() }
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("contact.detail")
        .addContactSheet($addingNumber)
        .confirmationDialog(name, isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block Contact", role: .destructive) { for p in contact.phones { model.setBlocked(p.n, true) } }
        } message: {
            Text("You will not receive phone calls or messages from people on the block list.")
        }
        .confirmationDialog(name, isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Contact", role: .destructive) {
                Task {
                    deleteFailure = await model.deleteContact(contact)
                    if deleteFailure == nil { dismiss() }
                }
            }
        } message: {
            Text("This contact will be deleted from this iPhone and the Android phone.")
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if contact.isSaved && !contact.isOnThisPhone {
                    Button("Edit") { editing = true }.tint(.white).disabled(!model.linkState.isConnected)
                        .accessibilityIdentifier("contact.edit")
                }
            }
        }
        .sheet(isPresented: $editing) {
            EditContactView(contact: contact).environment(\.appModel, AppModel.shared).environment(\.router, Router.shared)
        }
    }

    // MARK: Poster

    private var header: some View {
        VStack(spacing: 18) {
            if poster == nil {
                monogram.frame(width: 240, height: 240).clipShape(Circle()).posterGlass(Circle())
            } else {
                Color.clear.frame(height: 330)
            }
            Text(name).font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                .multilineTextAlignment(.center).lineLimit(2)
                .shadow(color: .black.opacity(poster == nil ? 0 : 0.35), radius: 8)
        }
        .padding(.top, poster == nil ? 24 : 0)
    }

    /// Latin initials as Contacts draws them; any other script (and an unsaved number) gets the person glyph.
    @ViewBuilder private var monogram: some View {
        let letters = contact.isSaved ? contact.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() : ""
        if !letters.isEmpty, letters.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.letters.contains($0) }) {
            Text(letters).font(.system(size: 100, weight: .semibold)).foregroundStyle(.white)
        } else {
            Image(systemName: "person.fill").font(.system(size: 150)).foregroundStyle(.white).offset(y: 18)
        }
    }

    private var actions: some View {
        let mail = contact.emails.first
        return HStack(spacing: 12) {
            roundAction("message.fill", "Message", enabled: number != nil) { if let number { openThread(number) } }
            roundAction("phone.fill", "Call", enabled: number != nil) { if let number { model.call(number, rememberedFor: number) } }
            roundAction("video.fill", "Video", enabled: false) {}
            roundAction("envelope.fill", "Mail", enabled: mail != nil) { if let mail { openMail(mail) } }
        }
        .padding(.vertical, 8)
    }

    private func roundAction(_ icon: String, _ label: LocalizedStringKey, enabled: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: icon).font(.system(size: 24)).foregroundStyle(.white.opacity(enabled ? 1 : 0.4))
                .frame(width: 64, height: 64)
                .posterGlass(Circle(), interactive: true)
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(Text(label))
    }

    // MARK: Cards

    private var deleteCard: some View {
        PosterCard {
            Button(role: .destructive) { confirmDelete = true } label: {
                Text("Delete Contact").foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("contact.delete")
            if let deleteFailure { Text(deleteFailure).font(.footnote).foregroundStyle(.red).padding(.bottom, 10) }
        }
    }

    private var historyCard: some View {
        PosterCard {
            NavigationLink {
                CallHistoryPage(poster: poster, calls: allCalls)
            } label: {
                HStack {
                    Text("Call History")
                    Spacer()
                    Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                }
                .padding(.vertical, 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ForEach(shownCalls) { call in
                PosterDivider()
                CallHistoryRow(call: call)
            }
        }
    }

    private var detailsCard: some View {
        PosterCard {
            ForEach(Array(contact.phones.enumerated()), id: \.offset) { i, p in
                if i > 0 { PosterDivider() }
                phoneRow(p)
            }
            ForEach(Array(contact.emails.enumerated()), id: \.offset) { i, e in
                if i > 0 || !contact.phones.isEmpty { PosterDivider() }
                emailRow(e)
            }
        }
    }

    private func phoneRow(_ p: Phone) -> some View {
        let recent = shownCalls.first.map { PhoneNumber.matchKey($0.num) == PhoneNumber.matchKey(p.n) } ?? false
        return Button { model.call(p.n, rememberedFor: p.n) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        PhoneLabel(phone: p).foregroundStyle(.white.opacity(0.85))
                        if recent {
                            Text("RECENT").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.white.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    Text(model.formatted(p.n)).font(.title3).foregroundStyle(.white)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Spacer()
                Image(systemName: "phone.fill").foregroundStyle(.white)
            }
            .padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button { UIPasteboard.general.string = p.n } label: { Label("Copy", systemImage: "doc.on.doc") } }
    }

    private func emailRow(_ e: String) -> some View {
        Button { openMail(e) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("email").foregroundStyle(.white.opacity(0.85))
                Text(e).font(.title3).foregroundStyle(.white).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button { UIPasteboard.general.string = e } label: { Label("Copy", systemImage: "doc.on.doc") } }
    }

    private var moreCard: some View {
        PosterCard {
            if contact.isSaved {
                let on = model.isFavourite(contact)
                cardButton(on ? "Remove from Favourites" : "Add to Favourites", color: .white) { model.setFavourite(contact, !on) }
                    .disabled(!contact.isOnThisPhone && !model.linkState.isConnected)
                    .accessibilityIdentifier("contact.star")
                if !contact.phones.isEmpty { PosterDivider() }
            } else if let number, model.canAddContact(number) {
                cardButton("Add to Contacts", color: .white) { addingNumber = number }
                    .accessibilityIdentifier("contact.add")
                PosterDivider()
            }
            if !contact.phones.isEmpty {
                cardButton(blocked ? "Unblock this Caller" : "Block this Caller", color: blocked ? .white : .red) {
                    if blocked { for p in contact.phones where model.isBlocked(p.n) { model.setBlocked(p.n, false) } }
                    else { confirmBlock = true }
                }
                .disabled(!model.linkState.isConnected)
                .accessibilityIdentifier("contact.block")
            }
        }
    }

    private func cardButton(_ title: LocalizedStringKey, color: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title).foregroundStyle(color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }

    private func openMail(_ address: String) {
        if let url = URL(string: "mailto:\(address)") { UIApplication.shared.open(url) }
    }

    private func openThread(_ number: String) {
        if let t = model.thread(for: number) {
            Router.shared.open(thread: t)
        } else {
            Router.shared.compose(to: number)   // no conversation yet: a new message to this number
        }
    }
}

/// Every call with a contact, on the contact's poster, as Phone's "Call History" page.
struct CallHistoryPage: View {
    let poster: CallPoster?
    let calls: [CallEntry]

    var body: some View {
        ScrollView {
            PosterCard {
                ForEach(Array(calls.enumerated()), id: \.element.id) { i, call in
                    if i > 0 { PosterDivider() }
                    CallHistoryRow(call: call)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .background { ContactPosterBackground(poster: poster).ignoresSafeArea() }
        .environment(\.colorScheme, .dark)
        .navigationTitle("Call History")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "Incoming Call / 28 seconds" on the left, "Yesterday · 7:23 PM" on the right.
struct CallHistoryRow: View {
    let call: CallEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind).foregroundStyle(call.isMissed ? .red : .white)
                if let detail { Text(detail).foregroundStyle(.white.opacity(0.55)) }
            }
            Spacer()
            Text(when).foregroundStyle(.white)
        }
        .padding(.vertical, 12)
    }

    private var kind: LocalizedStringKey {
        if call.isMissed { return "Missed Call" }
        return call.isOutgoing ? "Outgoing Call" : "Incoming Call"
    }

    private var detail: String? {
        if call.dur > 0 { return Duration.seconds(call.dur).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2)) }
        return call.isOutgoing ? String(localized: "Canceled") : nil
    }

    private var when: String {
        let date = Date(millis: call.date)
        return "\(Self.day.string(from: date)) · \(date.formatted(date: .omitted, time: .shortened))"
    }

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        f.doesRelativeDateFormatting = true
        return f
    }()
}

/// A rounded glass card of rows on the contact poster, as Phone groups a contact's details.
private struct PosterCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 20).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .posterGlass(RoundedRectangle(cornerRadius: 26))
    }
}

private struct PosterDivider: View {
    var body: some View { Rectangle().fill(.white.opacity(0.18)).frame(height: 0.5) }
}

struct AddContactView: View {
    @Environment(\.appModel) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var phone: String
    @State private var type = "mobile"
    @State private var email = ""
    @State private var saving = false
    @State private var failure: String?

    init(phone: String = "") { _phone = State(initialValue: phone) }

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        NavigationStack {
            Form {
                Section { TextField("Name", text: $name) }
                Section {
                    TextField("Phone", text: $phone).keyboardType(.phonePad)
                    Picker("Type", selection: $type) {
                        Text("Mobile").tag("mobile"); Text("Home").tag("home"); Text("Work").tag("work"); Text("Other").tag("other")
                    }
                    TextField("Email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                }
                Section { Text("The contact is saved on this iPhone and the Android phone.").font(.footnote).foregroundStyle(.secondary) }
                if let failure { Section { Text(failure).font(.footnote).foregroundStyle(.red) } }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .navigationTitle("New contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || name.isEmpty || (phone.isEmpty && email.isEmpty))
                }
            }
        }
    }

    private func save() {
        saving = true; failure = nil
        Task {
            failure = await model.saveToIPhone(name: name.trimmingCharacters(in: .whitespaces),
                                               phones: phone.isEmpty ? [] : [Phone(n: phone, type: type)],
                                               emails: email.isEmpty ? [] : [email.trimmingCharacters(in: .whitespaces)])
            saving = false
            if failure == nil { dismiss() }
        }
    }
}

extension AppModel {
    /// A phone number (not a sender name such as a bank's) that no contact holds yet.
    func canAddContact(_ number: String) -> Bool {
        !number.contains(where: \.isLetter) && PhoneNumber.matchKey(number).count >= 3 && contact(for: number) == nil
    }
}

extension View {
    /// The "New contact" sheet, open while `number` holds one.
    func addContactSheet(_ number: Binding<String?>) -> some View {
        sheet(isPresented: Binding(get: { number.wrappedValue != nil }, set: { if !$0 { number.wrappedValue = nil } })) {
            AddContactView(phone: number.wrappedValue ?? "")
                .environment(\.appModel, AppModel.shared).environment(\.router, Router.shared)
        }
    }
}

/// Edit an existing contact, laid out like the iOS Contacts editor: name, then phone and e-mail rows that
/// can be added, retyped and removed. Saving rewrites the contact on the Android phone.
struct EditContactView: View {
    @Environment(\.appModel) private var model
    @Environment(\.dismiss) private var dismiss
    let contact: Contact

    /// `label`: the number's custom kind from the Android phone ("Satellite"); kept unless another kind is picked.
    struct PhoneRow: Identifiable { let id = UUID(); var number: String; var type: String; var label: String? = nil }
    private struct EmailRow: Identifiable { let id = UUID(); var address: String }
    @State private var name = ""
    @State private var phones: [PhoneRow] = []
    @State private var emails: [EmailRow] = []
    private let types = ["mobile", "home", "work", "main", "other"]

    /// Picker tag for "keep the custom kind" (never sent: it goes out as type "other" with the label).
    static let custom = "custom"

    /// What the Android phone stores: a kept custom kind is sent with its label; picking a standard kind for a
    /// custom one sends an empty label (clears it); otherwise no label (protocol §5 contact.update).
    static func phone(from row: PhoneRow) -> Phone {
        let n = row.number.trimmingCharacters(in: .whitespaces)
        if row.type == custom, let label = row.label { return Phone(n: n, type: "other", label: label) }
        return Phone(n: n, type: row.type, label: row.label != nil ? "" : nil)
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); Avatar(name: name.isEmpty ? contact.name : name, photo: contact.photo, size: 80); Spacer() }
                        .listRowBackground(Color.clear)
                    TextField("Name", text: $name)
                }
                Section {
                    ForEach($phones) { $p in
                        HStack {
                            Picker("", selection: $p.type) {
                                if let label = p.label { Text(verbatim: label).tag(Self.custom) }
                                ForEach(types, id: \.self) { Text(LocalizedStringKey($0.capitalized)).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                            TextField("Phone", text: $p.number).keyboardType(.phonePad)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    .onDelete { phones.remove(atOffsets: $0) }
                    Button { phones.append(PhoneRow(number: "", type: "mobile")) } label: {
                        Label("Add phone", systemImage: "plus.circle.fill")
                    }
                }
                Section {
                    ForEach($emails) { $e in
                        TextField("Email", text: $e.address).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    }
                    .onDelete { emails.remove(atOffsets: $0) }
                    Button { emails.append(EmailRow(address: "")) } label: {
                        Label("Add email", systemImage: "plus.circle.fill")
                    }
                }
                Section { Text("Changes are saved on your Android phone.").font(.footnote).foregroundStyle(.secondary) }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .navigationTitle("Edit contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        let ps = phones.map { Self.phone(from: $0) }.filter { !$0.n.isEmpty }
                        let es = emails.map { $0.address.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        model.updateContact(id: contact.id, name: name.trimmingCharacters(in: .whitespaces), phones: ps, emails: es)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !model.linkState.isConnected)
                }
            }
            .onAppear {
                name = contact.name
                phones = contact.phones.map { p in
                    let label = p.label.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
                    return PhoneRow(number: p.n, type: label != nil ? Self.custom : (types.contains(p.type) ? p.type : "other"), label: label)
                }
                emails = contact.emails.map { EmailRow(address: $0) }
            }
        }
    }
}

private extension View {
    /// Rows without the arrow, as in Contacts (iOS 17 and later).
    @ViewBuilder func withoutChevron() -> some View {
        if #available(iOS 17, *) { navigationLinkIndicatorVisibility(.hidden) } else { self }
    }

    @ViewBuilder func compactSections() -> some View {
        if #available(iOS 17, *) { listSectionSpacing(0) } else { self }
    }
}

/// The contact page backdrop, as Phone shows it: the photo on top over a blurred, darkened copy of itself,
/// or without a photo Phone's plain lavender-to-indigo gradient.
private struct ContactPosterBackground: View {
    let poster: CallPoster?

    var body: some View {
        if let poster {
            ZStack(alignment: .top) {
                Image(uiImage: poster.image).resizable().scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).blur(radius: 50).clipped()
                    .overlay(Color.black.opacity(0.45))
                Image(uiImage: poster.image).resizable().scaledToFill()
                    .frame(height: 640).frame(maxWidth: .infinity).clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7),
                                                 .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            }
            .background(Color.black)
        } else {
            LinearGradient(colors: [Color(red: 0.44, green: 0.46, blue: 0.57),   // theme: ok, Phone's default poster
                                    Color(red: 0.31, green: 0.25, blue: 0.47),   // theme: ok, Phone's default poster
                                    Color(red: 0.15, green: 0.12, blue: 0.26)],  // theme: ok, Phone's default poster
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

extension View {
    /// Liquid Glass on iOS 26, frosted material before it.
    @ViewBuilder func posterGlass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}
