import Contacts
import Foundation
import YMCore

extension Contact {
    /// Kept on this iPhone only: the Android phone does not know it, so it cannot be edited or starred there.
    var isOnThisPhone: Bool { id < 0 }
}

private extension Contact {
    func adding(_ own: ImportContact) -> Contact {
        var c = self
        if own.hasRealName { c.name = own.name }
        c.append(phones: own.phones, emails: own.emails)
        return c
    }

    func joined(with copy: Contact) -> Contact {
        var c = self
        if phones.contains(where: { $0.n == name }) { c.name = copy.name }
        c.append(phones: copy.phones, emails: copy.emails)
        c.photo = photo ?? copy.photo
        c.starred = starred || copy.starred
        return c
    }

    mutating func append(phones more: [Phone], emails moreMails: [String]) {
        let numbers = Set(phones.map { PhoneNumber.matchKey($0.n) }), mails = Set(emails.map { $0.lowercased() })
        phones += more.filter { !numbers.contains(PhoneNumber.matchKey($0.n)) }
        emails += moreMails.filter { !mails.contains($0.lowercased()) }
    }
}

private extension ImportContact {
    /// A card without a name is listed under its number or e-mail address (`ContactImport.contact`).
    var hasRealName: Bool { !name.isEmpty && !phones.contains { $0.n == name } && !emails.contains(name) }
}

/// One list out of the Android phone's contacts and this iPhone's own.
enum ContactBook {
    /// The Android phone's contacts plus those of this iPhone with a number it does not have.
    /// A contact this iPhone also has keeps this iPhone's picture: it is sharper than the Android phone's copy.
    static func merged(android: [Contact], iPhone: [ImportContact]) -> [Contact] {
        let pictures = photosByNumber(iPhone)
        let android = android.map { c in
            var c = c
            c.photo = photos(of: c.phones, in: pictures) ?? c.photo
            return c
        }
        let own = ContactImport.new(iPhone.filter { !$0.phones.isEmpty }, existing: android)
        let local = own.enumerated().map { i, c in
            Contact(id: -Int64(i) - 1, name: c.name, phones: c.phones, emails: c.emails, photo: photos(of: c.phones, in: pictures) ?? c.photo)
        }
        return withoutCopies(android + local).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The Mac's list: like `merged`, but a contact this Mac also has takes its name too, and the numbers and e-mail
    /// addresses the Android phone lacks.
    static func mergedPreferringMac(android: [Contact], mac: [ImportContact]) -> [Contact] {
        let macByNumber = Dictionary(mac.flatMap { c in c.phones.map { (PhoneNumber.matchKey($0.n), c) } }, uniquingKeysWith: { first, _ in first })
        let renamed = android.map { c in
            guard let own = c.phones.lazy.map({ PhoneNumber.matchKey($0.n) }).filter({ !$0.isEmpty }).compactMap({ macByNumber[$0] }).first else { return c }
            return c.adding(own)
        }
        return merged(android: renamed, iPhone: mac)
    }

    /// The Android phone's starred cards that share a number with this one, itself included.
    static func starredCopies(of id: Int64, in android: [Contact]) -> [Int64] {
        let keys = Set(android.first { $0.id == id }?.phones.map { PhoneNumber.matchKey($0.n) }.filter { !$0.isEmpty } ?? [])
        let copies = android.filter { c in c.starred && c.id != id && c.phones.contains { keys.contains(PhoneNumber.matchKey($0.n)) } }
        return [id] + copies.map(\.id)
    }

    /// Cards with a number in common are one person (owner, 2026-12-16): one entry with everything they had.
    private static func withoutCopies(_ contacts: [Contact]) -> [Contact] {
        var out: [Contact] = [], seen: [String: Int] = [:]
        for c in contacts {
            let keys = c.phones.map { PhoneNumber.matchKey($0.n) }.filter { !$0.isEmpty }
            let at = keys.lazy.compactMap { seen[$0] }.first ?? out.count
            if at == out.count { out.append(c) } else { out[at] = out[at].joined(with: c) }
            for k in keys { seen[k] = at }
        }
        return out
    }

    private static func photosByNumber(_ cards: [ImportContact]) -> [String: (photo: String, pixels: Int)] {
        var out: [String: (photo: String, pixels: Int)] = [:]
        for c in cards {
            guard let photo = c.photo else { continue }
            for p in c.phones {
                let k = PhoneNumber.matchKey(p.n)
                if !k.isEmpty, c.photoPixels >= out[k]?.pixels ?? 0 { out[k] = (photo, c.photoPixels) }
            }
        }
        return out
    }

    /// The sharpest picture any card with one of these numbers has.
    private static func photos(of phones: [Phone], in byNumber: [String: (photo: String, pixels: Int)]) -> String? {
        phones.compactMap { byNumber[PhoneNumber.matchKey($0.n)] }.max { $0.pixels < $1.pixels }?.photo
    }

    struct Section: Identifiable, Equatable {
        let id: String
        var contacts: [Contact]
        static func == (a: Section, b: Section) -> Bool { a.id == b.id && a.contacts.map(\.id) == b.contacts.map(\.id) }
    }

    /// Letter sections in the list's own order; names that start with no letter go last under "#".
    static func sections(_ contacts: [Contact]) -> [Section] {
        let byLetter = Dictionary(grouping: contacts) { letter($0.name) }
        let letters = byLetter.keys.filter { $0 != other }.sorted { $0.localizedCompare($1) == .orderedAscending }
        return (letters + [other]).compactMap { l in byLetter[l].map { Section(id: l, contacts: $0) } }
    }

    private static let other = "#"
    private static func letter(_ name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespaces).first, first.isLetter else { return other }
        return String(first).folding(options: .diacriticInsensitive, locale: nil).uppercased()
    }
}
