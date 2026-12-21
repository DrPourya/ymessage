import Perception
import SwiftUI
import YMCore

struct RecentsView: View {
    @Environment(\.appModel) private var model
    @State private var missedOnly = false
    @State private var contact: Contact?
    @State private var blocking: String?
    @State private var clearing = false
    @State private var details: CallGroup?
    @State private var mode = Mode.browsing
    @State private var selected = Set<Int64>()
    @State private var addingFavourite = false
    @State private var addingNumber: String?

    /// Phone's Edit menu leads to two modes: the favourites' minus badges, or ticking calls to delete.
    private enum Mode { case browsing, favourites, selecting }

    private func message(_ num: String) {
        Router.shared.tab = .messages
        if let t = model.thread(for: num) { Router.shared.openThread = t } else { Router.shared.compose(to: num) }
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        NavigationStack {
            List(selection: mode == .selecting ? $selected : .constant([])) {
                if !missedOnly && !model.favourites.isEmpty {
                    FavouriteCards(contacts: model.favourites, editing: mode == .favourites) { contact = $0 }
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 12, trailing: 0))
                        .listRowSeparator(.hidden)
                }
                if !missedOnly && !entries.isEmpty {
                    Text("Recents").font(.title.bold()).padding(.top, 6)
                        .listRowSeparator(.hidden).accessibilityAddTraits(.isHeader)
                }
                let groups = CallGroup.grouped(entries)
                ForEach(groups) { group in
                let e = group.latest
                let ids = group.calls.map(\.id)
                RecentRow(group: group, call: { model.callBack(e) }, showDetails: { details = group })
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    // Like Phone: a swipe deletes the entry at once (from the Android phone and every device).
                    Button(role: .destructive) { model.deleteRecents(ids) } label: { Label("Delete", systemImage: "trash") }
                    Button { message(e.num) } label: { Label("Message", systemImage: "message") }.tint(.blue)
                }
                .contextMenu {
                    Button { model.callBack(e) } label: { Label("Call", systemImage: "phone") }
                    Button { message(e.num) } label: { Label("Message", systemImage: "message") }
                    Button { UIPasteboard.general.string = e.num } label: { Label("Copy", systemImage: "doc.on.doc") }
                    FavouriteMenuButton(number: e.num)
                    if model.canAddContact(e.num) {
                        Button { addingNumber = e.num } label: { Label("Add to Contacts", systemImage: "person.badge.plus") }
                    }
                    if model.isBlocked(e.num) {
                        Button { model.setBlocked(e.num, false) } label: { Label("Unblock this Caller", systemImage: "hand.raised.slash") }
                    } else {
                        Button(role: .destructive) { blocking = e.num } label: { Label("Block this Caller", systemImage: "hand.raised") }
                    }
                    Button(role: .destructive) { model.deleteRecents(ids) } label: { Label("Delete from Recents", systemImage: "trash") }
                }
                }
            }
            .listStyle(.plain)
            .environment(\.editMode, .constant(mode == .selecting ? .active : .inactive))
            .animation(.default, value: mode)
            .accessibilityIdentifier("recents.list")
            .scrollDismissesKeyboard(.immediately)
            .refreshable { model.requestSync() }
            .onAppear {
                model.markRecentsSeen()
                let args = ProcessInfo.processInfo.arguments   // -YMDemoRecentDetail <n>: the nth line's page (screenshots)
                if let i = args.firstIndex(of: "-YMDemoRecentDetail"), i + 1 < args.count, let n = Int(args[i + 1]) {
                    details = CallGroup.grouped(entries).dropFirst(n).first
                }
            }
            // Seen only while the user can see it: a call missed in the background keeps its badge.
            .onChangeCompat(of: model.data.recents.first?.id) { _ in if Router.shared.tab == .recents && model.appActive { model.markRecentsSeen() } }
            .onChangeCompat(of: model.appActive) { on in if on && Router.shared.tab == .recents { model.markRecentsSeen() } }
            .overlay {
                if model.data.recents.isEmpty { EmptyStateView("No recent calls", systemImage: "clock") }
            }
            .navigationTitle(missedOnly ? LocalizedStringKey("Missed") : LocalizedStringKey("Calls"))
            .navigationBarTitleDisplayMode(.inline)
            // Pushed as Phone does, with the back button: a favourite's page, and a Recents line's.
            .navigationDestination(isPresented: Binding(get: { contact != nil }, set: { if !$0 { contact = nil } })) {
                if let contact { ContactDetailView(contact: contact) }
            }
            .navigationDestination(isPresented: Binding(get: { details != nil }, set: { if !$0 { details = nil } })) {
                if let group = details {
                    let num = group.latest.num
                    ContactDetailView(contact: model.contact(for: num) ?? .unsaved(num), calls: group.calls)
                }
            }
            .addContactSheet($addingNumber)
            .sheet(isPresented: $addingFavourite) {
                AddFavouriteView().environment(\.appModel, AppModel.shared)
            }
            .confirmationDialog(blocking.map { model.displayName($0) } ?? "",
                                isPresented: Binding(get: { blocking != nil }, set: { if !$0 { blocking = nil } }), titleVisibility: .visible) {
                if let n = blocking { Button("Block Contact", role: .destructive) { model.setBlocked(n, true) } }
            } message: {
                Text("You will not receive phone calls or messages from people on the block list.")
            }
            .confirmationDialog("Clear All Recents", isPresented: $clearing, titleVisibility: .hidden) {
                Button("Clear All Recents", role: .destructive) { model.clearRecents() }
            } message: {
                Text("The call history will be deleted from your Android phone and all your devices.")
            }
            .toolbar { toolbar }
        }
    }

    /// As Phone's. Browsing: the Edit menu (which also leads to the other sections), and the filter menu.
    /// Favourites: the check that ends editing, + for a new favourite. Selecting: Clear or Delete, and the check.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        switch mode {
        case .browsing:
            ToolbarItem(placement: .navigationBarLeading) {
                Menu {
                    Button { mode = .favourites } label: { Label("Edit Favorites", systemImage: "star") }
                        .accessibilityIdentifier("recents.editFavourites")
                    Button { mode = .selecting } label: { Label("Select", systemImage: "checkmark.circle") }
                        .disabled(model.data.recents.isEmpty)
                        .accessibilityIdentifier("recents.select")
                    Divider()
                    SectionMenuItems(current: .recents)
                } label: { Text("Edit") }
                .tint(.primary)
                .accessibilityIdentifier("recents.edit")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Picker("Filter", selection: $missedOnly) {
                        Label("Calls", systemImage: "phone").tag(false)
                        Label("Missed", systemImage: "phone.arrow.down.left").tag(true)
                    }
                } label: { FilterIcon(on: missedOnly) }
                .tint(.primary)
                .accessibilityIdentifier("recents.filter")
            }
        case .favourites:
            ToolbarItem(placement: .navigationBarLeading) { doneButton }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { addingFavourite = true } label: { Image(systemName: "plus") }
                    .tint(.primary)
                    .accessibilityLabel(Text("Add Favorite"))
                    .accessibilityIdentifier("favourites.add")
            }
        case .selecting:
            ToolbarItem(placement: .navigationBarLeading) {
                Group {
                    if selected.isEmpty {
                        Button("Clear") { clearing = true }
                    } else {
                        Button("Delete", role: .destructive) { deleteSelected() }
                    }
                }
                .tint(.primary)
                .disabled(!model.linkState.isConnected)
                .accessibilityIdentifier("recents.clear")
            }
            ToolbarItem(placement: .navigationBarTrailing) { doneButton }
        }
    }

    private var doneButton: some View {
        Button { mode = .browsing; selected = [] } label: { Image(systemName: "checkmark") }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(Text("Done"))
            .accessibilityIdentifier("recents.done")
    }

    /// Each ticked row stands for its whole group of calls.
    private func deleteSelected() {
        let ids = CallGroup.grouped(entries).filter { selected.contains($0.id) }.flatMap { $0.calls.map(\.id) }
        model.deleteRecents(ids)
        selected = []
        mode = .browsing
    }

    private var entries: [CallEntry] {
        Array((missedOnly ? model.data.recents.filter(\.isMissed) : model.data.recents).prefix(500))
    }
}

