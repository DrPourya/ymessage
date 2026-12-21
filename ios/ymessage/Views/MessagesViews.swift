import Perception
import SwiftUI
import YMCore

struct MessagesView: View {
    @Environment(\.appModel) private var model
    @Environment(\.router) private var router
    @State private var search = ""
    @State private var path: [Int64] = []
    @State private var compose: ComposeRequest?
    @State private var deleting: Conversation?
    @State private var blocking: String?
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<Int64> = []
    @State private var unreadOnly = false
    @State private var confirmDeleteSelected = false

    private var selecting: Bool { editMode.isEditing }
    private var visibleConversations: [Conversation] {
        unreadOnly ? model.conversations.filter { $0.unread > 0 } : model.conversations
    }
    /// Pinned ones stand above the list, except while filtering: then every conversation is a row. As in Messages they
    /// stay while selecting (so the list does not jump), but only the rows below them are selectable.
    private var showsPins: Bool { !unreadOnly && search.isEmpty }
    private var pins: [Conversation] { showsPins ? model.pinnedConversations : [] }
    private var rows: [Conversation] {
        let pinned = Set(pins.map(\.thread))
        return visibleConversations.filter { !pinned.contains($0.thread) }
    }
    /// Only conversations that are still on screen are acted on: one deleted or filtered out meanwhile is not.
    private var selected: [Conversation] { visibleConversations.filter { selection.contains($0.thread) } }

    private func startSelecting() {
        hideKeyboard()
        search = ""
        selection = []
        withAnimation { editMode = .active }
    }

    private func finishSelecting() {
        selection = []
        withAnimation { editMode = .inactive }
    }

    /**
     * The list always has a selection, so it offers the two-finger swipe that selects several conversations at once, as
     * Messages does (#93). Outside selecting, a row the list selects by a tap is opened and not kept (since 1.3.1 a tap
     * must open the conversation); several rows (the two-finger swipe) start selecting with them. A search hit's tag is
     * a message id, never kept as a conversation: its conversation opens.
     */
    private var listSelection: Binding<Set<Int64>> {
        Binding(get: { selecting ? selection : [] }, set: { new in
            if selecting { selection = new; return }
            if !search.isEmpty {
                if let id = new.first, let hit = searchHits.first(where: { $0.id == id }) { path = [hit.thread] }
                return
            }
            if new.count > 1 {
                hideKeyboard()
                selection = new
                withAnimation { editMode = .active }
            } else if let t = new.first {
                path = [t]
            }
        })
    }

    @ViewBuilder private func muteButton(_ c: Conversation) -> some View {
        let muted = model.isMuted(c.thread)
        Button { model.setMuted(c.thread, !muted) } label: {
            Label(muted ? "Show Alerts" : "Hide Alerts", systemImage: muted ? "bell" : "bell.slash")
        }
    }

    /// [canPinMore] is asked once per list, not once per row: each ask rebuilds the pinned conversations.
    @ViewBuilder private func pinButton(_ c: Conversation, canPinMore: Bool) -> some View {
        let pinned = model.isPinned(c.thread)
        if pinned || canPinMore {
            Button { withAnimation { model.setPinned(c.thread, !pinned) } } label: {
                Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
            }
        }
    }

    @ViewBuilder private func conversationMenu(_ c: Conversation, canPinMore: Bool) -> some View {
        pinButton(c, canPinMore: canPinMore)
        muteButton(c)
        if model.isBlocked(c.address) {
            Button { model.setBlocked(c.address, false) } label: { Label("Unblock", systemImage: "hand.raised.slash") }
        } else {
            Button(role: .destructive) { blocking = c.address } label: { Label("Block", systemImage: "hand.raised") }
        }
        Button(role: .destructive) { deleting = c } label: { Label("Delete", systemImage: "trash") }
    }

