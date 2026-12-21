import Perception
import SwiftUI

/// Phone and Messages are separate screens, as on the iPhone; these menu entries lead from one to the others.
struct SectionMenuItems: View {
    @Environment(\.router) private var router
    let current: Router.Tab

    var body: some View {
        if current != .recents { entry("Phone calls", "phone", .recents, id: "section.phone") }
        if current != .messages { entry("Messages", "message", .messages, id: "section.messages") }
        if current != .link { entry("Link settings", "gear", .link, id: "section.link") }
    }

    private func entry(_ title: LocalizedStringKey, _ image: String, _ tab: Router.Tab, id: String) -> some View {
        Button { router.tab = tab } label: { Label(title, systemImage: image) }
            .accessibilityIdentifier(id)
    }
}

/// Link › Home Screen: the two extra icons and the notification sound.
struct LikeIPhoneSection: View {
    var body: some View {
        Section {
            Button { HomeScreenIconInstaller.shared.install() } label: {
                Label("Add Phone and Messages icons", systemImage: "plus.app")
            }
            .accessibilityIdentifier("link.addIcons")
        } header: {
            Text("Home Screen")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Safari opens and asks to download a profile: tap Allow, then install it in Settings › General › VPN & Device Management.")
                if !MessageSound.isAvailable {
                    Text("For the Messages sound, choose Note in Settings › Sounds & Haptics › Default Alerts (iOS 17.2 or later).")
                }
            }
        }
    }
}

/// The licence texts of the code this app is built from.

/// Link › Sounds: one tone per kind of alert, tried out by tapping it.
struct SoundsSection: View {
    @Environment(\.appModel) private var model
    @State private var chosen = Dictionary(uniqueKeysWithValues: SoundSlot.allCases.map { ($0, $0.tone) })

    var body: some View {
        ForEach(SoundSlot.allCases, id: \.self) { slot in
            Section {
                ForEach(slot.choices) { tone in
                    Button { choose(tone, for: slot) } label: {
                        HStack {
                            Text(tone.title).foregroundStyle(.primary)
                            Spacer()
                            if chosen[slot] == tone { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                    .accessibilityIdentifier("sound.\(slot.rawValue).\(tone.rawValue)")
                }
            } header: {
                Label(slot.title, systemImage: slot.icon)
            } footer: {
                if slot == .ring { Text("The ringtone changes from the next call. iOS plays it only while the phone is not on silent.") }
            }
        }
    }

    private func choose(_ tone: SoundTone, for slot: SoundSlot) {
        slot.tone = tone
        chosen[slot] = tone
        tone.preview()
        if slot == .ring { model.calls.refreshRingtone() }
    }
}
