import AppKit
import AVFoundation
import Contacts
import Observation
import YMCore

struct Conversation: Identifiable, Equatable {
    let id: Int64
    let address: String
    let last: Sms
    let unread: Int
}

/// Each arrival has its own id, so an older bubble's timer cannot hide a newer one.
struct TextBubble: Equatable {
    let id: Int64
    let text: String
}

/// The Mac client's state: what the Android phone sent, the calls going on, and the commands back to it.
@MainActor @Observable
final class MacModel {
    static let shared = MacModel()

    private(set) var data = Snapshot()
    /// The Android phone's contacts merged with this Mac's; the Mac's names and pictures win.
    private(set) var contacts: [Contact] = []
    private(set) var conversations: [Conversation] = []
    private(set) var calls: [String: CallInfo] = [:]
    private(set) var linkState = YMLink.State.unpaired
    private(set) var paired = false
    private(set) var muted = false
    var lastError: String?
    /// What a right-click menu asked for; the main window shows it.
    var confirming: MenuConfirmation?
    var savingNumber: String?
    var destination: Destination?
    /// The start of a text that just arrived, by number key: shown for a moment on that favourite.
    private(set) var textBubbles: [String: TextBubble] = [:]
    private(set) var ussdLines: [MacUssdLine] = []
    private(set) var ussdPending = false
    private(set) var ussdSessionOpen = false
    var openThread: Int64? { didSet { markOpenThreadRead() } }

    @ObservationIgnored private let link: YMLink
    @ObservationIgnored private let store: SnapshotStore
    @ObservationIgnored private let journal: LinkJournal
    @ObservationIgnored private let audio = MacAudio()
    @ObservationIgnored private var macContacts: [ImportContact] = []
    @ObservationIgnored private var contactsObserver: NSObjectProtocol?
    @ObservationIgnored private var contactsByNumber: [String: Contact] = [:]
    @ObservationIgnored private var pendingSms: [Int: Int64] = [:]
    @ObservationIgnored private var incomingContacts: [Contact] = []
    @ObservationIgnored private var contactsPageStart = true
    @ObservationIgnored private var incomingIds = SyncIds(sms: [], calls: [])
    @ObservationIgnored private var linkLost: DispatchWorkItem?
    @ObservationIgnored private var ussdTimeout: DispatchWorkItem?

    static let isDemo = ProcessInfo.processInfo.arguments.contains("-Demo")
    private static let recentWindow: TimeInterval = 10 * 60
    private static let dialTimeout: TimeInterval = 15
    private static let bubbleTime: TimeInterval = 6
    private static let bubbleCharacters = 40
    /// Longer than the phone's own wait for the carrier (30 s), so its reason arrives first.
    private static let ussdPatience: TimeInterval = 40
    private static let linkLossGrace: TimeInterval = 10
    private static let cloudPatience = Duration.seconds(45)

