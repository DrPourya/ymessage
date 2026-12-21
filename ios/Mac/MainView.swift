import SwiftUI
import YMCore

struct MainView: View {
    enum Tab: String, CaseIterable { case messages = "پیام‌ها", calls = "تماس‌ها", contacts = "مخاطبین" }

    @Environment(\.openWindow) private var openWindow
    @State private var tab = Self.initialTab
    @State private var search = ""
    @State private var contact: Contact.ID?
    @State private var recent: CallEntry.ID?
    @State private var recipient = ""
    @State private var newName = ""
    @State private var composing = false
    @State private var showDialer = false
    @Bindable private var model = MacModel.shared

    private static var initialTab: Tab { ProcessInfo.processInfo.arguments.contains("-DemoCalls") ? .calls : .messages }

    @AppStorage(ChatBackground.key) private var background = ChatBackground.none
    var body: some View {
        Group { if model.paired { split } else { PairingView().environment(\.layoutDirection, .leftToRight) } }
            .frame(minWidth: 720, minHeight: 460)
            .onAppear { AppDelegate.openMainWindow = { openWindow(id: AppDelegate.mainWindow) } }
            .alert(model.lastError ?? "", isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) { Button("باشه") {} }
    }

    /// The columns follow the Mac's own direction, as its title bar does; what is inside them is right to left.
    private var split: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                list.scrollContentBackground(background == .none ? .automatic : .hidden)
                if !model.linkState.isConnected { Text(model.linkState.title).font(.caption).foregroundStyle(.secondary).padding(8) }
            }
            .background { background.sidebarTint.ignoresSafeArea() }
            .safeAreaInset(edge: .bottom, spacing: 0) { GlassTabs(tab: $tab).padding(.bottom, 12) }
            .environment(\.layoutDirection, .leftToRight)
            .searchable(text: $search, placement: .sidebar, prompt: "جست‌وجو")
            .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 380)
        } detail: {
            detail.safeAreaInset(edge: .top, spacing: 0) { ElsewhereBanner() }.environment(\.layoutDirection, .leftToRight)
        }
        .toolbarBackground(background == .none ? .automatic : .hidden, for: .windowToolbar)
        .toolbar {
            Button("پیام تازه", systemImage: "square.and.pencil") { compose(to: "") }
            Button("شماره‌گیر", systemImage: "circle.grid.3x3.fill") { showDialer.toggle() }
                .help("شماره‌گیر").popover(isPresented: $showDialer, arrowEdge: .bottom) { DialView() }
            SettingsLink { Label("گوشی و تنظیمات", systemImage: "iphone.gen3") }.help("گوشی و تنظیمات")
        }
        .confirmationDialog(model.confirming?.title ?? "", isPresented: Binding(get: { model.confirming != nil }, set: { if !$0 { model.confirming = nil } }), presenting: model.confirming) { asked in
            Button(asked.action, role: .destructive) { asked.perform() }
        } message: { Text($0.detail) }
        .alert("افزودن به مخاطبین", isPresented: Binding(get: { model.savingNumber != nil }, set: { if !$0 { model.savingNumber = nil } }), presenting: model.savingNumber) { number in
            TextField("نام", text: $newName)
            Button("ذخیره") { model.addContact(name: newName, number: number); newName = "" }
            Button("انصراف", role: .cancel) { newName = "" }
        } message: { Text(MacModel.display($0)) }
        .onChange(of: model.destination) { _, destination in if let destination { go(to: destination.place) } }
        .onChange(of: model.openThread) { _, thread in if thread != nil { tab = .messages; composing = false } }
    }

    @ViewBuilder private var list: some View {
        switch tab {
        case .messages:
            List(selection: $model.openThread) {
                if search.isEmpty, !favourites.isEmpty { FavouriteCircles(contacts: favourites).selectionDisabled() }
                ForEach(conversations) { conversation in
                    ConversationRow(conversation: conversation).tag(conversation.id)
                        .contextMenu { ConversationMenu(conversation: conversation) }
                }
            }
        case .calls:
            List(selection: $recent) {
                if search.isEmpty, !favourites.isEmpty { Section("فیوریت‌ها") { FavouriteCards(contacts: favourites).selectionDisabled() } }
                Section("اخیر") { ForEach(recents) { call in RecentRow(call: call).tag(call.id).contextMenu { RecentMenu(call: call) } } }
            }
        case .contacts:
            List(contacts, selection: $contact) { contact in
                HStack { Avatar(contact: contact, size: 28); Text(contact.name); Spacer(); if MacFavourites.contains(contact) { Image(systemName: "star.fill").foregroundStyle(.yellow) } }
                    .contextMenu { ContactMenu(contact: contact) }
            }
        }
    }

    private func compose(to number: String) {
        tab = .messages
        recipient = number
        composing = true
    }

    private func go(to place: Destination.Place) {
        switch place {
        case .conversation: tab = .messages; composing = false
        case .compose(let number): compose(to: number)
        case .contact(let id): search = ""; tab = .contacts; contact = id
        }
    }

    @ViewBuilder private var detail: some View {
        switch tab {
        case .messages:
            if composing { ComposeView(recipient: recipient).id(recipient) }
            else if let thread = model.openThread, let conversation = model.conversations.first(where: { $0.id == thread }) {
                ThreadView(conversation: conversation).id(thread)
            } else { ContentUnavailableView("گفت‌وگویی انتخاب نشده", systemImage: "message") }
        case .calls:
            if let call = recents.first(where: { $0.id == recent }) { CallDetail(call: call).id(call.id) }
            else { ContentUnavailableView("تماسی انتخاب نشده", systemImage: "phone") }
        case .contacts:
            if let person = model.contacts.first(where: { $0.id == contact }) { ContactView(contact: person) }
            else { ContentUnavailableView("مخاطبی انتخاب نشده", systemImage: "person.crop.circle") }
        }
    }

    private func matches(_ number: String) -> Bool { search.isEmpty || SearchText.matches(search, names: [model.name(for: number)], numbers: [number]) }
    private var conversations: [Conversation] {
        model.conversations.filter { matches($0.address) || $0.last.body.localizedCaseInsensitiveContains(search) }
    }
    private var favourites: [Contact] { MacFavourites.list(model.contacts) }
    private var recents: [CallEntry] { model.data.recents.filter { matches($0.num) } }
    private var contacts: [Contact] {
        model.contacts.filter { search.isEmpty || SearchText.matches(search, names: [$0.name], numbers: $0.phones.map(\.n)) }
    }
}

