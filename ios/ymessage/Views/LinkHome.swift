import Perception
import SwiftUI
import YMCore

/// The Link tab, ymessage's own design: Willy over a full-screen light (red and sad while the phones are apart), the
/// Android phone's name and state, quick actions, status tiles and cards that open each settings page.
struct LinkView: View {
    @Environment(\.appModel) private var model
    @State private var scanning = false
    @State private var confirmUnpair = false
    @State private var path: [LinkPage] = []
    @State private var anchor = WillyAnchor()
    #if DEBUG
    @State private var demoActionRan = false
    #endif

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let mood = WillyMood(model.linkState)
        NavigationStack(path: $path) {
            ZStack {
                WillyLightView(mood: mood, anchor: anchor).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 24) {
                        WillyHero(mood: mood, anchor: anchor)
                        if model.isPaired {
                            PairedLinkContent(stateLine: stateLine, open: { path.append($0) },
                                              pairAgain: { scanning = true }, unpair: { confirmUnpair = true })
                        } else {
                            UnpairedLinkContent(stateLine: stateLine, open: { path.append($0) }) { scanning = true }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .accessibilityIdentifier("link.list")
            }
            .navigationTitle("Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu { SectionMenuItems(current: .link) } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel(Text("Back"))
                        .accessibilityIdentifier("link.sections")
                }
            }
            .navigationDestination(for: LinkPage.self) { LinkPageView(page: $0) }
            .onAppear { model.refreshNet(); runDemoAction() }
            .onChangeCompat(of: model.linkState.isConnected) { up in if up { model.refreshNet() } }
            // Full screen: nothing of the Link tab shows around or behind the camera.
            .fullScreenCover(isPresented: $scanning) {
                PairingView { code in
                    scanning = false
                    if let code { model.pair(code) }
                }
                .environment(\.appModel, AppModel.shared)
            }
            .confirmationDialog("Forget the Android phone and delete synced data from this iPhone?", isPresented: $confirmUnpair,
                                titleVisibility: .visible) {
                Button("Unpair", role: .destructive) { model.unpair() }
            }
        }
    }

    private var stateLine: String {
        switch model.linkState {
        case .connected(let t): String(localized: "Connected over \(["wifi": "Wi-Fi", "l2cap": "L2CAP"][t] ?? "GATT")")
        case .connecting, .handshaking: String(localized: "Connecting…")
        case .searching: model.isPaired ? String(localized: "Searching for Android phone…") : String(localized: "Not paired")
        case .poweredOff: String(localized: "Bluetooth is off")
        case .unauthorized: String(localized: "Allow Bluetooth for ymessage in Settings")
        case .unpaired: String(localized: "Not paired")
        }
    }

    /// Screenshot launch arguments: open the scanner, the report or the page a section lives on.
    private func runDemoAction() {
        #if DEBUG
        guard !demoActionRan else { return }
        demoActionRan = true
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-YMDemoPair") || args.contains("-YMDemoPairManual") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { scanning = true }
        }
        let pages: [(String, LinkPage)] = [
            ("-YMDemoReport", .report), ("-YMDemoPhoneTools", .tools), ("-YMDemoCallSim", .phone),
            ("-YMDemoTextSim", .phone), ("-YMDemoVPN", .internet),
        ]
        if let page = pages.first(where: { args.contains($0.0) })?.1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { path.append(page) }
        }
        #endif
    }
}

enum LinkPage: Hashable {
    case phone, internet, audio, tools, iphone, sounds, blocked, help, firstCall, report, log
}