    /// The same entries as `conversationMenu`, in UIKit: each pinned circle holds a menu of its own.
    private func pinnedMenu(_ c: Conversation) -> UIMenu {
        let muted = model.isMuted(c.thread)
        let blocked = model.isBlocked(c.address)
        func action(_ title: String, _ image: String, destructive: Bool = false, _ run: @escaping () -> Void) -> UIAction {
            UIAction(title: NSLocalizedString(title, comment: ""), image: UIImage(systemName: image),
                     attributes: destructive ? .destructive : []) { _ in run() }
        }
        return UIMenu(children: [
            action("Unpin", "pin.slash") { withAnimation { model.setPinned(c.thread, false) } },
            action(muted ? "Show Alerts" : "Hide Alerts", muted ? "bell" : "bell.slash") { model.setMuted(c.thread, !muted) },
            blocked ? action("Unblock", "hand.raised.slash") { model.setBlocked(c.address, false) }
                    : action("Block", "hand.raised", destructive: true) { blocking = c.address },
            action("Delete", "trash", destructive: true) { deleting = c },
        ])
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        NavigationStack(path: $path) {
            // A tap on a row opens it, two fingers swiped down the rows select them (listSelection).
            List(selection: listSelection) {
                // Search hits are messages, whose ids must not mix with the selected conversations' ids.
                if !search.isEmpty && !selecting {
                    let hits = searchHits
                    if hits.isEmpty { Text("No results").foregroundStyle(.secondary) }
                    ForEach(hits) { m in
                        NavigationLink(value: m.thread) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.displayName(m.addr)).font(.subheadline.weight(.semibold))
                                Text(MessageText.plain(m.body)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .accessibilityIdentifier("searchHit.\(m.id)")
                    }
                } else {
                    // Worked out once: asked per row, each row rebuilt the pins and the rows, and the list stuttered once something was pinned.
                    let pins = self.pins, rows = self.rows, firstRow = rows.first?.id, canPinMore = model.canPinMore
                    if model.status?.sms == false {
                        Label("Texts are off on the Android phone. Turn them on in ymessage Settings there.", systemImage: "message.badge")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .listRowSeparator(.hidden)
                            .accessibilityIdentifier("smsOff")
                    }
                    if !pins.isEmpty {
                        PinnedConversations(conversations: pins, open: { path = [$0] }, menu: pinnedMenu)
                            .listRowSeparator(.hidden)
                            .allowsHitTesting(!selecting)
                    }
                    ForEach(rows) { c in
                        NavigationLink(value: c.thread) { ConversationRow(conversation: c, chevron: ConversationRow.drawsChevron) }
                            .hidesLinkIndicator()
                            .accessibilityIdentifier("conversation.\(c.thread)")
                            // On the row itself (inside the label it is ignored). Measured on Messages (iOS 26, 3x shot):
                            // dot from 7pt, 21pt to the right edge, 93pt rows.
                            .listRowInsets(EdgeInsets(top: 14, leading: 7, bottom: 14, trailing: 21))
                            .listRowSeparator(c.id == firstRow ? .hidden : .automatic, edges: .top)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                pinButton(c, canPinMore: canPinMore).tint(.yellow)
                                if c.unread > 0 {
                                    Button { model.markRead(threads: [c.thread]) } label: { Label("Read", systemImage: "envelope.open") }
                                        .tint(.blue)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { deleting = c } label: { Label("Delete", systemImage: "trash") }
                                muteButton(c).tint(.indigo)
                            }
                            .contextMenu { conversationMenu(c, canPinMore: canPinMore) }
                    }
                }
            }
            .listStyle(.plain)
            .accessibilityIdentifier("messages.list")
            .onAppear { model.pinFavouritesOnce() }
            .environment(\.editMode, $editMode)
            .overlay {
                if model.conversations.isEmpty && search.isEmpty {
                    EmptyStateView(model.syncing ? "Syncing…" : "No messages",
                                           systemImage: "message",
                                           description: Text(model.isPaired ? "" : "Pair with your Android phone in Link settings."))
                } else if unreadOnly && visibleConversations.isEmpty && search.isEmpty {
                    EmptyStateView("No Unread Messages", systemImage: "envelope.open")
                }
            }
            .confirmationDialog("\(selected.count) Selected", isPresented: $confirmDeleteSelected, titleVisibility: .visible) {
                Button(selected.count == 1 ? LocalizedStringKey("Delete Conversation") : LocalizedStringKey("Delete \(selected.count) Conversations"),
                       role: .destructive) {
                    model.deleteConversations(selected.map(\.thread))
                    finishSelecting()
                }
            } message: {
                Text(selected.count == 1 ? LocalizedStringKey("This conversation will be deleted from your Android phone and all your devices.")
                     : LocalizedStringKey("These conversations will be deleted from your Android phone and all your devices."))
            }
            .confirmationDialog(deleting.map { model.displayName($0.address) } ?? "",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                if let c = deleting {
                    Button("Delete Conversation", role: .destructive) { model.deleteConversation(c.thread) }
                }
            } message: {
                Text("This conversation will be deleted from your Android phone and all your devices.")
            }
            .confirmationDialog(blocking.map { model.displayName($0) } ?? "",
                                isPresented: Binding(get: { blocking != nil }, set: { if !$0 { blocking = nil } }), titleVisibility: .visible) {
                if let n = blocking {
                    Button("Block Contact", role: .destructive) { model.setBlocked(n, true) }
                }
            } message: {
                Text("You will not receive phone calls or messages from people on the block list.")
            }
            .searchable(text: $search, prompt: Text("Search"))
            .scrollDismissesKeyboard(.immediately)
            .refreshable { model.requestSync() }
            .navigationTitle(unreadOnly ? LocalizedStringKey("Unread") : LocalizedStringKey("Messages"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(selecting ? .hidden : .automatic, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if selecting {
                        let rows = self.rows
                        let all = !rows.isEmpty && selected.count == rows.count
                        Button(all ? LocalizedStringKey("Deselect All") : LocalizedStringKey("Select All")) {
                            selection = all ? [] : Set(rows.map(\.thread))
                        }
                        .accessibilityIdentifier("messages.selectAll")
                    } else {
                        Menu {
                            Button { startSelecting() } label: { Label("Select Messages", systemImage: "checkmark.circle") }
                                .disabled(model.conversations.isEmpty)
                            Button { model.markAllRead() } label: { Label("Read All", systemImage: "envelope.open") }
                                .disabled(model.unreadTotal == 0)
                            Divider()
                            SectionMenuItems(current: .messages)
                        } label: { Text("Edit") }
                        .tint(.primary)
                        .accessibilityIdentifier("messages.edit")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if selecting {
                        Button { finishSelecting() } label: { Text("Done").fontWeight(.semibold) }
                            .accessibilityIdentifier("messages.done")
                    } else {
                        Menu {
                            Picker("Filter", selection: $unreadOnly) {
                                Label("All Messages", systemImage: "message").tag(false)
                                Label("Unread", systemImage: "message.badge").tag(true)
                            }
                        } label: { FilterIcon(on: unreadOnly) }
                        .tint(.primary)
                        .accessibilityIdentifier("messages.filter")
                    }
                }
                composeItems
                ToolbarItemGroup(placement: .bottomBar) {
                    if selecting {
                        Button("Read") {
                            model.markRead(threads: selected.map(\.thread))
                            finishSelecting()
                        }
                        .disabled(!selected.contains { $0.unread > 0 })
                        .accessibilityIdentifier("messages.read")
                        Spacer()
                        Text("\(selected.count) Selected").font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("messages.selectedCount")
                        Spacer()
                        Button("Delete", role: .destructive) { confirmDeleteSelected = true }
                            .disabled(selected.isEmpty || !model.linkState.isConnected)
                            .accessibilityIdentifier("messages.delete")
                    }
                }
            }
            .navigationDestination(for: Int64.self) { ThreadView(thread: $0) }
            .sheet(item: $compose) { request in
                ComposeView(initialTo: request.to) { thread in
                    compose = nil
                    if let thread { path = [thread] }
                }
                .environment(\.appModel, AppModel.shared).environment(\.router, Router.shared)
            }
            .onChangeCompat(of: router.openThread) { t in
                if let t { finishSelecting(); path = [t]; router.openThread = nil }
            }
            // "Send message" on a number inside a bubble: its conversation, or a new one.
            .onChangeCompat(of: router.composeTo) { _ in takeComposeRequest() }
            // A notification tapped or "Message" in Phone, while this screen is away, sets the thread before we exist.
            .onAppear {
                if let t = router.openThread { path = [t]; router.openThread = nil }
                takeComposeRequest()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-YMDemoCompose") { compose = ComposeRequest() }   // keyboard screenshots
                if ProcessInfo.processInfo.arguments.contains("-YMDemoSelect") {   // selection screenshots
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { startSelecting(); selection = [2, 3] }
                }
                #endif
            }
        }
    }

    /// Beside the search field at the bottom on iOS 26 and later, at the top before.
    @ToolbarContentBuilder private var composeItems: some ToolbarContent {
        if #available(iOS 26, *) {
            if !selecting {
                DefaultToolbarItem(kind: .search, placement: .bottomBar)
                ToolbarSpacer(.fixed, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { composeButton }
            }
        } else {
            ToolbarItem(placement: .navigationBarTrailing) { if !selecting { composeButton } }
        }
    }

    private var composeButton: some View {
        Button { hideKeyboard(); compose = ComposeRequest() } label: { Image(systemName: "square.and.pencil") }
            .disabled(!model.linkState.isConnected)
            .tint(.primary)
            .accessibilityIdentifier("messages.compose")
    }

    private func takeComposeRequest() {
        guard let n = router.composeTo else { return }
        router.composeTo = nil
        if let t = model.thread(for: n) { path = [t] } else { path = []; compose = ComposeRequest(to: n) }
    }

    private var searchHits: [Sms] {
        let q = search.lowercased()
        _ = q
        return model.data.sms.filter { SearchText.matches(search, names: [$0.body, model.name(for: $0.addr) ?? ""], numbers: [$0.addr]) }
            .sorted { $0.date > $1.date }.prefix(200).map { $0 }
    }
}

struct ConversationRow: View {
    @Environment(\.appModel) private var model
    let conversation: Conversation
    /// Messages puts the chevron after the date, not centred on the row where a NavigationLink draws it.
    var chevron = false

    /// The link's own chevron can be hidden from iOS 17; before that it stays and the row draws none.
    static var drawsChevron: Bool { if #available(iOS 17, *) { true } else { false } }

    var body: some View { WithPerceptionTracking { bodyContent } }

    // Sizes as measured on Messages: 11pt dot, 45pt photo, text and separator from 83pt.
    @ViewBuilder private var bodyContent: some View {
        HStack(spacing: 0) {
            Circle().fill(conversation.unread > 0 ? Color.blue : Color.clear).frame(width: 11, height: 11)
            Avatar(name: model.displayName(conversation.address), photo: model.photo(for: conversation.address), size: 45)
                .padding(.leading, 8).padding(.trailing, 12)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.displayName(conversation.address)).font(.body.weight(.semibold)).lineLimit(1)
                    if model.isMuted(conversation.thread) {
                        Image(systemName: "moon.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Alerts hidden"))
                    }
                    if model.isBlocked(conversation.address) {
                        Image(systemName: "hand.raised.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Blocked"))
                    }
                    Spacer(minLength: 8)
                    HStack(alignment: .firstTextBaseline, spacing: 13) {
                        Text(shortTime(conversation.last.date)).font(.subheadline).foregroundStyle(.secondary)
                        if chevron {
                            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                    }
                }
                Text(MessageText.plain(conversation.last.body)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 76 }
    }
}

struct ThreadView: View {
    @Environment(\.appModel) private var model
    let thread: Int64
    @State private var sub: Int?
    /// The conversation's details, zooming out of the picture and name as in Messages.
    @State private var showingInfo = false
    @Namespace private var infoZoom
    /// Selecting messages (to delete, copy or forward several).
    @State private var selecting = false
    @State private var picked: Set<Int64> = []
    /// How many of the newest messages are drawn ([ThreadWindow]); "Show earlier messages" adds more.
    @State private var shownCount = ThreadWindow.firstPage
    @State private var confirmDeletePicked = false
    @State private var selectingText: Sms?
    @State private var forwarding: ForwardDraft?
    @FocusState private var focused: Bool

