import Perception
import SwiftUI
import YMCore
import UIKit

/// Pinned conversations above the list, as Messages draws them: large pictures, three in a row.
struct PinnedConversations: View {
    let conversations: [Conversation]
    let open: (Int64) -> Void
    let menu: (Conversation) -> UIMenu

    var body: some View {
        // Plain rows of three: a lazy grid inside a List row re-measured itself on every scroll step.
        VStack(spacing: 18) {
            ForEach(Array(stride(from: 0, to: conversations.count, by: 3)), id: \.self) { start in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(conversations[start..<min(start + 3, conversations.count)]) { c in
                        PinnedConversation(conversation: c, open: { open(c.thread) }, menu: { menu(c) })
                            .accessibilityIdentifier("pinned.\(c.thread)")
                    }
                    ForEach(0..<(3 - min(3, conversations.count - start)), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
        .padding(.vertical, 10)
    }
}

private struct PinnedConversation: View {
    private static let size: CGFloat = 96
    @Environment(\.appModel) private var model
    let conversation: Conversation
    let open: () -> Void
    let menu: () -> UIMenu

    var body: some View { WithPerceptionTracking { bodyContent } }

    private var bodyContent: some View {
        let name = model.displayName(conversation.address)
        return VStack(spacing: 6) {
            CircleMenu(avatar: Avatar(name: name, photo: model.photo(for: conversation.address), size: Self.size),
                       name: name, tap: open, menu: menu)
                .frame(width: Self.size, height: Self.size)
            HStack(spacing: 4) {
                if conversation.unread > 0 { Circle().fill(.blue).frame(width: 9, height: 9) }
                Text(name).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            .onTapGesture(perform: open)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The picture in UIKit, as Phone's favourite cards: inside a List row SwiftUI's context menu belongs to the
/// whole row and lifted every pinned conversation. A UIContextMenuInteraction of its own lifts this circle alone.
private struct CircleMenu: UIViewRepresentable {
    let avatar: Avatar
    let name: String
    let tap: () -> Void
    let menu: () -> UIMenu

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let host = UIHostingController(rootView: avatar)
        host.view.backgroundColor = .clear
        context.coordinator.host = host
        let v = host.view!
        v.isAccessibilityElement = true
        v.accessibilityTraits = .button
        v.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        v.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped)))
        return v
    }

    func updateUIView(_ v: UIView, context: Context) {
        context.coordinator.owner = self
        context.coordinator.host?.rootView = avatar
        v.accessibilityLabel = name
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var owner: CircleMenu?
        var host: UIHostingController<Avatar>?

        @objc func tapped() { owner?.tap() }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let owner else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in owner.menu() }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            preview(interaction)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            preview(interaction)
        }

        /// The circle itself is what lifts, with nothing around it.
        private func preview(_ interaction: UIContextMenuInteraction) -> UITargetedPreview? {
            guard let v = interaction.view else { return nil }
            let p = UIPreviewParameters()
            p.visiblePath = UIBezierPath(ovalIn: v.bounds)
            p.backgroundColor = .clear
            return UITargetedPreview(view: v, parameters: p)
        }
    }
}