    private init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ymessage")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        store = SnapshotStore(url: folder.appendingPathComponent("data.json"))
        let journal = LinkJournal(url: folder.appendingPathComponent("link-log.txt"))
        self.journal = journal
        link = YMLink(store: Self.isDemo ? MemoryIdentityStore() : KeychainIdentityStore(), restoreID: nil)
        link.log = { journal.add($0) }
        audio.log = { journal.add($0) }
        audio.send = { [link] in link.sendAudio($0) }
    }

    func start() {
        if Self.isDemo { return loadDemo() }
        data = store.load()
        rebuildContactIndex()
        rebuildConversations()
        loadMacContacts()
        paired = link.isPaired
        link.delegate = self
        link.queue.async { [link] in
            let state = link.state
            DispatchQueue.main.async { self.linkChanged(state) }
        }
        if paired { askForPermissions() }
    }

    func saveNow() { if !Self.isDemo { store.saveNow(data) } }

    // MARK: Pairing

    func pair(_ text: String) -> Bool {
        guard let code = PairingCode.parse(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        link.pair(with: code)
        paired = true
        askForPermissions()
        return true
    }

    func unpair() {
        link.unpair()
        forgetPhone()
    }

    private func forgetPhone() {
        paired = false
        endAllCalls()
        store.wipe()
        data = Snapshot()
        openThread = nil
        rebuildContactIndex()
        rebuildConversations()
    }

    private func askForPermissions() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        MacNotifications.shared.requestPermission()
    }

    // MARK: People

    func name(for number: String) -> String { contact(for: number)?.name ?? Self.display(number) }
    func contact(for number: String) -> Contact? { contactsByNumber[PhoneNumber.matchKey(number)] }
    func simName(_ sub: Int?) -> String? { sims.count > 1 ? sims.first { $0.sub == sub }?.name : nil }
    var sims: [SimInfo] { data.lastStatus?.sims ?? [] }

    /// Numbers keep their left-to-right order inside Persian text.
    static func display(_ number: String) -> String { "\u{2066}\(PhoneFormat.format(number))\u{2069}" }

    func isBlocked(_ number: String) -> Bool {
        let key = PhoneNumber.matchKey(number)
        return data.lists?.blocked.contains { PhoneNumber.matchKey($0) == key } ?? false
    }

    private func rebuildContactIndex() {
        contacts = ContactBook.mergedPreferringMac(android: data.contacts, mac: macContacts)
        contactsByNumber = [:]
        for contact in contacts { for phone in contact.phones { contactsByNumber[PhoneNumber.matchKey(phone.n)] = contact } }
    }

    /// Reads this Mac's contacts, asking for access the first time, and follows their changes.
    private func loadMacContacts() {
        if contactsObserver == nil {
            contactsObserver = NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { _ in
                Task { @MainActor in MacModel.shared.loadMacContacts() }
            }
        }
        Task {
            do {
                guard try await CNContactStore().requestAccess(for: .contacts) else { return }
                let read = try await Task.detached { try ContactImport.readFromThisPhone() }.value
                guard read != macContacts else { return }
                macContacts = read
                rebuildContactIndex()
                journal.add("mac contacts: \(read.count), list: \(contacts.count)")
                syncContacts()
            } catch { journal.add("mac contacts not read: \(error.localizedDescription)") }
        }
    }

    /// Both directions of `ContactSync`, between this Mac and the Android phone; the iPhone plays no part.
    private func syncContacts() {
        guard !Self.isDemo, linkState.isConnected, data.contactsVersion != nil,
              CNContactStore.authorizationStatus(for: .contacts) == .authorized, !macContacts.isEmpty else { return }
        let plan = ContactSync.plan(android: data.contacts, local: macContacts, known: data.syncedNumbers)
        data.syncedNumbers = plan.known
        changed()
        for c in plan.toAndroid { link.send(MsgType.contactAdd, ContactAdd(name: c.name, phones: c.phones, emails: c.emails), expectReply: true) }
        for c in plan.toLocal { Task { await saveToMac(c) } }
        if !plan.toAndroid.isEmpty || !plan.toLocal.isEmpty { journal.add("contact sync: \(plan.toAndroid.count) to phone, \(plan.toLocal.count) to mac") }
    }

    /// An iPhone on the same iCloud account saves the same new contact at once: give its card time to arrive,
    /// so this Mac does not make a second one.
    private func saveToMac(_ c: Contact) async {
        try? await Task.sleep(for: Self.cloudPatience)
        let keys = Set(ContactSync.keys(c.phones))
        guard !macContacts.contains(where: { !keys.isDisjoint(with: ContactSync.keys($0.phones)) }) else { return }
        do { try await ContactImport.save(name: c.name, phones: c.phones, emails: c.emails, photo: c.photo) }
        catch { journal.add("mac contact not saved: \(error.localizedDescription)") }
    }

    // MARK: Messages

    var unreadTotal: Int { conversations.reduce(0) { $0 + $1.unread } }
    func messages(in thread: Int64) -> [Sms] { data.sms.filter { $0.thread == thread }.sorted { ($0.date, $0.id) < ($1.date, $1.id) } }

    /// The SIM the conversation last used, so a reply leaves on the number the other side knows.
    func replySim(_ thread: Int64) -> Int? { messages(in: thread).last { ($0.sub ?? -1) >= 0 }?.sub }

    func sendSms(to number: String, body: String, sub: Int?) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !number.isEmpty else { return }
        let key = PhoneNumber.matchKey(number)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let thread = conversations.first { PhoneNumber.matchKey($0.address) == key }?.id ?? -now
        let online = linkState.isConnected
        let draft = Sms(id: -now, thread: thread, addr: number, body: text, date: now, box: online ? SmsBox.sending : SmsBox.failed, read: true, sub: sub)
        data.sms.append(draft)
        openThread = thread
        changed()
        guard online else { return lastError = String(localized: "گوشی وصل نیست؛ پیام فرستاده نشد.") }
        pendingSms[link.send(MsgType.smsSend, SmsSend(to: number, body: text, sub: sub), expectReply: true)] = draft.id
    }

    func retry(_ message: Sms) {
        data.sms.removeAll { $0.id == message.id }
        sendSms(to: message.addr, body: message.body, sub: message.sub)
    }

    func markRead(thread: Int64) {
        guard let newest = data.sms.filter({ $0.thread == thread && $0.incoming }).map(\.id).max(),
              conversations.first(where: { $0.id == thread })?.unread ?? 0 > 0 else { return }
        data.readUpTo[thread] = newest
        link.send(MsgType.smsRead, SmsRead(thread: thread, upTo: newest))
        MacNotifications.shared.clear(thread: thread)
        changed()
    }

    func markOpenThreadRead() { if NSApp.isActive, let openThread { markRead(thread: openThread) } }

    private func changed() {
        rebuildConversations()
        if !Self.isDemo { store.save(data) }
    }

    private func rebuildConversations() {
        conversations = Dictionary(grouping: data.sms, by: \.thread).compactMap { thread, messages in
            guard let last = messages.max(by: { ($0.date, $0.id) < ($1.date, $1.id) }) else { return nil }
            let seen = data.readUpTo[thread] ?? 0
            return Conversation(id: thread, address: last.addr, last: last, unread: messages.count { $0.incoming && !$0.read && $0.id > seen })
        }.sorted { (isPinned($0.id) ? 1 : 0, $0.last.date) > (isPinned($1.id) ? 1 : 0, $1.last.date) }
        NSApp?.dockTile.badgeLabel = unreadTotal > 0 ? "\(unreadTotal)" : nil
    }

    private func merge(_ items: [Sms], notify: Bool) {
        var positions = Dictionary(data.sms.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var fresh: [Sms] = []
        for item in items {
            if let index = positions[item.id] { data.sms[index] = item; continue }
            positions[item.id] = data.sms.count
            data.sms.append(item)
            fresh.append(item)
        }
        dropConfirmedDrafts(items.filter { !$0.incoming })
        changed()
        if notify { announce(fresh) }
        markOpenThreadRead()
    }

    /// A sent text comes back from the phone under its real id: it replaces the local copy.
    private func dropConfirmedDrafts(_ sent: [Sms]) {
        guard !sent.isEmpty else { return }
        for draft in data.sms where draft.id < 0 {
            guard let real = sent.first(where: { Self.confirms($0, draft) }) else { continue }
            data.sms.removeAll { $0.id == draft.id }
            if openThread == draft.thread { openThread = real.thread }
        }
    }

    private static func confirms(_ real: Sms, _ draft: Sms) -> Bool {
        real.date >= draft.date - 120_000 && real.body == draft.body && PhoneNumber.matchKey(real.addr) == PhoneNumber.matchKey(draft.addr)
    }

    private func announce(_ messages: [Sms]) {
        let oldest = Int64(Date().addingTimeInterval(-Self.recentWindow).timeIntervalSince1970 * 1000)
        for sms in messages where sms.incoming && !sms.read && sms.date > oldest && !isBlocked(sms.addr) {
            let code = OTPExtractor.extract(sms.body)
            if let code { CodePanel.shared.show(code: code, from: name(for: sms.addr),
                sentAt: Date(timeIntervalSince1970: Double(sms.date) / 1000), id: "\(sms.id)") }
            let isOnScreen = NSApp.isActive && openThread == sms.thread
            if !isOnScreen { showBubble(sms) }
            if !isOnScreen && !hidesAlerts(sms.thread) { MacNotifications.shared.show(sms, from: name(for: sms.addr), code: code) }
        }
    }

    func bubble(for contact: Contact) -> String? {
        contact.phones.lazy.compactMap { self.textBubbles[PhoneNumber.matchKey($0.n)]?.text }.first
    }

    private func showBubble(_ sms: Sms) {
        let text = sms.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let key = PhoneNumber.matchKey(sms.addr)
        textBubbles[key] = TextBubble(id: sms.id, text: String(text.prefix(Self.bubbleCharacters)))
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.bubbleTime) {
            if self.textBubbles[key]?.id == sms.id { self.textBubbles[key] = nil }
        }
    }

    private func remove(ids: Set<Int64>, thread: Int64?) {
        data.sms.removeAll { ids.contains($0.id) || (thread != nil && $0.thread == thread) }
        changed()
    }

    /// Delete a whole conversation here and on the phone (which tells the other devices).
    func deleteConversation(_ thread: Int64) {
        if openThread == thread { openThread = nil }
        guard data.sms.contains(where: { $0.thread == thread && $0.id > 0 }) else { return remove(ids: [], thread: thread) }
        guard linkState.isConnected else { return lastError = String(localized: "گوشی وصل نیست؛ گفت‌وگو پاک نشد.") }
        link.send(MsgType.smsDelete, SmsDelete(thread: thread), expectReply: true)
        remove(ids: [], thread: thread)
    }

    func deleteMessage(_ id: Int64) {
        if id > 0 {
            guard linkState.isConnected else { return lastError = String(localized: "گوشی وصل نیست؛ پیام پاک نشد.") }
            link.send(MsgType.smsDelete, SmsDelete(ids: [id]), expectReply: true)
        }
        remove(ids: [id], thread: nil)
    }

    /// Opens the conversation with this number, or a new message to it.
    func write(to number: String) {
        let key = PhoneNumber.matchKey(number)
        guard let thread = conversations.first(where: { PhoneNumber.matchKey($0.address) == key })?.id else {
            return destination = Destination(place: .compose(number))
        }
        openThread = thread
        destination = Destination(place: .conversation)
    }

    /// Pins belong to this Mac, as the iPhone's belong to the iPhone.
    func isPinned(_ thread: Int64) -> Bool { data.pinned?.contains(thread) ?? false }
    func setPinned(_ thread: Int64, _ on: Bool) {
        data.pinned = (data.pinned ?? []).filter { $0 != thread } + (on ? [thread] : [])
        changed()
    }

    func hidesAlerts(_ thread: Int64) -> Bool { data.lists?.muted.contains(thread) ?? false }
    func setHidesAlerts(_ thread: Int64, _ on: Bool) {
        changeLists {
            $0.muted.removeAll { $0 == thread }
            if on { $0.muted.append(thread) }
        } telling: { [ListsSet(what: "mute", thread: thread, on: on)] }
    }

    func setBlocked(_ numbers: [String], _ on: Bool) {
        let keys = Set(numbers.map(PhoneNumber.matchKey))
        changeLists {
            $0.blocked.removeAll { keys.contains(PhoneNumber.matchKey($0)) }
            if on { $0.blocked += numbers }
        } telling: { numbers.map { ListsSet(what: "block", num: $0, on: on) } }
    }

    /// The phone keeps the lists and tells every device; the change shows here at once.
    private func changeLists(_ change: (inout BlockLists) -> Void, telling requests: () -> [ListsSet]) {
        guard linkState.isConnected else { return lastError = String(localized: "گوشی وصل نیست؛ تغییری ذخیره نشد.") }
        var lists = data.lists ?? BlockLists()
        change(&lists)
        data.lists = lists
        changed()
        for request in requests() { link.send(MsgType.listsSet, request, expectReply: true) }
    }

    /// Saved in this Mac's Contacts; `syncContacts` then takes it to the Android phone, now or once connected.
    func addContact(name: String, number: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            do { try await ContactImport.save(name: name, phones: [Phone(n: number)], emails: [], photo: nil) }
            catch { lastError = error.localizedDescription }
        }
    }

    /// Favourites are the phone's starred contacts, so a change goes to the phone and reaches the iPhone from there.
    /// A contact only this Mac has is added to the phone as a starred one; without the link it stays on this Mac.
    func setFavourite(_ contact: Contact, _ on: Bool) {
        guard let i = data.contacts.firstIndex(where: { $0.id == contact.id }) else {
            let addsToPhone = on && linkState.isConnected && !contact.phones.isEmpty
            if addsToPhone {
                link.send(MsgType.contactAdd, ContactAdd(name: contact.name, phones: contact.phones, emails: contact.emails, starred: true), expectReply: true)
            }
            MacFavourites.set(contact, on && !addsToPhone)
            return rebuildContactIndex()   // this Mac's own favourites are not observed: the new list redraws them
        }
        guard linkState.isConnected else { return lastError = String(localized: "گوشی وصل نیست؛ فیوریت‌ها تغییر نکرد.") }
        let ids = on ? [data.contacts[i].id] : ContactBook.starredCopies(of: data.contacts[i].id, in: data.contacts)
        for j in data.contacts.indices where ids.contains(data.contacts[j].id) { data.contacts[j].starred = on }
        MacFavourites.set(contact, false)
        rebuildContactIndex()
        changed()
        for id in ids { link.send(MsgType.contactStar, ContactStar(id: id, on: on), expectReply: true) }
    }

    // MARK: Calls

    /// The call the panel shows: a ringing one first, then the connected one. Calls on another device are left out.
    var panelCall: CallInfo? {
        let mine = calls.values.filter { !$0.isElsewhere }.sorted { $0.cid < $1.cid }
        return mine.first { $0.isRinging } ?? mine.first { $0.state == "active" } ?? mine.first
    }
    var callElsewhere: CallInfo? { calls.values.first { $0.isElsewhere } }

    func dial(_ typed: String, sub: Int? = nil) {
        let number = Self.dialable(typed)
        guard linkState.isConnected else { return lastError = String(localized: "گوشی وصل نیست؛ تماس گرفته نشد.") }
        if UssdCode.isValid(number) { return sendUssd(number, sub: sub) }
        audio.dialed()
        link.send(MsgType.callDial, CallDial(num: number, sub: sub), expectReply: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dialTimeout) { if self.calls.isEmpty { self.audio.stop() } }
    }

    /// Persian and Arabic digits as ASCII, without spaces and the invisible direction marks a pasted number carries.
    static func dialable(_ typed: String) -> String {
        typed.compactMap { $0.wholeNumberValue.map(String.init) ?? ("*#+".contains($0) ? String($0) : nil) }.joined()
    }

    /// A sender such as "BankMelli" has no number to call.
    static func canCall(_ address: String) -> Bool { !dialable(address).isEmpty && !address.contains(where: \.isLetter) }

    func deleteRecent(_ id: Int64) {
        guard linkState.isConnected else { return lastError = String(localized: "گوشی وصل نیست؛ تماس پاک نشد.") }
        link.send(MsgType.callsDelete, CallsDelete(ids: [id]), expectReply: true)
        data.recents.removeAll { $0.id == id }
        changed()
    }

    private func sendUssd(_ code: String, sub: Int?) {
        ussdLines = [MacUssdLine(fromMe: true, text: code)]
        ussdSessionOpen = false
        awaitUssd()
        link.send(MsgType.ussdSend, UssdSend(code: code, sub: sub), expectReply: true)
    }
    func replyUssd(_ typed: String) {
        let text = Self.dialable(typed)
        guard ussdSessionOpen, !text.isEmpty else { return }
        ussdLines.append(MacUssdLine(fromMe: true, text: text))
        awaitUssd()
        link.send(MsgType.ussdReply, UssdReply(text: text), expectReply: true)
    }
    func closeUssd() {
        if ussdSessionOpen && linkState.isConnected { link.send(MsgType.ussdCancel, Empty()) }
        ussdTimeout?.cancel()
        ussdLines = []; ussdPending = false; ussdSessionOpen = false
    }
    private func awaitUssd() {
        ussdPending = true
        ussdTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            self?.receivedUssd(UssdResult(ok: false, err: String(localized: "گوشی جواب نداد.")))
        }
        ussdTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.ussdPatience, execute: timeout)
        if Self.isDemo { demoUssd() }
    }
    fileprivate func receivedUssd(_ r: UssdResult) {
        ussdTimeout?.cancel()
        // The outcome only: never the code or the carrier's text.
        journal.add("ussd answer: ok=\(r.ok) menu=\(r.session == true) \(r.err ?? "")")
        guard !ussdLines.isEmpty else { return }
        ussdPending = false
        ussdLines.append(MacUssdLine(fromMe: false, text: r.ok ? (r.text ?? "") : (r.err ?? String(localized: "جوابی نیامد")), failed: !r.ok))
        ussdSessionOpen = r.ok && r.session == true
    }

    func answer(_ call: CallInfo) {
        Ringer.shared.stop()
        link.send(MsgType.callAnswer, CallRef(cid: call.cid))
    }
    func hangUp(_ call: CallInfo) {
        Ringer.shared.stop()
        link.send(call.isRinging ? MsgType.callReject : MsgType.callEnd, CallRef(cid: call.cid))
    }
    func take(_ call: CallInfo) { link.send(MsgType.callTake, CallRef(cid: call.cid)) }
    func sendDigit(_ digit: String, in call: CallInfo) { link.send(MsgType.callDtmf, CallDtmf(cid: call.cid, d: digit)) }

    func setMuted(_ on: Bool) {
        muted = on
        audio.setMuted(on)
        link.send(MsgType.callMute, CallMute(on: on))
    }

    private func update(_ call: CallInfo) {
        calls[call.cid] = call.isEnded ? nil : call
        if !call.isElsewhere { audio.callChanged(call) }
        callsChanged()
    }

    private func callsChanged() {
        let mine = calls.values.filter { !$0.isElsewhere }
        audio.setCallActive(mine.contains { $0.state == "active" })
        link.setCallsUp(!calls.isEmpty)
        if mine.isEmpty {
            audio.stop()
            if muted { muted = false; audio.setMuted(false) }
        }
        if let ringing = mine.first(where: \.isRinging), !isBlocked(ringing.num) {
            Ringer.shared.start(quietly: mine.contains { $0.state == "active" })
        } else { Ringer.shared.stop() }
        CallPanel.shared.setVisible(panelCall != nil)
    }

    private func endAllCalls() {
        calls = [:]
        callsChanged()
    }

    private func mergeRecents(_ batch: CallsBatch) {
        let known = data.recents.map(\.id).max()
        let oldest = Int64(Date().addingTimeInterval(-Self.recentWindow).timeIntervalSince1970 * 1000)
        if let known {
            for call in batch.items where call.isMissed && call.id > known && call.date > oldest && !isBlocked(call.num) {
                MacNotifications.shared.showMissed(call, from: name(for: call.num))
            }
        }
        var byId = Dictionary(data.recents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for call in batch.items { byId[call.id] = call }
        data.recents = Array(byId.values.sorted { $0.date > $1.date }.prefix(3000))
        changed()
    }

    // MARK: Link

    fileprivate func linkChanged(_ state: YMLink.State) {
        linkState = state
        linkLost?.cancel()
        if state.isConnected { return requestSync() }
        if state == .unpaired, paired, !link.isPaired { return forgetPhone() }
        guard !calls.isEmpty else { return audio.stop() }
        let item = DispatchWorkItem { [weak self] in self?.endAllCalls() }
        linkLost = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.linkLossGrace, execute: item)
    }

    private func requestSync() {
        incomingIds = SyncIds(sms: [], calls: [])
        contactsPageStart = true
        failUnansweredDrafts()
        let hello = ClientHello(kind: "mac", name: "Mac")
        link.send(MsgType.sync, SyncBody(sms: data.smsSyncedUpTo ?? 0, calls: data.recents.map(\.id).max() ?? 0,
                                         contacts: data.contactsVersion, codecs: ["opus", "pcmu"], client: hello))
    }

    private func failUnansweredDrafts() {
        pendingSms = [:]
        for i in data.sms.indices where data.sms[i].id < 0 && data.sms[i].box == SmsBox.sending { data.sms[i].box = SmsBox.failed }
    }

    fileprivate func received(_ header: MessageHeader, _ payload: Data) {
        do {
            if try receivedMessage(header, payload) { return }
            if try receivedCall(header, payload) { return }
            try receivedPhoneData(header, payload)
        } catch { journal.add("bad \(header.t): \(error)") }
    }

    private func receivedMessage(_ header: MessageHeader, _ payload: Data) throws -> Bool {
        switch header.t {
        case MsgType.smsBatch:
            let batch = try Control.body(SmsBatch.self, from: payload)
            merge(batch.items, notify: data.smsSyncedUpTo != nil)
            if !batch.more { data.smsSyncedUpTo = data.sms.map(\.id).filter { $0 > 0 }.max(); changed() }
        case MsgType.smsNew:
            merge([try Control.body(SmsNew.self, from: payload).item], notify: true)
        case MsgType.smsRead:
            let read = try Control.body(SmsRead.self, from: payload)
            guard read.upTo > data.readUpTo[read.thread] ?? 0 else { break }
            data.readUpTo[read.thread] = read.upTo
            MacNotifications.shared.clear(thread: read.thread)
            changed()
        case MsgType.smsUnread:
            let unread = try Control.body(SmsUnread.self, from: payload)
            for i in data.sms.indices where data.sms[i].incoming && !data.sms[i].read && unread.isRead(data.sms[i].id) == true { data.sms[i].read = true }
            changed()
        case MsgType.smsDeleted:
            let deleted = try Control.body(SmsDeleted.self, from: payload)
            if deleted.ok { remove(ids: Set(deleted.ids), thread: deleted.thread) }
        case MsgType.smsResult:
            let result = try Control.body(SmsResult.self, from: payload)
            guard let request = header.re, let draft = pendingSms[request] else { break }
            if let i = data.sms.firstIndex(where: { $0.id == draft }) { data.sms[i].box = result.ok ? SmsBox.sent : SmsBox.failed }
            if result.state != "sent" { pendingSms[request] = nil }
            if !result.ok { lastError = String(localized: "پیام فرستاده نشد.") }
            changed()
        default: return false
        }
        return true
    }

    private func receivedCall(_ header: MessageHeader, _ payload: Data) throws -> Bool {
        switch header.t {
        case MsgType.callState: update(try Control.body(CallInfo.self, from: payload))
        case MsgType.callList:
            let live = try Control.body(CallList.self, from: payload).calls.filter { !$0.isEnded }
            calls = Dictionary(live.map { ($0.cid, $0) }, uniquingKeysWith: { _, last in last })
            callsChanged()
        case MsgType.callDialed:
            let result = try Control.body(OkResult.self, from: payload)
            if !result.ok { audio.stop(); lastError = String(localized: "تماس برقرار نشد.") }
        case MsgType.audioStart: audio.configure(try Control.body(AudioStart.self, from: payload))
        case MsgType.audioUplink: audio.setPhoneTakesUplink(try Control.body(AudioUplink.self, from: payload).on)
        case MsgType.audioStop: audio.stop()
        default: return false
        }
        return true
    }

    private func receivedPhoneData(_ header: MessageHeader, _ payload: Data) throws {
        switch header.t {
        case MsgType.status: data.lastStatus = try Control.body(StatusBody.self, from: payload)
        case MsgType.lists: data.lists = try Control.body(BlockLists.self, from: payload); changed()
        case MsgType.callsBatch: mergeRecents(try Control.body(CallsBatch.self, from: payload))
        case MsgType.callsDeleted:
            let deleted = try Control.body(CallsDeleted.self, from: payload)
            guard deleted.ok else { break }
            data.recents.removeAll { deleted.all == true || deleted.ids.contains($0.id) }
            changed()
        case MsgType.contactResult:
            if try !Control.body(ContactResult.self, from: payload).ok { lastError = String(localized: "مخاطب ذخیره نشد.") }
            requestSync()   // saved or not, take the phone's version
        case MsgType.contactsBatch: mergeContacts(try Control.body(ContactsBatch.self, from: payload))
        case MsgType.syncIds: dropMissing(try Control.body(SyncIds.self, from: payload))
        case MsgType.ussdResult: receivedUssd(try Control.body(UssdResult.self, from: payload))
        default: break
        }
    }

    /// Contacts come in pages; the list is swapped once the last page is here.
    private func mergeContacts(_ batch: ContactsBatch) {
        if contactsPageStart { incomingContacts = [] }
        contactsPageStart = !batch.more
        incomingContacts += batch.items
        guard !batch.more else { return }
        data.contacts = incomingContacts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        data.contactsVersion = batch.version
        incomingContacts = []
        rebuildContactIndex()
        changed()
        syncContacts()
    }

    /// What the phone no longer has was deleted there or on another device.
    private func dropMissing(_ page: SyncIds) {
        incomingIds.sms += page.sms
        incomingIds.calls += page.calls
        guard page.more != true else { return }
        let kept = incomingIds
        incomingIds = SyncIds(sms: [], calls: [])
        data.sms.removeAll { $0.id > 0 && !SyncIds.contains(kept.sms, $0.id) }
        data.recents.removeAll { !SyncIds.contains(kept.calls, $0.id) }
        changed()
    }
}