    private var address: String { model.messages(thread: thread).last?.addr ?? "" }

    /// The id of the transcript's end, below the last bubble and its status line.
    static let endID = "thread.end"
    /// Changes when the transcript's end changes: a text added or removed, the newest one replaced (a sent text's
    /// placeholder by the Android phone's row) or its state changing (sending, sent, not delivered).
    static func tailKey(_ messages: [Sms]) -> String {
        guard let last = messages.last else { return "0" }
        return "\(messages.count)-\(last.id)-\(last.box)"
    }

    /// One row of the transcript: the message plus what Messages derives from its neighbours.
    private struct Row: Identifiable {
        let message: Sms
        let header: String?      // centred day/time line above the bubble
        let tail: Bool           // last bubble of a run from the same side
        let status: String?      // under the newest outgoing bubble
        let failed: Bool
        var id: Int64 { message.id }
    }

    private func rows(_ msgs: [Sms]) -> [Row] {
        var out: [Row] = []
        let lastMine = msgs.last(where: { !$0.incoming })?.id
        for (i, m) in msgs.enumerated() {
            let prev = i > 0 ? msgs[i - 1] : nil
            let next = i + 1 < msgs.count ? msgs[i + 1] : nil
            let gap: Int64 = 15 * 60_000
            // With two SIMs the line above a run says which SIM it is on, and a change of SIM starts a new run.
            let sim = model.simName(m.sub)
            let simChanged = sim != nil && prev != nil && prev!.sub != m.sub
            let header = (prev == nil || m.date - prev!.date > gap || simChanged)
                ? transcriptTime(m.date) + (sim.map { " · \($0)" } ?? "") : nil
            let tail = next == nil || next!.incoming != m.incoming || next!.date - m.date > gap
            var status: String?
            if m.box == 5 { status = String(localized: "Not Delivered") }
            else if m.box == 4 || m.box == 6 { status = String(localized: "Sending…") }
            else if m.id == lastMine && !m.incoming { status = String(localized: "Sent as Text Message") }
            out.append(Row(message: m, header: header, tail: tail, status: status, failed: m.box == 5))
        }
        return out
    }

