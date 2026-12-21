import Perception
import SwiftUI
import YMCore

/// The Phone section's search tab (iOS 18 and later): contacts and calls in one list.
struct PhoneSearchView: View {
    @Environment(\.appModel) private var model
    /// The tab bar's search text (iOS 26 and later); without it the view has its own field.
    var external: Binding<String>? = nil
    @State private var own = ""
    @State private var addingNumber: String?
    private var search: String { external?.wrappedValue ?? own }

    private static let limit = 50

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let contacts = self.contacts, groups = self.groups
        NavigationStack {
            List {
                if !contacts.isEmpty {
                    Section("Contacts") {
                        ForEach(contacts) { c in
                            NavigationLink { ContactDetailView(contact: c) } label: { ContactRow(contact: c) }
                                .accessibilityIdentifier("search.contact.\(c.id)")
                        }
                    }
                }
                if !groups.isEmpty {
                    Section("Calls") {
                        ForEach(groups) { g in
                            RecentRow(group: g, call: { model.callBack(g.latest) }, showDetails: nil)
                                .contextMenu {
                                    if model.canAddContact(g.latest.num) {
                                        Button { addingNumber = g.latest.num } label: { Label("Add to Contacts", systemImage: "person.badge.plus") }
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .accessibilityIdentifier("search.list")
            .scrollDismissesKeyboard(.immediately)
            .overlay { if !search.isEmpty && contacts.isEmpty && groups.isEmpty { EmptyStateView(searchText: search) } }
            .navigationTitle("Search")
            .addContactSheet($addingNumber)
            .modifier(OwnSearchField(text: $own, active: external == nil))
        }
    }

    private var contacts: [Contact] {
        guard !search.isEmpty else { return [] }
        return Array(model.contactBook.lazy.filter { SearchText.matches(search, names: [$0.name] + $0.emails, numbers: $0.phones.map(\.n)) }.prefix(Self.limit))
    }

    private var groups: [CallGroup] {
        guard !search.isEmpty else { return [] }
        return CallGroup.grouped(Array(model.calls(matching: search).prefix(Self.limit)))
    }
}

/// The view's own search field, for systems whose tab bar has none.
private struct OwnSearchField: ViewModifier {
    @Binding var text: String
    let active: Bool

    func body(content: Content) -> some View {
        if active { content.searchable(text: $text, prompt: Text("Search name or number")) } else { content }
    }
}
