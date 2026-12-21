import ServiceManagement
import SwiftUI
import YMCore

@main
struct MacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("ymessage", id: AppDelegate.mainWindow) {
            MainView()
                .environment(\.layoutDirection, .leftToRight)
        }
        .defaultSize(width: 920, height: 620)
        Settings { PhoneSettingsView().environment(\.layoutDirection, .leftToRight) }
        MenuBarExtra("ymessage", systemImage: MacModel.shared.linkState.isConnected ? "phone.connection.fill" : "phone.connection") { MenuBarMenu() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let mainWindow = "main"
    /// Set by the menu bar item and the main view: AppKit code has no other way to open a SwiftUI window.
    @MainActor static var openMainWindow: () -> Void = {}

    @MainActor static func showMainWindow() {
        NSApp.activate()
        openMainWindow()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !MacModel.isDemo { MacNotifications.shared.setUp() }
        MacModel.shared.start()
        if !MacModel.isDemo { checkForUpdatesPeriodically() }
    }

    /// The app lives in the menu bar for weeks: an hourly tick, the check itself throttles.
    private func checkForUpdatesPeriodically() {
        Task { @MainActor in
            while !Task.isCancelled {
                await MacNotifications.shared.announceUpdate()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { MacModel.shared.markOpenThreadRead() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { MacModel.shared.saveNow() }
}

private struct MenuBarMenu: View {
    @Environment(\.openWindow) private var openWindow
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage(AppUpdate.latestKey) private var latest = ""
    private var model: MacModel { .shared }

    var body: some View {
        if AppUpdate.isNewer(latest, than: AppUpdate.installed) {
            Button("دانلود نسخهٔ \(latest)") { NSWorkspace.shared.open(AppUpdate.Platform.mac.download) }
            Divider()
        }
        Text(model.linkState.title)
        if let call = model.callElsewhere { Button("انتقال تماس به این مک") { model.take(call) } }
        Divider()
        Button("باز کردن ymessage") { NSApp.activate(); openWindow(id: AppDelegate.mainWindow) }
        SettingsLink { Text("گوشی و تنظیمات…") }
        Toggle("اجرا هنگام ورود به مک", isOn: $opensAtLogin)
            .onChange(of: opensAtLogin) { _, on in
                do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                catch { model.lastError = String(localized: "تنظیم اجرای خودکار ذخیره نشد.") }
            }
        Divider()
        Button("خروج") { NSApp.terminate(nil) }
    }
}

extension YMLink.State {
    var title: String {
        switch self {
        case .connected: String(localized: "وصل به گوشی")
        case .poweredOff: String(localized: "بلوتوث مک خاموش است")
        case .unauthorized: String(localized: "اجازهٔ بلوتوث داده نشده")
        case .unpaired: String(localized: "گوشی جفت نشده")
        case .searching: String(localized: "در جست‌وجوی گوشی…")
        case .connecting, .handshaking: String(localized: "در حال اتصال…")
        }
    }
}