private struct LinkPageView: View {
    @Environment(\.appModel) private var model
    let page: LinkPage

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        switch page {
        case .blocked: BlockedListView()
        case .firstCall: FirstCallView()
        case .report: ProblemReportView()
        case .log: LinkLogView()
        case .help: settings("Help") { HelpSections() }
        case .sounds: settings("Sounds") { SoundsSection() }
        case .iphone: settings("This iPhone") { LikeIPhoneSection(); PhoneLinksSection() }
        case .phone, .internet, .audio, .tools:
            if let s = model.status { statusPage(s) } else { EmptyStateView("Not connected", systemImage: "antenna.radiowaves.left.and.right.slash") }
        }
    }

    @ViewBuilder private func statusPage(_ s: StatusBody) -> some View {
        switch page {
        case .phone: settings("Phone") { PhoneInfoSection(status: s); CallSimSection(sims: s.sims); TextSimSection(sims: s.sims) }
        case .internet: settings("Internet") { InternetSection(status: s); VPNSection() }
        case .audio: settings("Call audio") { CallAudioSection(status: s) }
        default: settings("Phone tools") { if let t = s.tools { PhoneToolsSection(status: s, tools: t) } }
        }
    }

    private func settings<Content: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) -> some View {
        List { content() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Paired

private struct PairedLinkContent: View {
    @AppStorage(AppUpdate.latestKey) private var latestVersion = ""
    @Environment(\.appModel) private var model
    @AppStorage(HomeScreenIconInstaller.addedKey) private var iconsAdded = false
    let stateLine: String
    let open: (LinkPage) -> Void
    let pairAgain: () -> Void
    let unpair: () -> Void

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        VStack(spacing: 6) {
            Text(model.peerName)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text(stateLine).font(.subheadline).foregroundStyle(.secondary)
            if model.linkState == .searching {
                Text("Open ymessage on the Android phone and check that Bluetooth is enabled on both devices.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
        }
        .padding(.top, -12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("link.peer")

        HStack(alignment: .top, spacing: 0) {
            QuickAction("Sync", "arrow.triangle.2.circlepath", id: "link.sync") { model.requestSync(full: true) }
                .disabled(!model.linkState.isConnected)
            QuickAction("Test call", "phone", id: "link.firstCall") { open(.firstCall) }
            QuickAction("Report", "exclamationmark.bubble", id: "link.report") { open(.report) }
            QuickAction("Pair again", "qrcode.viewfinder", id: "link.pairAgain", action: pairAgain)
        }

        if let days = Signing.daysLeft, days <= 3 {
            NoteCard(icon: "clock.badge.exclamationmark", tint: days <= 1 ? .red : .orange) {
                Text("App expires") + Text(verbatim: " · ") + Text(days == 0 ? String(localized: "Today") : String(localized: "in \(days) days"))
            }
            .onTapGesture { open(.help) }
        }

        // Once added it goes; This iPhone › Home Screen can add them again.
        if !iconsAdded {
            NoteCard(icon: "plus.app.fill", tint: .blue) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add Phone and Messages icons").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("Installs the Home Screen profile: Safari opens, tap Allow, then install it in Settings.")
                }
            }
            .onTapGesture { HomeScreenIconInstaller.shared.install() }
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("link.installProfile")
        }

        if let s = model.status {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                StatusTile(icon: s.charging ? "battery.100.bolt" : "battery.75", tint: .green,
                           value: "\(s.battery)%", label: "Battery")
                StatusTile(icon: "waveform", tint: .orange,
                           value: s.helper.state == "running" ? String(localized: "Running") : String(localized: "Stopped"),
                           label: "Audio helper")
                    .accessibilityIdentifier("link.audioHelper")
                StatusTile(icon: "phone.fill", tint: .blue,
                           value: s.dialer ? "ymessage" : String(localized: "Not set"), label: "Default phone app")
                StatusTile(icon: "wifi", tint: .indigo,
                           value: s.adbWifi ? String(localized: "On") : String(localized: "Off"), label: "Wireless debugging")
            }
        }

        NoteCard(icon: "moon.zzz.fill", tint: .yellow) {
            Text("ymessage keeps the link in the background and when the screen is locked. Swiping ymessage away in the app switcher stops it until you open it again: iOS does not relaunch a force-quit app for Bluetooth.")
        }

        LinkCard {
            if let s = model.status {
                LinkRow("Phone", "simcard.fill", .green) { open(.phone) }
                LinkRow("Internet", "antenna.radiowaves.left.and.right", .blue) { open(.internet) }
                LinkRow("Call audio", "waveform", .orange) { open(.audio) }
                if let t = s.tools, t.ussd == true || t.find == true || t.ringer == true {
                    LinkRow("Phone tools", "wrench.and.screwdriver.fill", .purple) { open(.tools) }
                }
            }
            LinkRow("Sounds", "speaker.wave.2.fill", .pink) { open(.sounds) }
            LinkRow("This iPhone", "iphone", .gray) { open(.iphone) }
            LinkRow("Blocked Contacts", "hand.raised.fill", .red, value: "\(model.blockLists.blocked.count)") { open(.blocked) }
                .accessibilityIdentifier("link.blocked")
            LinkRow("Help", "questionmark.circle.fill", .indigo, last: true, dot: AppUpdate.isNewer(latestVersion, than: AppUpdate.installed)) { open(.help) }
        }

        Button(role: .destructive, action: unpair) {
            Text("Unpair").font(.body.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 16)
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityIdentifier("link.unpair")

        VStack(spacing: 4) {
            Text(verbatim: "\u{200F}همهٔ حقوق این نرم‌افزار متعلق به فون پلاس است. هرگونه استفاده، کپی، انتشار یا تغییر بدون اجازهٔ کتبی فون پلاس ممنوع است.").environment(\.layoutDirection, .rightToLeft)
            Text(verbatim: "© 2026 Phone Plus. All rights reserved.")
        }
        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 8)
    }
}

// MARK: - Not paired

private struct UnpairedLinkContent: View {
    @AppStorage(AppUpdate.latestKey) private var latestVersion = ""
    let stateLine: String
    let open: (LinkPage) -> Void
    let scan: () -> Void
    @Environment(\.appModel) private var model

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let blocked = model.linkState == .poweredOff || model.linkState == .unauthorized
        VStack(spacing: 8) {
            Text("Connect your Android phone")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text("Use your Android SIM for calls and texts on this device.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Label(stateLine, systemImage: blocked ? "exclamationmark.circle.fill" : "link")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(blocked ? Color.orange : Color.secondary)
                .padding(.top, 4)
        }
        .padding(.top, -12)

        VStack(alignment: .leading, spacing: 18) {
            step(1, "Set up ymessage on Android", "On the phone with the SIM, install ymessage and complete its setup.")
            step(2, "Show the pairing code", "In ymessage on Android, tap Pair iPhone. The QR code is available for five minutes.")
            step(3, "Scan with this device", "Keep both phones nearby. Scan it here, or point this iPhone's Camera at it and tap Open in Cellular. You can also enter the code manually from the scanner.")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

        VStack(spacing: 12) {
            if model.linkState == .poweredOff {
                Text("Turn on Bluetooth in Settings on this device before pairing.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button(action: scan) {
                Label("Scan Pairing Code", systemImage: "qrcode.viewfinder")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.blue, in: Capsule())
            }
            .accessibilityIdentifier("link.scan")
            if model.linkState == .unauthorized, let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: url).font(.subheadline.weight(.semibold))
            }
        }

        LinkCard {
            LinkRow("This iPhone", "iphone", .gray) { open(.iphone) }
            LinkRow("Help", "questionmark.circle.fill", .indigo, last: true, dot: AppUpdate.isNewer(latestVersion, than: AppUpdate.installed)) { open(.help) }
        }

        Label("Calls and texts stay on your devices and travel over an encrypted Bluetooth link.", systemImage: "lock.shield")
            .font(.footnote).foregroundStyle(.secondary)
            .padding(.horizontal, 8)
    }

    private func step(_ number: Int, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(number.formatted())
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color.blue, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Help page

private struct HelpSections: View {
    @Environment(\.appModel) private var model

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        SigningSection()
        Section {
            if let last = model.lastSync {
                LabeledContent("Last sync", value: last.formatted(date: .omitted, time: .shortened))
            }
            Button("Sync everything again") { model.requestSync(full: true) }.disabled(!model.linkState.isConnected)
        }
        Section {
            if model.isPaired {
                NavigationLink("Test your first call", value: LinkPage.firstCall)
            }
            NavigationLink("Link log", value: LinkPage.log).accessibilityIdentifier("link.log")
            NavigationLink("Send a problem report", value: LinkPage.report)
            UpdateRow()
        }
        #if DEBUG
        DeveloperSection()
        #endif
    }
}

private struct UpdateRow: View {
    @AppStorage(AppUpdate.latestKey) private var latest = ""
    @Environment(\.openURL) private var openURL
    @State private var result: LocalizedStringKey?
    private var available: Bool { AppUpdate.isNewer(latest, than: AppUpdate.installed) }

    var body: some View {
        Button(action: tap) {
            HStack {
                Text("Check for updates")
                Spacer()
                if available {
                    Text(verbatim: latest).foregroundStyle(.secondary)
                    Circle().fill(.blue).frame(width: 10, height: 10)
                } else if let result {
                    Text(result).foregroundStyle(.secondary)
                } else {
                    Text(verbatim: AppUpdate.installed).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func tap() {
        if available { openURL(AppUpdate.Platform.ios.download); return }
        Task { result = await AppUpdate.refresh(.ios) ? "Up to date" : "Could not check" }
    }
}

// MARK: - Building blocks

/// A round glass button with its label under it, as on a contact's page.
private struct QuickAction: View {
    @Environment(\.isEnabled) private var enabled
    let title: LocalizedStringKey
    let icon: String
    let id: String
    let action: () -> Void

    init(_ title: LocalizedStringKey, _ icon: String, id: String, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.id = id; self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .medium))
                    .frame(width: 58, height: 58)
                    .posterGlass(Circle(), interactive: true)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(enabled ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

private struct StatusTile: View {
    let icon: String
    let tint: Color
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconTile(icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct NoteCard<Content: View>: View {
    let icon: String
    let tint: Color
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(tint)
            content.font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct LinkCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct LinkRow: View {
    let title: LocalizedStringKey
    let icon: String
    let tint: Color
    var value: String?
    var last = false
    var dot = false
    let action: () -> Void

    init(_ title: LocalizedStringKey, _ icon: String, _ tint: Color, value: String? = nil, last: Bool = false, dot: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.tint = tint; self.value = value; self.last = last; self.dot = dot; self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                IconTile(icon: icon, tint: tint)
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let value { Text(value).foregroundStyle(.secondary) }
                if dot { Circle().fill(.blue).frame(width: 10, height: 10) }
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            if !last { Divider().padding(.leading, 60) }
        }
    }
}

private struct IconTile: View {
    let icon: String
    let tint: Color

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
