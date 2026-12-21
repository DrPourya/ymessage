import Perception
import SwiftUI
import YMCore

struct RootView: View {
    @Environment(\.appModel) private var model
    @Environment(\.router) private var router

    private enum PendingAlert: Identifiable {
        case dial(Router.DialRequest)
        case pair(Router.PairRequest)
        var id: UUID {
            switch self {
            case .dial(let r): r.id
            case .pair(let r): r.id
            }
        }
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        @Perception.Bindable var router = router
        @Perception.Bindable var model = model
        let hasCall = model.callScreen != nil
        let showCall = model.showCallScreen && hasCall
        let showUssd = model.showUssd   // read here, like showCall: the sheet follows it
        let pairReq = router.pairRequest
        let dialReq = router.dialRequest
        let pendingAlert: PendingAlert? = pairReq.map(PendingAlert.pair) ?? dialReq.map(PendingAlert.dial)
        VStack(spacing: 0) {
            ReturnToCallBanner()
            RemoteCallBanner()
            if !model.linkState.isConnected && !AppModel.demoMode && router.tab != .link {
                Button { router.tab = .link } label: { StatusStrip() }.buttonStyle(.plain)
            }
            section(router.tab, selection: $router.tab)
        }
        .overlay(alignment: .bottom) {
            if let err = model.lastError {
                Text(err)
                    .font(.footnote)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .capsuleGlass()
                    .padding(.bottom, 64)
                    .onTapGesture { model.lastError = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if let n = model.notice {
                Label(n, systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .capsuleGlass()
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .alert(item: Binding(
            get: { pendingAlert },
            set: { if $0 == nil { router.pairRequest = nil; router.dialRequest = nil } }
        )) { item in
            switch item {
            case .dial(let req):
                let linked = model.linkState.isConnected
                let who = model.name(for: req.number)
                return Alert(
                    title: Text("Call \(who ?? model.formatted(req.number))?"),
                    message: Text(linked
                        ? (who == nil ? "The call goes through your Android phone." : "\(model.formatted(req.number)) · through your Android phone.")
                        : "The Android phone is not connected. Keep it nearby and open Link settings, then call from the Keypad."),
                    primaryButton: .default(Text(linked ? "Call" : "Show in Keypad")) {
                        if linked { model.call(req.number) } else { router.keypadNumber = req.number }
                    },
                    secondaryButton: .cancel { router.keypadNumber = req.number })
            case .pair(let req):
                let name = req.code.deviceName.isEmpty ? String(localized: "the Android phone") : req.code.deviceName
                return Alert(
                    title: Text("Pair with \(name)?"),
                    message: Text(model.isPaired
                        ? "This replaces the current pairing and removes the synced data from this iPhone."
                        : "Calls, texts, contacts and call history of that phone will come to this iPhone over Bluetooth."),
                    primaryButton: .default(Text("Pair")) { model.pair(req.code) },
                    secondaryButton: .cancel())
            }
        }
        // First launch: nothing to show until paired, so start on Link with the setup steps.
        .onAppear {
            if !model.isPaired && router.pairRequest == nil && router.dialRequest == nil { router.tab = .link }
            #if DEBUG
            // -YMOpenURL <url>: open a link as if from outside (screenshots of the pairing question).
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-YMOpenURL"), i + 1 < args.count, let u = URL(string: args[i + 1]) { router.open(url: u) }
            #endif
        }
        .animation(.default, value: model.lastError)
        .animation(.default, value: model.notice)
        .fullScreenCover(isPresented: Binding(get: { showCall },
                                              set: { model.showCallScreen = $0 })) {
            // Presented content does not always inherit environment objects: pass them explicitly.
            InCallView().environment(\.appModel, AppModel.shared).environment(\.router, Router.shared)
        }
        .sheet(isPresented: Binding(get: { showUssd }, set: { if !$0 { model.closeUssd() } })) {
            UssdSheet().environment(\.appModel, AppModel.shared)
        }
        .modifier(CallSimQuestion())
        .tint(Color("AccentColor"))
        .task {
            if !model.isPaired { router.tab = .link }
        }
    }

    /// Messages and Phone each fill the screen, as the iPhone's two apps do; only Phone has a tab bar.
    @ViewBuilder private func section(_ tab: Router.Tab, selection: Binding<Router.Tab>) -> some View {
        switch tab {
        case .messages: MessagesView()
        case .link: LinkView()
        case .recents, .contacts, .keypad, .search: phoneTabs(selection)
        }
    }

    @ViewBuilder private func phoneTabs(_ selection: Binding<Router.Tab>) -> some View {
        if #available(iOS 26, *) {
            // The search tab stands apart at the end of the bar and turns into the search field, as in the Phone app.
            TabView(selection: selection) {
                Tab("Calls", systemImage: "clock.fill", value: Router.Tab.recents) { RecentsView() }
                    .badge(model.missedCount)
                Tab("Contacts", systemImage: "person.crop.circle.fill", value: Router.Tab.contacts) { ContactsView() }
                Tab("Keypad", systemImage: "circle.grid.3x3.fill", value: Router.Tab.keypad) { KeypadView() }
                Tab(value: Router.Tab.search, role: .search) { PhoneSearchView() }
            }
            .tabViewSearchActivation(.searchTabSelection)
        } else if #available(iOS 18, *) {
            TabView(selection: selection) {
                Tab("Calls", systemImage: "clock.fill", value: Router.Tab.recents) { RecentsView() }
                    .badge(model.missedCount)
                Tab("Contacts", systemImage: "person.crop.circle.fill", value: Router.Tab.contacts) { ContactsView() }
                Tab("Keypad", systemImage: "circle.grid.3x3.fill", value: Router.Tab.keypad) { KeypadView() }
                Tab(value: Router.Tab.search, role: .search) { PhoneSearchView() }
            }
        } else {
            TabView(selection: selection) {
                RecentsView()
                    .tabItem { Label("Calls", systemImage: "clock.fill") }
                    .badge(model.missedCount)
                    .tag(Router.Tab.recents)
                ContactsView()
                    .tabItem { Label("Contacts", systemImage: "person.crop.circle.fill") }
                    .tag(Router.Tab.contacts)
                KeypadView()
                    .tabItem { Label("Keypad", systemImage: "circle.grid.3x3.fill") }
                    .tag(Router.Tab.keypad)
                PhoneSearchView()
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                    .tag(Router.Tab.search)
            }
        }
    }
}

/// A call whose audio is on the other device (answered or dialed there): one tap moves it here.
struct RemoteCallBanner: View {
    @Environment(\.appModel) private var model

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        ForEach(model.remoteCalls, id: \.cid) { c in
            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right")
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.displayName(c.num)).font(.footnote.weight(.semibold)).lineLimit(1)
                    Text("On \(c.at ?? String(localized: "another device"))").font(.caption2).opacity(0.85)
                }
                Spacer()
                Button {
                    model.calls.take(c.cid)
                } label: {
                    Text("Move here").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(.white.opacity(0.22), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Color.indigo)
        }
    }
}

/// Thin strip at the top while the Android phone is not connected; a tap opens Link.
struct StatusStrip: View {
    @Environment(\.appModel) private var model

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        HStack(spacing: 10) {
            Circle().fill(dotColor).frame(width: 8, height: 8)
            Text(stateText).font(.caption.weight(.semibold))
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(stripBackground)
    }

