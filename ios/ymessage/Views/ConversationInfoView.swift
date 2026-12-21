import SwiftUI
import Perception
import YMCore

/// What Messages opens from the picture and name over a conversation: the person, round actions, numbers and
/// the conversation's settings.
struct ConversationInfoView: View {
    @State private var addingNumber: String?
    @Environment(\.appModel) private var model
    @Environment(\.openURL) private var openURL
    let thread: Int64
    let address: String
    @State private var editing = false
    @State private var confirmBlock = false

    private var contact: Contact? { model.contact(for: address) }
    private var phones: [Phone] { contact?.phones ?? [Phone(n: address)] }
    private var email: String? { contact?.emails.first }
    private var canCall: Bool { model.linkState.isConnected && !address.isEmpty }

    var body: some View { WithPerceptionTracking { bodyContent } }

    private var bodyContent: some View {
        List {
            Section { header }.listRowBackground(Color.clear)
            Section { ForEach(phones, id: \.self) { phoneRow($0) } }
            if let contact { ForEach(contact.emails, id: \.self) { e in Section { emailRow(e) } } }
            Section {
                Toggle("Hide Alerts", isOn: Binding(get: { model.isMuted(thread) }, set: { model.setMuted(thread, $0) }))
            }
            if let contact {
                Section { NavigationLink("Show in Contacts") { ContactDetailView(contact: contact) }.foregroundStyle(Color.accentColor) }
            }
            Section {
                blockButton
            } footer: {
                Text("This conversation is not encrypted.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if let contact, !contact.isOnThisPhone {
                    Button("Edit") { editing = true }.disabled(!model.linkState.isConnected)
                }
            }
        }
        .sheet(isPresented: $editing) {
            if let contact {
                EditContactView(contact: contact).environment(\.appModel, AppModel.shared).environment(\.router, Router.shared)
            }
        }
        .confirmationDialog(model.displayName(address), isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block Contact", role: .destructive) { model.setBlocked(address, true) }
        } message: {
            Text("You will not receive phone calls or messages from people on the block list.")
        }
        .accessibilityIdentifier("thread.info")
        .addContactSheet($addingNumber)
    }

    private var header: some View {
        VStack(spacing: 12) {
            Avatar(name: model.displayName(address), photo: model.photo(for: address), size: 96)
            Text(model.displayName(address)).font(.title.weight(.bold)).lineLimit(2).multilineTextAlignment(.center)
            HStack(spacing: 20) {
                roundAction("phone.fill", label: "Call") { model.call(address, rememberedFor: address) }.disabled(!canCall)
                if let email { roundAction("envelope.fill", label: "Mail") { mail(email) } }
                if model.canAddContact(address) { roundAction("person.badge.plus", label: "Add to Contacts") { addingNumber = address } }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private func roundAction(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Color.primary)
                .frame(width: 50, height: 50)
                .background(Color(.tertiarySystemFill), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func phoneRow(_ p: Phone) -> some View {
        Button { model.call(p.n, rememberedFor: address) } label: {
            infoRow(label: { PhoneLabel(phone: p) }, value: model.formatted(p.n), symbol: "phone.fill")
                .environment(\.layoutDirection, .leftToRight)
        }
        .disabled(!model.linkState.isConnected)
    }

    private func emailRow(_ e: String) -> some View {
        Button { mail(e) } label: { infoRow(label: { Text("Email") }, value: e, symbol: "envelope.fill") }
    }

    private func infoRow<L: View>(@ViewBuilder label: () -> L, value: String, symbol: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                label().font(.footnote).foregroundStyle(.secondary).textCase(.lowercase)
                Text(verbatim: value).foregroundStyle(Color.primary)
            }
            Spacer()
            Image(systemName: symbol).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var blockButton: some View {
        if model.isBlocked(address) {
            Button("Unblock this Caller") { model.setBlocked(address, false) }
        } else {
            Button("Block Contact", role: .destructive) { confirmBlock = true }.foregroundStyle(.red)
        }
    }

    private func mail(_ address: String) {
        if let url = URL(string: "mailto:\(address)") { openURL(url) }
    }
}

extension View {
    /// The view a zoom transition grows from (iOS 18 and later; a plain push before).
    @ViewBuilder func zoomSource(_ id: String, in ns: Namespace.ID) -> some View {
        if #available(iOS 18, *) { matchedTransitionSource(id: id, in: ns) } else { self }
    }

    /// A pushed view that zooms out of [zoomSource] with the same id, as Messages opens a conversation's details.
    @ViewBuilder func zoomTransition(_ id: String, in ns: Namespace.ID) -> some View {
        if #available(iOS 18, *) { navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }
}