extension MacModel: YMLinkDelegate {
    nonisolated func link(_ link: YMLink, didChange state: YMLink.State) {
        DispatchQueue.main.async { self.linkChanged(state) }
    }
    nonisolated func link(_ link: YMLink, didReceive header: MessageHeader, data: Data) {
        DispatchQueue.main.async { self.received(header, data) }
    }
    nonisolated func link(_ link: YMLink, didReceiveAudio frame: AudioFrame) { audio.receive(frame) }
    nonisolated func link(_ link: YMLink, didFail reason: String) {
        DispatchQueue.main.async { self.journal.add("failed: \(reason)"); self.paired = link.isPaired }
    }
}

/// Android's message boxes.
enum SmsBox { static let sent = 2, sending = 4, failed = 5 }

extension CallInfo { var isRinging: Bool { state == "ringing" && isIncoming } }
extension CallEntry {
    var isMissed: Bool { type == 3 }
    var isOutgoing: Bool { type == 2 }
}

// MARK: Demo data for screenshots (-Demo)

extension MacModel {
    private func loadDemo() {
        let now = Int64(Date().timeIntervalSince1970 * 1000), minute: Int64 = 60_000
        paired = true
        linkState = .connected(transport: "demo")
        data.contacts = [("سارا احمدی", "09121234567"), ("علی رضایی", "09351112233"), ("Mom", "09120000001")].enumerated().map { i, c in
            Contact(id: Int64(i + 1), name: c.0, phones: [Phone(n: c.1, type: "mobile")], emails: [], photo: nil)
        }
        data.sms = [
            Sms(id: 1, thread: 1, addr: "09121234567", body: "سلام، جلسه ساعت چند است؟", date: now - 50 * minute, box: 1, read: true, sub: 1),
            Sms(id: 2, thread: 1, addr: "09121234567", body: "ساعت ۵، دفتر مرکزی", date: now - 48 * minute, box: 2, read: true, sub: 1),
            Sms(id: 3, thread: 1, addr: "09121234567", body: "عالی، می‌بینمت", date: now - 47 * minute, box: 1, read: true, sub: 1),
            Sms(id: 4, thread: 2, addr: "BankMelli", body: "رمز پویا: 482913", date: now - 3 * minute, box: 1, read: false, sub: 1),
            Sms(id: 5, thread: 3, addr: "09351112233", body: "Call me when you're free", date: now - 1500 * minute, box: 1, read: true, sub: 1)
        ]
        data.recents = [
            CallEntry(id: 3, num: "09121234567", name: nil, date: now - 20 * minute, dur: 0, type: 3, sub: 1),
            CallEntry(id: 2, num: "09351112233", name: nil, date: now - 90 * minute, dur: 125, type: 2, sub: 1),
            CallEntry(id: 1, num: "02188776655", name: nil, date: now - 1600 * minute, dur: 40, type: 1, sub: 1)
        ]
        rebuildContactIndex()
        rebuildConversations()
        openThread = 1
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-DemoBubble") {
            for i in data.contacts.indices { data.contacts[i].starred = true }
            rebuildContactIndex()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [data] in data.sms.filter(\.incoming).forEach(self.showBubble) }
        }
        if arguments.contains("-DemoCode") { CodePanel.shared.show(code: "482913", from: "BankMelli", sentAt: Date(), id: "demo") }
        if arguments.contains("-DemoRinging") { showDemoCall("ringing", since: nil) }
        if arguments.contains("-DemoActive") { showDemoCall("active", since: now - 75_000) }
        if let folder = UserDefaults.standard.string(forKey: "DemoShots") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Self.saveWindowImages(in: URL(fileURLWithPath: folder)) }
        }
    }

    /// A carrier menu, then its answer, without a phone.
    private func demoUssd() {
        let answersMenu = ussdSessionOpen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.receivedUssd(answersMenu ? UssdResult(ok: true, text: "اعتبار شما ۱۲۴٬۰۰۰ ریال است.")
                                          : UssdResult(ok: true, text: "1. اعتبار\n2. بستهٔ اینترنت\n3. پیشنهادها", session: true))
        }
    }

    private func showDemoCall(_ state: String, since: Int64?) {
        calls["demo"] = CallInfo(cid: "demo", num: "09121234567", state: state, dir: "in", since: since)
        CallPanel.shared.setVisible(true)
    }

    /// The app draws its own windows to files, so screenshots need no screen recording permission.
    private static func saveWindowImages(in folder: URL) {
        for window in NSApp.windows where window.isVisible {
            guard let view = window.contentView?.superview ?? window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("window-\(window.windowNumber).png"))
        }
        NSApp.terminate(nil)
    }
}

struct MacUssdLine: Identifiable, Equatable {
    let id = UUID()
    let fromMe: Bool
    let text: String
    var failed = false
}