private struct ElsewhereBanner: View {
    private var model: MacModel { .shared }

    var body: some View {
        if let call = model.callElsewhere {
            HStack {
                Label("تماس با \(model.name(for: call.num)) روی \(call.at ?? String(localized: "دستگاه دیگر"))", systemImage: "phone.fill")
                Spacer()
                Button("انتقال به این مک") { model.take(call) }
            }
            .padding(10)
            .background(.green.opacity(0.18))
        }
    }
}

struct Avatar: View {
    let contact: Contact?
    let size: CGFloat
    private static let gradient = LinearGradient(colors: [Color(red: 0.64, green: 0.74, blue: 0.87), Color(red: 0.45, green: 0.47, blue: 0.71)], startPoint: .top, endPoint: .bottom)

    var body: some View {
        ZStack {
            Circle().fill(Self.gradient)
            if let photo = contact?.photo.flatMap({ Data(base64Encoded: $0) }).flatMap(NSImage.init(data:)) {
                Image(nsImage: photo).resizable().scaledToFill()
            } else if let initial = contact?.name.first, initial.isLetter {
                Text(String(initial)).font(.system(size: size * 0.45, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill").font(.system(size: size * 0.5)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// Today: the time; earlier: the day.
struct ShortDate: View {
    let milliseconds: Int64

    var body: some View {
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        if Calendar.current.isDateInToday(date) { Text(date, format: .dateTime.hour().minute()) }
        else { Text(date, format: .dateTime.day().month()) }
    }
}

/// iOS 26's floating tab bar: one Liquid Glass capsule, the chosen tab in a lighter pill that slides between them.
private struct GlassTabs: View {
    @Binding var tab: MainView.Tab
    @Namespace private var pill

    var body: some View {
        bar.padding(4).liquidGlass(Capsule())
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(MainView.Tab.allCases, id: \.self) { item in
                Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tab = item } } label: {
                    VStack(spacing: 2) {
                        Image(systemName: Self.icon(item)).font(.system(size: 17, weight: .medium))
                        Text(LocalizedStringKey(item.rawValue)).font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(tab == item ? Color(red: 0.39, green: 0.74, blue: 1) : .primary)
                    .frame(width: 74, height: 46)
                    .background {
                        if tab == item { Color.clear.liquidGlass(Capsule(), interactive: false).matchedGeometryEffect(id: "pill", in: pill) }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private static func icon(_ tab: MainView.Tab) -> String {
        switch tab {
        case .messages: "message.fill"
        case .calls: "phone.fill"
        case .contacts: "person.crop.circle.fill"
        }
    }
}

extension View {
    /// Liquid Glass on macOS 26 and later; the closest material before it.
    @ViewBuilder func liquidGlass<S: Shape>(_ shape: S, interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(macOS 26, *) {
            glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background(tint ?? .clear, in: shape).background(.regularMaterial, in: shape)
        }
    }
}