/// The round filter button of Phone and Messages.
struct FilterIcon: View {
    let on: Bool
    var body: some View {
        Image(systemName: on ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
            .accessibilityLabel(Text("Filter"))
    }
}

struct KeypadView: View {
    @Environment(\.appModel) private var model
    @Environment(\.router) private var router
    @State private var entry = DialEntry()
    @State private var longPressedZero = false
    @State private var adding = false
    @State private var sub: Int?

    private let keys: [[(String, String)]] = [
        [("1", ""), ("2", "ABC"), ("3", "DEF")],
        [("4", "GHI"), ("5", "JKL"), ("6", "MNO")],
        [("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ")],
        [("*", ""), ("0", "+"), ("#", "")],
    ]

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let number = entry.text
        VStack(spacing: 18) {
            Spacer()
            DialField(entry: $entry, format: model.formatted)
                .frame(height: 50)
                .padding(.horizontal, 24)
            if number.isEmpty || UssdCode.isValid(number) || model.name(for: number) != nil {
                Text(number.isEmpty ? " " : model.name(for: number) ?? " ").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Button("Add to Contacts") { adding = true }.font(.subheadline).accessibilityIdentifier("keypad.addContact")
            }
            SimPicker(sub: $sub)
            VStack(spacing: 14) {
                ForEach(keys.indices, id: \.self) { r in
                    HStack(spacing: 24) {
                        ForEach(keys[r], id: \.0) { k in
                            Button { if k.0 == "0" && longPressedZero { longPressedZero = false } else { longPressedZero = false; entry.insert(k.0) } } label: {
                                VStack(spacing: 0) {
                                    Text(k.0).font(.system(size: 40, weight: .regular))
                                    Text(k.1).font(.system(size: 10, weight: .bold)).kerning(2)
                                }
                                .frame(width: 86, height: 86)
                                .keyGlass()
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("key.\(k.0)")
                            // Hold 0 for "+" (the tap that ends the hold must not add a 0 as well).
                            .simultaneousGesture(LongPressGesture().onEnded { _ in if k.0 == "0" { entry.insert("+"); longPressedZero = true } })
                        }
                    }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: 24) {
                Color.clear.frame(width: 86, height: 86)
                // A carrier code (*100#, *140*1#…) is a USSD request, answered in the USSD sheet, not a call: dialed as a
                // call it ran on the Android phone's own screen and nothing came back here (owner, 2026-12-01).
                Button { if UssdCode.isValid(number) { model.startUssd(number, sub: sub) } else { model.dial(number, sub: sub) } } label: {
                    Image(systemName: "phone.fill").font(.system(size: 30)).foregroundStyle(.white).accessibilityLabel(Text("Call"))
                        .frame(width: 86, height: 86).background(Color(red: 0.4, green: 0.8, blue: 0.42), in: Circle())
                }
                .disabled(number.isEmpty || !model.linkState.isConnected)
                .accessibilityIdentifier("keypad.call")
                KeypadDeleteKey(entry: $entry)
                .accessibilityIdentifier("keypad.delete")
                .opacity(number.isEmpty ? 0 : 1)
            }
            .environment(\.layoutDirection, .leftToRight)
            Spacer()
        }
        .sheet(isPresented: $adding) {
            AddContactView(phone: entry.text).environment(\.appModel, AppModel.shared).environment(\.router, Router.shared)
        }
        .onAppear {
            if sub == nil { sub = model.keypadSim }
            #if DEBUG
            // -YMDemoKeypad <digits>: a typed number, to check the as-you-type grouping.
            let args = ProcessInfo.processInfo.arguments
            if entry.text.isEmpty, let i = args.firstIndex(of: "-YMDemoKeypad"), i + 1 < args.count { entry.replace(with: args[i + 1]) }
            #endif
            takeRouted()
        }
        .onChangeCompat(of: router.keypadNumber) { _ in takeRouted() }
    }

    /// A number from a link the owner did not call yet (cancelled, or the Android phone was not connected).
    private func takeRouted() {
        guard let n = router.keypadNumber else { return }
        entry.replace(with: n)
        router.keypadNumber = nil
    }
}

private extension View {
    /// Phone's keypad keys: a white glass disc on iOS 26 and later, the old grey disc before.
    @ViewBuilder func keyGlass() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(Color(.systemGray5), in: Circle())
        }
    }
}

/// Delete key: a tap removes one digit; held, it keeps removing them, and after a few seconds clears the whole number.
private struct KeypadDeleteKey: View {
    @Binding var entry: DialEntry
    @State private var hold: Task<Void, Never>?

    var body: some View {
        Image(systemName: "delete.left").font(.system(size: 24)).frame(width: 86, height: 86)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: .infinity, pressing: { down in down ? start() : stop() }, perform: {})
            .accessibilityElement().accessibilityLabel(Text("Delete")).accessibilityAddTraits(.isButton)
            .accessibilityAction { eraseOne() }
    }

    private func start() {
        eraseOne()
        hold = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            let began = Date()
            while !Task.isCancelled, entry.cursor > 0 {
                if Date().timeIntervalSince(began) > 2 { entry.replace(with: ""); break }
                eraseOne()
                try? await Task.sleep(for: .milliseconds(90))
            }
        }
    }

    private func stop() { hold?.cancel(); hold = nil }

    private func eraseOne() { entry.deleteBackward() }
}