    private var dotColor: Color {
        switch model.linkState {
        case .connected: .green
        case .connecting, .handshaking: .orange
        case .searching: model.isPaired ? .orange : .gray
        default: model.isPaired ? .red : .gray
        }
    }

    private var stripBackground: Color {
        if model.isPaired, !model.linkState.isConnected, model.linkState != .searching {
            return Color.red.opacity(0.12)
        }
        return Color(.secondarySystemBackground)
    }

    private var stateText: LocalizedStringKey {
        switch model.linkState {
        case .connected: "Connected"
        case .connecting, .handshaking: "Connecting…"
        case .poweredOff: "Bluetooth is off"
        case .unauthorized: "Bluetooth not allowed"
        case .unpaired: "Not paired"
        case .searching: model.isPaired ? "Searching…" : "Not paired"
        }
    }

}

/// One SIM in the status strip: bars, network type (5G / LTE+ / H+ …), roaming, or "No service".
struct SimStatus: View {
    let sim: SimInfo
    var showName = true

    var body: some View {
        HStack(spacing: 3) {
            if showName { Text(sim.name).font(.caption2).lineLimit(1) }
            if sim.hasService {
                SignalBars(level: sim.signal)
                if let n = sim.net { Text(n).font(.caption2.weight(.semibold)) }
                if sim.roaming == true { Text("R").font(.caption2.weight(.bold)).foregroundStyle(.orange) }
            } else {
                Text(sim.service == "emergency" ? "SOS" : String(localized: "No service")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct SignalBars: View {
    let level: Int
    var body: some View {
        HStack(alignment: .bottom, spacing: 1) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < level ? Color.primary : Color.secondary.opacity(0.3))
                    .frame(width: 3, height: CGFloat(4 + i * 2))
            }
        }
        .accessibilityLabel(Text("Signal \(level) of 4"))
    }
}

struct Avatar: View {
    let name: String
    var photo: String? = nil
    var size: CGFloat = 40

    /// Contacts' own blue-violet behind initials.
    static let gradient = LinearGradient(colors: [Color(red: 0.64, green: 0.74, blue: 0.87), Color(red: 0.45, green: 0.47, blue: 0.71)],   // theme: ok, Apple's contact-avatar colours
                                         startPoint: .top, endPoint: .bottom)

    /// Decoded pictures: decoding base64 on every redraw made scrolling past large pictures (pinned rows) stutter.
    private static let decoded = NSCache<NSString, UIImage>()

    static func image(_ photo: String?) -> UIImage? {
        guard let photo, !photo.isEmpty else { return nil }
        let key = photo as NSString
        if let hit = decoded.object(forKey: key) { return hit }
        guard let data = Data(base64Encoded: photo), let img = UIImage(data: data) else { return nil }
        decoded.setObject(img, forKey: key)
        return img
    }

    var body: some View {
        Group {
            if let img = Avatar.image(photo) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    Avatar.gradient
                    if let text = AvatarImage.initials(name) {
                        Text(text).font(.system(size: size * 0.4, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    } else {
                        Image(systemName: "person.fill").font(.system(size: size * 0.5)).foregroundStyle(.white)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// SIM choice for a call or a conversation.
struct SimPicker: View {
    @Environment(\.appModel) private var model
    @Binding var sub: Int?
    /// A round "+" instead of the SIM's name, as beside the text field in Messages.
    var compact = false

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        if model.sims.count > 1 {
            Menu {
                ForEach(model.sims) { sim in
                    Button {
                        sub = sim.sub
                    } label: {
                        Label("\(sim.name) · \(sim.carrier)", systemImage: sub == sim.sub ? "checkmark" : "simcard")
                    }
                }
                .onAppear { hideKeyboard() }   // the menu must not open under / over the keyboard
            } label: {
                if compact { plusLabel } else { nameLabel }
            }
            .accessibilityLabel(Text(label))
            .accessibilityIdentifier("sim.picker")
        }
    }

    /// As tall as a one-line text field (42pt), in glass like Messages' + on iOS 26.
    @ViewBuilder private var plusLabel: some View {
        let plus = Image(systemName: "plus").font(.system(size: 20, weight: .regular)).foregroundStyle(Color.primary)
            .frame(width: 42, height: 42)
        if #available(iOS 26, *) { plus.glassEffect(.regular.interactive(), in: Circle()) }
        else { plus.background(Color(.tertiarySystemFill), in: Circle()) }
    }

    private var nameLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "simcard")
            Text(label).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private var label: String {
        guard let sim = model.sims.first(where: { $0.sub == sub }) else { return String(localized: "SIM") }
        return sim.name.isEmpty ? "SIM \(sim.slot + 1)" : sim.name
    }
}

extension Date {
    init(millis: Int64) { self.init(timeIntervalSince1970: Double(millis) / 1000) }
}

func shortTime(_ ms: Int64) -> String {
    let d = Date(millis: ms)
    if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
    if Calendar.current.isDateInYesterday(d) { return String(localized: "Yesterday") }
    return d.formatted(.dateTime.day().month(.abbreviated))
}


/// Puts the keyboard away (before a menu, sheet or dialog opens over a text field).
@MainActor func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

extension View {
    /// A "Done" button above number / phone pads, which have no return key to close them.
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { hideKeyboard() }.fontWeight(.semibold)
            }
        }
    }
}
