import Perception
import SwiftUI
import YMCore

extension CallEntry {
    var isMissed: Bool { type == 3 || type == 5 }
    var isOutgoing: Bool { type == 2 }
}

/// Calls in a row with the same number on the same day, shown as one line with a count, as Phone does.
struct CallGroup: Identifiable, Equatable {
    var calls: [CallEntry]
    var latest: CallEntry { calls[0] }
    var id: Int64 { latest.id }

    /// [entries] newest first.
    static func grouped(_ entries: [CallEntry], calendar: Calendar = .current) -> [CallGroup] {
        var groups: [CallGroup] = []
        for entry in entries {
            if let last = groups.last?.latest, last.num == entry.num, last.isMissed == entry.isMissed,
               calendar.isDate(Date(millis: last.date), inSameDayAs: Date(millis: entry.date)) {
                groups[groups.count - 1].calls.append(entry)
            } else {
                groups.append(CallGroup(calls: [entry]))
            }
        }
        return groups
    }
}

struct RecentRow: View {
    @Environment(\.appModel) private var model
    let group: CallGroup
    let call: () -> Void
    let showDetails: (() -> Void)?

    private var entry: CallEntry { group.latest }
    private var name: String { entry.name ?? model.displayName(entry.num) }

    var body: some View { WithPerceptionTracking { bodyContent } }

    private var bodyContent: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Avatar(name: name, photo: model.photo(for: entry.num), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline).lineLimit(1)
                        .foregroundStyle(entry.isMissed ? .red : .primary)
                    HStack(spacing: 4) {
                        Image(systemName: entry.isOutgoing ? "arrow.up.right" : "arrow.down.left").font(.footnote)
                        Text(subtitle)
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(shortTime(entry.date)).font(.subheadline).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture { (showDetails ?? call)() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("recent.\(entry.id)")
            Button(action: call) {
                Image(systemName: "phone.fill").font(.body).foregroundStyle(.blue)
                    .frame(width: 40, height: 40).background(Color(.tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Call"))
            .accessibilityIdentifier("recent.call.\(entry.id)")
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 52 }
    }

    /// "mobile (2)" under the name, as Phone shows the line and how many calls it groups.
    private var subtitle: String {
        let line = model.simName(entry.sub) ?? String(localized: "mobile")
        return group.calls.count > 1 ? "\(line) (\(group.calls.count))" : line
    }
}
