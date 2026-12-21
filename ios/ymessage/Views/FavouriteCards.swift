import Perception
import SwiftUI
import YMCore
import UIKit

/// The favourites above the calls, as Phone draws them: tall cards four to a row, the name under each.
/// While editing, each card wears a minus badge that takes it out of the favourites.
struct FavouriteCards: View {
    let contacts: [Contact]
    let editing: Bool
    let showDetails: (Contact) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 14) {
            ForEach(contacts) { FavouriteCard(contact: $0, editing: editing, showDetails: showDetails) }
        }
        .padding(.horizontal, 16)
        .accessibilityIdentifier("favourites")
    }
}

private struct FavouriteCard: View {
    @Environment(\.appModel) private var model
    let contact: Contact
    let editing: Bool
    let showDetails: (Contact) -> Void

    var body: some View {
        VStack(spacing: 6) {
            CardView(image: Avatar.image(contact.photo), name: contact.name, editing: editing, tap: callFirst, menu: menu)
                .aspectRatio(0.66, contentMode: .fit)
                .overlay(alignment: .topLeading) { if editing { removeBadge } }
            HStack(spacing: 3) {
                Image(systemName: "phone.fill").font(.caption2)
                Text(contact.name).font(.footnote).lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .onTapGesture(perform: callFirst)
        }
        .accessibilityIdentifier("favourite.\(contact.id)")
    }

    private var removeBadge: some View {
        Button { model.setFavourite(contact, false) } label: {
            Image(systemName: "minus").font(.system(size: 13, weight: .bold)).foregroundStyle(.primary)
                .frame(width: 26, height: 26)
                .background(.regularMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .offset(x: -6, y: -6)
        .accessibilityLabel(Text("Remove from Favourites"))
        .accessibilityIdentifier("favourite.remove.\(contact.id)")
    }

    private func callFirst() {
        guard !editing, let p = contact.phones.first else { return }
        call(p.n)
    }

    private func call(_ number: String) { model.call(number, rememberedFor: number) }

    private func message(_ number: String) {
        if let t = model.thread(for: number) { Router.shared.open(thread: t) } else { Router.shared.compose(to: number) }
    }

    private func mail(_ address: String) {
        if let url = URL(string: "mailto:\(address)") { UIApplication.shared.open(url) }
    }

    /// As Phone's: Message, Call and Mail each open onto the contact's numbers or addresses.
    private func menu() -> UIMenu {
        var first = [numbersMenu("Message", "message", action: message), numbersMenu("Call", "phone", action: call)]
        if !contact.emails.isEmpty {
            first.append(submenu("Mail", "envelope", contact.emails.map { e in UIAction(title: e) { _ in mail(e) } }))
        }
        let view = UIAction(title: NSLocalizedString("View Contact", comment: ""), image: UIImage(systemName: "person.crop.circle")) { _ in
            showDetails(contact)
        }
        let remove = UIAction(title: NSLocalizedString("Remove Favorite", comment: ""), image: UIImage(systemName: "star.slash"),
                              attributes: .destructive) { _ in model.setFavourite(contact, false) }
        return UIMenu(children: [UIMenu(options: .displayInline, children: first), UIMenu(options: .displayInline, children: [view, remove])])
    }

    private func numbersMenu(_ title: String, _ image: String, action: @escaping (String) -> Void) -> UIMenu {
        submenu(title, image, contact.phones.map { p in UIAction(title: p.n, subtitle: PhoneLabel.text(p)) { _ in action(p.n) } })
    }

    private func submenu(_ title: String, _ image: String, _ children: [UIMenuElement]) -> UIMenu {
        UIMenu(title: NSLocalizedString(title, comment: ""), image: UIImage(systemName: image), children: children)
    }
}

/// The card itself, in UIKit. Inside a List row SwiftUI's context menu belongs to the whole row: it lifted every card
/// and always acted on the first. A UIContextMenuInteraction of its own lifts this card alone.
private struct CardView: UIViewRepresentable {
    let image: UIImage?
    let name: String
    let editing: Bool
    let tap: () -> Void
    let menu: () -> UIMenu

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CardUIView {
        let v = CardUIView()
        v.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        v.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped)))
        return v
    }

    func updateUIView(_ v: CardUIView, context: Context) {
        context.coordinator.card = self
        v.show(image)
        v.accessibilityLabel = name
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var card: CardView?

        @objc func tapped() { card?.tap() }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let card, !card.editing else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in card.menu() }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            preview(interaction)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            preview(interaction)
        }

        /// The card's own rounded shape is what lifts, with nothing around it.
        private func preview(_ interaction: UIContextMenuInteraction) -> UITargetedPreview? {
            guard let v = interaction.view else { return nil }
            let p = UIPreviewParameters()
            p.visiblePath = UIBezierPath(roundedRect: v.bounds, cornerRadius: CardUIView.radius)
            p.backgroundColor = .clear
            return UITargetedPreview(view: v, parameters: p)
        }
    }
}

private final class CardUIView: UIView {
    static let radius: CGFloat = 24
    private let imageView = UIImageView()
    /// No picture: the placeholder of a contact card (not the app's background).
    private let placeholder = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = Self.radius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        placeholder.colors = [UIColor(red: 0.66, green: 0.75, blue: 0.86, alpha: 1).cgColor,
                              UIColor(red: 0.36, green: 0.45, blue: 0.6, alpha: 1).cgColor]
        layer.addSublayer(placeholder)
        imageView.contentMode = .scaleAspectFill
        addSubview(imageView)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ image: UIImage?) {
        guard imageView.image !== image else { return }
        imageView.image = image
        placeholder.isHidden = image != nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        placeholder.frame = bounds
    }
}

/// Phone's + while editing favourites: every contact that is not a favourite yet, one tap adds it.
struct AddFavouriteView: View {
    @Environment(\.appModel) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View { WithPerceptionTracking { bodyContent } }

    private var bodyContent: some View {
        NavigationStack {
            List(candidates) { c in
                Button {
                    model.setFavourite(c, true)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Avatar(name: c.name, photo: c.photo, size: 36)
                        Text(c.name).foregroundStyle(.primary)
                    }
                }
                .disabled(!c.isOnThisPhone && !model.linkState.isConnected)
                .accessibilityIdentifier("addFavourite.\(c.id)")
            }
            .listStyle(.plain)
            .searchable(text: $search)
            .navigationTitle("Add Favorite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var candidates: [Contact] {
        let taken = Set(model.favourites.map(\.id))
        return model.contactBook.filter { c in
            !taken.contains(c.id) && !c.phones.isEmpty
                && (search.isEmpty || SearchText.matches(search, names: [c.name], numbers: c.phones.map(\.n)))
        }
    }
}