    private func startSelecting(_ id: Int64) {
        hideKeyboard()
        picked = [id]
        withAnimation { selecting = true }
    }

    private func finishSelecting() {
        picked = []
        withAnimation { selecting = false }
    }

    private func forward(_ messages: [Sms]) {
        hideKeyboard()
        forwarding = ForwardDraft(body: messages.joinedText)
        finishSelecting()
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let msgs = model.messages(thread: thread)
        // Reaction texts show on the message they quote, not as bubbles of their own.
        let reacted = ReactedThread(msgs)
        let name = model.displayName(address)
        // In the transcript's order, of the bubbles shown (reaction texts folded into one are not); a message deleted
        // meanwhile is no longer selected.
        let shown = reacted.messages
        let chosen = shown.filter { picked.contains($0.id) }
        let allChosen = !shown.isEmpty && chosen.count == shown.count
        ScrollViewReader { proxy in
            ScrollView {
                // A plain stack of the newest messages, not a LazyVStack: with bubbles of very different heights the
                // lazy stack's estimated height put the bottom far past the real end, and long threads opened on a
                // blank screen until scrolled up (owner, 2026-12-01; the UI test's thread measured 388 screens).
                let all = rows(reacted.messages)
                let window = ThreadWindow.visible(all.count, shown: shownCount)
                VStack(spacing: 0) {
                    if window.lowerBound > 0 {
                        Button {
                            let first = all[window.lowerBound].message.id
                            shownCount += ThreadWindow.page
                            DispatchQueue.main.async { proxy.scrollTo(first, anchor: .top) }
                        } label: {
                            Label("Show earlier messages", systemImage: "arrow.up.circle")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                        .padding(.vertical, 10)
                        .accessibilityIdentifier("thread.earlier")
                    }
                    ForEach(all[window]) { r in
                        if let h = r.header {
                            Text(h).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                                .padding(.top, 14).padding(.bottom, 6)
                        }
                        Bubble(message: r.message, tail: r.tail, reactions: reacted.reactions[r.message.id] ?? [],
                               reactionTexts: reacted.folded[r.message.id] ?? [],
                               onReact: { model.sendSms(to: address, body: $0, sub: sub) },
                               onSelectText: { hideKeyboard(); selectingText = r.message },
                               onForward: { forward([r.message]) },
                               onSelect: { startSelecting(r.message.id) })
                            .modifier(SelectableRow(id: r.message.id, selecting: selecting, picked: picked.contains(r.message.id), label: r.message.body) {
                                picked.formSymmetricDifference([r.message.id])
                            })
                            .padding(.bottom, r.tail ? 8 : 2)
                            .id(r.message.id)
                        if let st = r.status {
                            Text(st).font(.caption2.weight(r.failed ? .semibold : .regular))
                                .foregroundStyle(r.failed ? Color.red : Color.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.trailing, 6).padding(.top, -4).padding(.bottom, 8)
                        }
                    }
                    // The very end of the transcript, below the last status line ("Sending…", "Sent as Text Message"):
                    // scrolling to the last bubble left that line, and after a send the newest text, under the composer.
                    Color.clear.frame(height: 1).id(ThreadView.endID)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .accessibilityIdentifier("thread.transcript")
            .bottomAnchoredCompat(proxy, last: reacted.messages.isEmpty ? nil : ThreadView.endID)
            .scrollDismissesKeyboard(.interactively)
            // A new text, a sent text taking its place from the Android phone (same count, new id) or its status changing:
            // to the end, after the layout has the new rows.
            .onChangeCompat(of: ThreadView.tailKey(reacted.messages)) { _ in
                DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(ThreadView.endID, anchor: .bottom) } }
            }
            // The keyboard coming up (the composer focused) shortens the transcript: keep its end in view, as Messages does.
            .onChangeCompat(of: focused) { on in
                guard on else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { withAnimation { proxy.scrollTo(ThreadView.endID, anchor: .bottom) } }
            }
            .onChangeCompat(of: msgs.count) { _ in
                if model.appActive { model.markRead(thread: thread) }
                // A text from the other side on another SIM: the reply goes out on that one (see TextSim).
                let preferred = model.preferredSim(for: address)
                if preferred != sub { sub = preferred }
            }
        }
        // The name in a glass capsule under the picture, as in Messages; it opens the conversation's actions.
        .safeAreaInset(edge: .top, spacing: 0) {
            if !selecting { nameCapsule }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar(chosen) } else {
                ThreadComposer(address: address, focused: $focused,
                               sub: Binding(get: { sub }, set: { sub = $0; model.setPreferredSim($0, for: address) }))
            }
        }
        .navigationBarBackButtonHidden(selecting)
        // Like Messages: no tab bar inside a conversation (it sat under the composer and the keyboard).
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if selecting {
                    Button(allChosen ? LocalizedStringKey("Deselect All") : LocalizedStringKey("Select All")) {
                        picked = allChosen ? [] : Set(shown.map(\.id))
                    }
                }
            }
            ToolbarItem(placement: .principal) {
                if selecting {
                    Text("\(chosen.count) Selected").font(.headline)
                        .accessibilityIdentifier("thread.selectedCount")
                } else {
                    Button { openInfo() } label: { Avatar(name: name, photo: model.photo(for: address), size: 64) }
                        .buttonStyle(.plain).offset(y: 10)
                        .disabled(address.isEmpty)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(name))
                    .accessibilityIdentifier("thread.title")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if selecting {
                    Button { finishSelecting() } label: { Text("Done").fontWeight(.semibold) }
                        .accessibilityIdentifier("thread.done")

                }
            }
        }
        .confirmationDialog("\(chosen.count) Selected", isPresented: $confirmDeletePicked, titleVisibility: .visible) {
            Button(chosen.count == 1 ? LocalizedStringKey("Delete Message") : LocalizedStringKey("Delete \(chosen.count) Messages"),
                   role: .destructive) {
                // The reactions on a deleted message go with it (they would come back as texts of their own).
                model.deleteMessages(chosen.flatMap { [$0.id] + (reacted.folded[$0.id] ?? []) })
                finishSelecting()
            }
        } message: {
            Text(chosen.count == 1 ? LocalizedStringKey("This message will be deleted from your Android phone and all your devices.")
                 : LocalizedStringKey("These messages will be deleted from your Android phone and all your devices."))
        }
        .sheet(item: $selectingText) { SelectTextView(text: $0.body) }
        .sheet(item: $forwarding) { draft in
            ComposeView(initialBody: draft.body) { sentTo in
                forwarding = nil
                if let sentTo { Router.shared.open(thread: sentTo) }
            }
            .environment(\.appModel, AppModel.shared).environment(\.router, Router.shared)
        }
        .navigationDestination(isPresented: $showingInfo) {
            ConversationInfoView(thread: thread, address: address).zoomTransition(ThreadView.infoID, in: infoZoom)
        }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-YMDemoFocus") {   // keyboard screenshots
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { focused = true }
            }
            #endif
            #if DEBUG
            let demo = ProcessInfo.processInfo.arguments
            if demo.contains("-YMDemoSelectMessages") || demo.contains("-YMDemoSelectText") {   // screenshots
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    let shown = model.messages(thread: thread)
                    if demo.contains("-YMDemoSelectText") { selectingText = shown.last }
                    else if let first = shown.first { startSelecting(first.id); picked.formUnion(shown.suffix(2).map(\.id)) }
                }
            }
            #endif
            model.openThread = thread
            model.markRead(thread: thread)
            sub = model.preferredSim(for: address)
        }
        .onDisappear {
            // The view that replaced this one (the real thread after a first text) may already have set its own.
            if model.openThread == thread { model.openThread = nil }
        }
    }

    private func selectionBar(_ chosen: [Sms]) -> some View {
        HStack {
            Button(role: .destructive) { confirmDeletePicked = true } label: { Label("Delete", systemImage: "trash") }
                // Texts on the Android phone can only be deleted while it is linked.
                .disabled(chosen.isEmpty || (!model.linkState.isConnected && chosen.contains { $0.id > 0 }))
                .accessibilityIdentifier("thread.selection.delete")
            Spacer()
            Button {
                UIPasteboard.general.string = chosen.joinedText
                model.flash(String(localized: "Copied"))
                finishSelecting()
            } label: { Label("Copy", systemImage: "doc.on.doc") }
                .disabled(chosen.isEmpty)
                .accessibilityIdentifier("thread.selection.copy")
            Spacer()
            Button { forward(chosen) } label: { Label("Forward", systemImage: "arrowshape.turn.up.right") }
                .disabled(chosen.isEmpty)
                .accessibilityIdentifier("thread.selection.forward")
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .padding(.horizontal, 28).padding(.vertical, 12)
        .capsuleGlass()
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

}

/// "Today 13:20" / "Yesterday 09:05" / "Mon 13:20" / "12 Nov 2026 at 13:20", as Messages writes it.
func transcriptTime(_ ms: Int64) -> String {
    let d = Date(millis: ms)
    let cal = Calendar.current
    let time = d.formatted(date: .omitted, time: .shortened)
    if cal.isDateInToday(d) { return String(localized: "Today") + " " + time }
    if cal.isDateInYesterday(d) { return String(localized: "Yesterday") + " " + time }
    if let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: .now)).day, days < 7 {
        return d.formatted(.dateTime.weekday(.abbreviated)) + " " + time
    }
    return d.formatted(.dateTime.day().month(.abbreviated).year()) + " " + time
}

