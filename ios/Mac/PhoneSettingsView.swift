import ServiceManagement
import SwiftUI
import YMCore

/// The phone this Mac is linked to and the app's own settings, in the Settings window (⌘,).
struct PhoneSettingsView: View {
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmsUnpair = false
    @State private var willyAnchor = WillyMacAnchor()
    @AppStorage(AppUpdate.latestKey) private var latest = ""
    @State private var updateResult: String?
    private var model: MacModel { .shared }
    private var updateAvailable: Bool { AppUpdate.isNewer(latest, than: AppUpdate.installed) }
    private var status: StatusBody? { model.data.lastStatus }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                if let status { phoneCard(status) }
                if let sims = status?.sims, !sims.isEmpty { simCard(sims) }
                settingsCard
                Button("قطع ارتباط با گوشی…", role: .destructive) { confirmsUnpair = true }
                    .buttonStyle(.plain).foregroundStyle(.red).font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity).frame(height: 36).liquidGlass(Capsule())
                    .disabled(!model.paired)
                licence
            }
            .padding(20)
        }
        .background(WillyMacLight(mood: WillyMood(mac: model.linkState), anchor: willyAnchor).ignoresSafeArea())
        .frame(width: 420, height: 640)
        .confirmationDialog("ارتباط این مک با گوشی قطع شود؟", isPresented: $confirmsUnpair) {
            Button("قطع ارتباط", role: .destructive) { model.unpair() }
            Button("انصراف", role: .cancel) {}
        }
    }

    private var licence: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Label("حقوق و مجوز", systemImage: "lock.shield").font(.system(size: 13, weight: .semibold))
                Text("همهٔ حقوق این نرم‌افزار متعلق به فون پلاس است. هرگونه استفاده، کپی، انتشار یا تغییر بدون اجازهٔ کتبی فون پلاس ممنوع است.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, AppLanguage.current == .persian ? .rightToLeft : .leftToRight)
                Text(verbatim: "© 2026 Phone Plus. All rights reserved.").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            WillyFace(mood: WillyMood(mac: model.linkState))
                .frame(width: 150, height: 150)
                .background(WillyMacAnchorView(anchor: willyAnchor))
            Text(verbatim: status?.device ?? String(localized: "گوشی")).font(.system(size: 17, weight: .semibold))
            HStack(spacing: 6) {
                Circle().fill(model.linkState.isConnected ? .green : .red).frame(width: 7, height: 7)
                Text(model.linkState.title).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private func phoneCard(_ status: StatusBody) -> some View {
        Card {
            Row(icon: status.charging ? "battery.100.bolt" : "battery.75", title: String(localized: "باتری"), value: "\u{2066}\(status.battery)%\u{2069}")
            Divider()
            Row(icon: "wifi", title: String(localized: "وای‌فای"), value: status.wifi ? String(localized: "روشن") : String(localized: "خاموش"))
            Divider()
            Row(icon: "phone.fill", title: String(localized: "دیالر پیش‌فرض"), value: status.dialer ? "ymessage" : String(localized: "نه"))
            Divider()
            Row(icon: "waveform", title: String(localized: "صدای تماس"), value: status.helper.up ? String(localized: "آماده") : String(localized: "آماده نیست"))
        }
    }

    private func simCard(_ sims: [SimInfo]) -> some View {
        Card {
            ForEach(Array(sims.enumerated()), id: \.element.id) { index, sim in
                if index > 0 { Divider() }
                Row(icon: "simcard.fill", title: String(localized: "سیم \(sim.slot + 1) · \(sim.carrier.isEmpty ? sim.name : sim.carrier)"),
                    value: [sim.net, "\u{2066}\(sim.signal)/4\u{2069}"].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }

    private var settingsCard: some View {
        Card {
            HStack {
                Label("اجرا هنگام ورود به مک", systemImage: "power").font(.system(size: 13))
                Spacer()
                Toggle("", isOn: $opensAtLogin).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            .padding(.vertical, 6)
            .onChange(of: opensAtLogin) { _, on in
                do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                catch { model.lastError = String(localized: "تنظیم اجرای خودکار ذخیره نشد.") }
            }
            Divider()
            HStack {
                Label("زبان", systemImage: "globe").font(.system(size: 13))
                Spacer()
                Picker("زبان", selection: Binding(get: { AppLanguage.current }, set: { AppLanguage.use($0) })) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text(verbatim: $0.title) }
                }
                .labelsHidden().fixedSize().controlSize(.small)
            }
            .padding(.vertical, 6)
            Divider()
            updateRow
        }
    }
    private var updateRow: some View {
        HStack {
            Label("به‌روزرسانی", systemImage: "arrow.down.circle").font(.system(size: 13))
            if updateAvailable { Circle().fill(.blue).frame(width: 8, height: 8) }
            Spacer()
            Text(verbatim: updateAvailable ? latest : updateResult ?? AppUpdate.installed)
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Button(updateAvailable ? "دانلود" : "بررسی", action: checkOrDownload).controlSize(.small)
        }
        .padding(.vertical, 6)
    }

    private func checkOrDownload() {
        if updateAvailable { NSWorkspace.shared.open(AppUpdate.Platform.mac.download); return }
        Task {
            let reached = await AppUpdate.refresh(.mac)
            updateResult = reached ? String(localized: "برنامه به‌روز است") : String(localized: "بررسی انجام نشد")
        }
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .liquidGlass(RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: false)
    }
}

private struct Row: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack {
            Label(title, systemImage: icon).font(.system(size: 13))
            Spacer()
            Text(verbatim: value).font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }
}