/// Message bubble outline: a rounded rectangle, with the small tail Messages draws on the last bubble of a run.
struct BubbleShape: Shape {
    var mine: Bool
    var tail: Bool

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = min(18, rect.height / 2)
        var p = Path(roundedRect: rect, cornerRadius: r, style: .continuous)
        if tail {
            // Drawn for the trailing (outgoing) side, then mirrored for incoming bubbles.
            var t = Path()
            let x = rect.maxX, y = rect.maxY
            t.move(to: CGPoint(x: x - r, y: y))
            t.addLine(to: CGPoint(x: x - 4, y: y))
            t.addQuadCurve(to: CGPoint(x: x + 6, y: y), control: CGPoint(x: x + 1, y: y + 0.5))
            t.addQuadCurve(to: CGPoint(x: x, y: y - 9), control: CGPoint(x: x + 0.5, y: y - 2))
            t.addLine(to: CGPoint(x: x, y: y - r))
            t.closeSubpath()
            if !mine {
                t = t.applying(CGAffineTransform(translationX: rect.minX + rect.maxX, y: 0).scaledBy(x: -1, y: 1))
            }
            if #available(iOS 17, *) { p = p.union(t) } else { p = Path(p.cgPath.union(t.cgPath)) }   // not addPath: opposite winding would punch a notch where the two overlap
        }
        return p
    }
}

struct Bubble: View {
    @Environment(\.layoutDirection) private var direction
    @Environment(\.appModel) private var model
    let message: Sms
    var tail = true
    var reactions: [ReactionMark] = []
    /// The ids of the reaction texts shown as `reactions`: deleted with this message.
    var reactionTexts: [Int64] = []
    /// Sends a reaction text to the other side.
    var onReact: (String) -> Void = { _ in }
    var onSelectText: () -> Void = {}
    var onForward: () -> Void = {}
    var onSelect: () -> Void = {}
    @State private var phone: String?
    @State private var confirmDelete = false
    @State private var reactionBar = false
    @State private var pendingReaction: PendingReaction?

    /// A reaction chosen and waiting for the user's go-ahead: it goes out as a text, which the carrier charges.
    private struct PendingReaction {
        let text: String
        let preview: String
    }

    /// Only texts that reached or left the Android phone can be quoted.
    private var canReact: Bool { (message.box == 1 || message.box == 2) && !message.addr.isEmpty && !quotable.isEmpty }
    private var quotable: String { message.body.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func choose(_ tapback: Tapback) {
        // Choosing your current reaction again takes it back, as in Messages.
        let removing = reactions.contains { $0.mine && $0.emoji == tapback.emoji }
        let short = quotable.count > 40 ? String(quotable.prefix(40)) + "…" : quotable
        pendingReaction = PendingReaction(text: tapback.text(on: quotable, removing: removing),
                                          // An isolate, so the English wording reads as one piece inside the Persian sentence.
                                          preview: "\u{2068}" + tapback.text(on: short, removing: removing) + "\u{2069}")
        withAnimation { reactionBar = false }
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let mine = !message.incoming
        // The shape is drawn in left-to-right coordinates; in right-to-left layouts the sides swap.
        let onRight = (direction == .leftToRight) == mine
        let rich = RichTextCache.shared.entry(for: message, mine: mine)
        VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            if reactionBar {
                ReactionBar(current: reactions.first { $0.mine }?.emoji, pick: choose)
                    .transition(.scale.combined(with: .opacity))
            }
            HStack(spacing: 0) {
                if mine { Spacer(minLength: 60) }
                Text(rich.text)
                    // The text's own direction (Persian / English) decides its alignment, whatever the app language.
                    .environment(\.layoutDirection, rich.parsed.rightToLeft ? .rightToLeft : .leftToRight)
                    .multilineTextAlignment(.leading)
                    .tint(mine ? .white : Color("AccentColor"))
                    .padding(.horizontal, 13).padding(.vertical, 8)
                    .foregroundStyle(mine ? .white : .primary)
                    .background(mine ? Color.green : Color(.systemGray5), in: BubbleShape(mine: onRight, tail: tail))
                    .contentShape(.contextMenuPreview, BubbleShape(mine: onRight, tail: false))
                    .environment(\.openURL, OpenURLAction { url in handle(url) })
                    // Double tap, as in Messages; simultaneous so links in the bubble keep working.
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        if canReact { hideKeyboard(); withAnimation { reactionBar.toggle() } }
                    })
                    .contextMenu { menu(rich.parsed) }
                    .accessibilityIdentifier("bubble.\(message.id)")
                    .overlay(alignment: mine ? .topLeading : .topTrailing) {
                        if !reactions.isEmpty {
                            ReactionBadge(reactions: reactions).offset(x: mine ? -10 : 10, y: -14)
                        }
                    }
                if message.box == 5 {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).padding(.leading, 6)
                }
                if !mine { Spacer(minLength: 60) }
            }
            // One-time code: a one-tap copy button under the bubble, as Messages does.
            if message.incoming, let code = rich.parsed.code {
                Button { copy(code) } label: {
                    Label("Copy code \(code)", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.leading, 8)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, reactions.isEmpty ? 0 : 14)
        .confirmationDialog("Send as a text message?",
                            isPresented: Binding(get: { pendingReaction != nil }, set: { if !$0 { pendingReaction = nil } }),
                            titleVisibility: .visible) {
            if let p = pendingReaction {
                Button("Send") { onReact(p.text) }
            }
        } message: {
            if let p = pendingReaction {
                Text("SMS has no reactions, so this sends the text \(p.preview). It takes about \(SmsLength.parts(p.text)) SMS.")
            }
        }
        #if DEBUG
        .onAppear {   // screenshots
            let args = ProcessInfo.processInfo.arguments
            guard message.body == "We booked the table for 7:30" else { return }
            if args.contains("-YMDemoReactionBar") { reactionBar = true }
            if args.contains("-YMDemoReactionConfirm") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { choose(.love) }
            }
        }
        #endif
        .confirmationDialog("Delete Message", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Message", role: .destructive) { model.deleteMessages([message.id] + reactionTexts) }
        } message: {
            Text("This message will be deleted from your Android phone and all your devices.")
        }
        .confirmationDialog(phone ?? "", isPresented: Binding(get: { phone != nil }, set: { if !$0 { phone = nil } }),
                            titleVisibility: .visible) {
            if let n = phone {
                Button("Call \(n)") { model.call(n, rememberedFor: message.addr) }
                Button("Send message") { Router.shared.compose(to: n) }
                Button("Copy") { UIPasteboard.general.string = n; model.flash(String(localized: "Copied")) }
            }
        }
    }

    private func copy(_ code: String) {
        UIPasteboard.general.string = code
        model.flash(String(localized: "Code \(code) copied"))
    }

    private func handle(_ url: URL) -> OpenURLAction.Result {
        switch RichTextAction(url) {
        case .copyCode(let c): copy(c); return .handled
        case .phone(let n): hideKeyboard(); phone = n; return .handled
        case .system(let u): return .systemAction(u)
        }
    }

    @ViewBuilder private func menu(_ p: ParsedMessage) -> some View {
        Button { UIPasteboard.general.string = message.body } label: { Label("Copy", systemImage: "doc.on.doc") }
            .onAppear { hideKeyboard() }
        if canReact {
            Button { withAnimation { reactionBar = true } } label: { Label("React", systemImage: "face.smiling") }
        }
        Button(action: onSelectText) { Label("Select Text", systemImage: "character.cursor.ibeam") }
        Button(action: onForward) { Label("Forward", systemImage: "arrowshape.turn.up.right") }
        Button(action: onSelect) { Label("Select", systemImage: "checkmark.circle") }
        ForEach(Array(p.entities.enumerated()), id: \.offset) { _, e in
            switch e.kind {
            case .code(let c):
                Button { copy(c) } label: { Label("Copy code \(c)", systemImage: "number") }
            case .link(let url):
                Button { UIPasteboard.general.url = url } label: { Label("Copy link", systemImage: "link") }
                ShareLink(item: url) { Label("Share link", systemImage: "square.and.arrow.up") }
            case .phone(let n):
                Button { model.call(n, rememberedFor: message.addr) } label: { Label("Call \(n)", systemImage: "phone") }
                Button { UIPasteboard.general.string = n } label: { Label("Copy \(n)", systemImage: "doc.on.doc") }
            case .email(let a):
                Button { UIPasteboard.general.string = a } label: { Label("Copy \(a)", systemImage: "envelope") }
            case .address:
                EmptyView()
            }
        }
        Divider()
        Button(role: .destructive) { hideKeyboard(); confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
        Text(Date(millis: message.date).formatted(date: .abbreviated, time: .shortened))
    }
}

/// A transcript row while messages are being selected: a check circle at its start; a tap anywhere on it toggles.
private struct SelectableRow: ViewModifier {
    let id: Int64
    let selecting: Bool
    let picked: Bool
    let label: String
    let toggle: () -> Void

    func body(content: Content) -> some View {
        HStack(spacing: 8) {
            if selecting {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(picked ? Color("AccentColor") : Color.secondary)
            }
            content.allowsHitTesting(!selecting)
        }
        .overlay {
            if selecting {
                Button(action: toggle) { Color.clear.contentShape(Rectangle()) }
                    .accessibilityLabel(Text(verbatim: label))
                    .accessibilityIdentifier("pick.\(id)")
                    .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
    }
}

/// "Select Text" on a bubble: the message in a read-only text view, where the system's selection handles choose any
/// part to copy. (SwiftUI's `textSelection` only takes the whole text on the older iOS versions the app supports.)
struct SelectTextView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                SelectableText(text: text)
                Text("Hold a word, then drag the handles to choose part of the text.")
                    .font(.footnote).foregroundStyle(.secondary).padding([.horizontal, .bottom])
            }
            .navigationTitle("Select Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct SelectableText: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard view.text != text else { return }   // setting it again would drop the selection
        let paragraph = NSMutableParagraphStyle()
        // The text's own direction (Persian / English), as in its bubble.
        paragraph.baseWritingDirection = MessageText.parse(text).rightToLeft ? .rightToLeft : .leftToRight
        view.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label, .paragraphStyle: paragraph])
    }
}

/// Text on its way into a new message.
private struct ForwardDraft: Identifiable {
    let id = UUID()
    let body: String
}

extension Array where Element == Sms {
    /// Several messages as one text (Copy and Forward of a selection), one after the other.
    var joinedText: String { map(\.body).joined(separator: "\n") }
}

/// The six Tapback reactions, above a bubble.
private struct ReactionBar: View {
    let current: String?
    let pick: (Tapback) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Tapback.allCases, id: \.self) { t in
                Button { pick(t) } label: {
                    Text(verbatim: t.emoji).font(.title2).frame(width: 42, height: 40)
                        .background(current == t.emoji ? Color("AccentColor").opacity(0.35) : Color.clear, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(current == t.emoji ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }
}

/// The reactions on a bubble, at its top corner; dimmed while their text is being sent.
private struct ReactionBadge: View {
    let reactions: [ReactionMark]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(reactions.enumerated()), id: \.offset) { _, r in
                Text(verbatim: r.emoji).font(.footnote).opacity(r.sending ? 0.5 : 1)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(Color(.systemGray4), in: Capsule())
        .overlay(Capsule().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Reactions: \(reactions.map(\.emoji).joined(separator: " "))"))
    }
}

struct ComposeView: View {
    @Environment(\.appModel) private var model
    var initialTo = ""
    var initialBody = ""
    let done: (Int64?) -> Void
    /// The typed name or number, or, once a contact is chosen (or the screen was opened for one), the number sent to.
    @State private var to: String
    /// The chosen contact's name, shown as a chip in place of the field; nil while the field is being typed in.
    @State private var chosenName: String?
    @State private var text = ""
    @State private var sub: Int?
    /// The SIM button was used here: the number typed afterwards no longer changes the SIM.
    @State private var simPicked = false
    private enum Field { case to, message }
    @FocusState private var field: Field?

    init(initialTo: String = "", initialBody: String = "", done: @escaping (Int64?) -> Void) {
        self.initialTo = initialTo; self.initialBody = initialBody; self.done = done
        _to = State(initialValue: initialTo)
        _chosenName = State(initialValue: initialTo.isEmpty ? nil : AppModel.shared.name(for: initialTo))
        _text = State(initialValue: initialBody)
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        NavigationStack {
            VStack(spacing: 0) {
                recipientLine
                Divider()
                suggestionList
            }
            .safeAreaInset(edge: .bottom) {
                MessageInputBar(sub: Binding(get: { sub }, set: { sub = $0; simPicked = true }),
                                canSend: canSend, sendIdentifier: "compose.send", send: send) {
                    TextField("Text Message · SMS", text: $text, axis: .vertical)
                        .lineLimit(1...6).focused($field, equals: .message)
                        .accessibilityIdentifier("compose.body")
                }
            }
            // The number of an existing conversation starts on that conversation's SIM, any other on Link › SIM for texts.
            .onChangeCompat(of: to) { n in if !simPicked { sub = model.preferredSim(for: n) } }
            .navigationTitle("New message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil) } }
            }
            .onAppear {
                sub = model.preferredSim(for: to)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { field = to.isEmpty ? .to : .message }
            }
        }
    }

    private var canSend: Bool { !to.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Name or number (suggestions search both); Return moves on to the message.
    private var recipientLine: some View {
        HStack(spacing: 6) {
            Text("To:").foregroundStyle(.secondary)
            if let chosenName { recipientChip(chosenName) } else { recipientField }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func recipientChip(_ name: String) -> some View {
        Button { chosenName = nil; to = ""; field = .to } label: {
            Text(name).foregroundStyle(.blue).padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.blue.opacity(0.14), in: Capsule())
        }
        .accessibilityIdentifier("compose.recipient")
        .accessibilityHint(Text("Change recipient"))
    }

    private var recipientField: some View {
        HStack(spacing: 6) {
            TextField("", text: $to).keyboardType(.namePhonePad).textContentType(.telephoneNumber)
                .autocorrectionDisabled().focused($field, equals: .to)
                .accessibilityLabel(Text("To"))
                .accessibilityIdentifier("compose.to")
                .submitLabel(.next).onSubmit { field = .message }
        }
    }

    private var suggestionList: some View {
        List(field == .to && !to.isEmpty ? suggestions : [], id: \.1) { name, number in
            Button { to = number; chosenName = name; field = .message } label: {
                HStack(spacing: 12) {
                    Avatar(name: name, photo: model.photo(for: number), size: 36)
                    VStack(alignment: .leading) { Text(name); Text(model.formatted(number)).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("compose.suggestion.\(number)")
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
    }

    private func send() {
        model.sendSms(to: to, body: text, sub: sub)
        // The conversation keeps the SIM this first text used, as one chosen in the conversation does.
        if simPicked { model.setPreferredSim(sub, for: to) }
        done(model.thread(for: to))
    }

    private var suggestions: [(String, String)] {
        let q = to.lowercased()
        var out: [(String, String)] = []
        for c in model.contactBook where c.name.lowercased().contains(q) || c.phones.contains(where: { $0.n.contains(q) }) {
            for p in c.phones { out.append((c.name, p.n)) }
            if out.count > 6 { break }
        }
        return out
    }
}

/// Which messages of a conversation are drawn: the newest [firstPage], and [page] more per "Show earlier messages".
/// The first page is small because it is drawn before the conversation slides in: 150 bubbles held it up for 0.7 s.
enum ThreadWindow {
    static let firstPage = 30
    static let page = 100
    /// The range of rows (oldest first) to draw out of [count], given how many are [shown].
    static func visible(_ count: Int, shown: Int) -> Range<Int> { max(0, count - shown)..<count }
}

/// The conversation's text field and Send button, with the typed text as its own state: typed into the conversation
/// view itself, every keystroke rebuilt and measured up to 150 bubbles, and the transcript jittered while typing (#78).
/// The draft is kept per address while the field is away (another screen, selecting) and restored when it comes back.
struct ThreadComposer: View {
    @Environment(\.appModel) private var model
    let address: String
    var focused: FocusState<Bool>.Binding
    @Binding var sub: Int?
    @State private var text = ""

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.linkState.isConnected && !address.isEmpty
    }

    var body: some View { WithPerceptionTracking { bodyContent } }

    private var bodyContent: some View {
        MessageInputBar(sub: $sub, canSend: canSend, sendIdentifier: "thread.send", send: {
            model.sendSms(to: address, body: text, sub: sub)
            text = ""
        }) {
            TextField("Text Message · SMS", text: $text, axis: .vertical)
                .lineLimit(1...6)
                .focused(focused)
                .accessibilityIdentifier("thread.composer")
        }
        .onAppear { text = model.draft(for: address) }
        .onDisappear { model.setDraft(text, for: address) }
    }
}

/// The bar under a conversation and under a new message: SIM, the text field and the round Send button.
struct MessageInputBar<Field: View>: View {
    @Binding var sub: Int?
    let canSend: Bool
    let sendIdentifier: String
    let send: () -> Void
    @ViewBuilder let field: () -> Field

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            SimPicker(sub: $sub, compact: true)   // as tall as a one-line field: bottom-aligned, it stays centred on it
            HStack(alignment: .bottom, spacing: 4) {
                field().padding(.leading, 12).padding(.vertical, 7)
                Button(action: send) {
                    if canSend {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 28))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, Color.green)
                    } else {
                        Image(systemName: "waveform").font(.system(size: 18)).foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                    }
                }
                .disabled(!canSend)
                .padding(.trailing, 3).padding(.bottom, 3)
                .accessibilityLabel(Text("Send"))
                .accessibilityIdentifier(sendIdentifier)
            }
            .padding(.vertical, 3)
            .fieldGlass()
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

extension ThreadView {
    static let infoID = "thread.info"

    /// The name under the picture in a glass capsule, as in Messages; it opens the conversation's details.
    var nameCapsule: some View {
        Button { openInfo() } label: {
            HStack(spacing: 4) {
                Text(model.displayName(address)).font(.headline).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .capsuleGlass()
        }
        .buttonStyle(.plain)
        .zoomSource(ThreadView.infoID, in: infoZoom)
        .disabled(address.isEmpty)
        .padding(.top, 8).padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("thread.menu")
    }

    func openInfo() {
        focused = false
        showingInfo = true
    }
}

extension View {
    /// A glass capsule on iOS 26 and later, a material one before.
    @ViewBuilder func capsuleGlass() -> some View {
        if #available(iOS 26, *) { glassEffect(.regular.interactive(), in: Capsule()) } else { background(.thinMaterial, in: Capsule()) }
    }
}

private extension View {
    /// The text field of Messages: a glass rounded box on iOS 26 and later, an outlined one before.
    @ViewBuilder func fieldGlass() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color(.separator), lineWidth: 1))
        }
    }
}


/// One "new message" sheet. Each request is its own identity, so the number it carries reaches the sheet.
struct ComposeRequest: Identifiable {
    let id = UUID()
    var to = ""
}
