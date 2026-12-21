import Contacts
import Foundation
import ImageIO
import YMCore

/// A contact of this iPhone on its way to the Android phone: what `contact.add` carries.
struct ImportContact: Identifiable, Equatable, Sendable {
    let id: String   // CNContact.identifier
    var name: String
    var phones: [Phone]
    var emails: [String]
    /// Base64 picture in list size, for showing here only: `contact.add` carries no picture.
    var photo: String?
    /// Longer side of the card's saved picture: of several cards with one number the sharpest is shown.
    var photoPixels = 0
}

enum ContactImport {
    /// The contacts the Android phone does not have yet. One that shares a phone number with a contact there (or,
    /// without any number, an e-mail address) is a duplicate and left out, and so is a second copy within the import.
    static func new(_ candidates: [ImportContact], existing: [Contact]) -> [ImportContact] {
        var numbers = Set(existing.flatMap(\.phones).map { PhoneNumber.matchKey($0.n) }.filter { !$0.isEmpty })
        var mails = Set(existing.flatMap(\.emails).map { $0.lowercased() })
        return candidates.filter { c in
            let ownNumbers = c.phones.map { PhoneNumber.matchKey($0.n) }.filter { !$0.isEmpty }
            let ownMails = c.emails.map { $0.lowercased() }
            if ownNumbers.isEmpty && ownMails.isEmpty { return false }   // nothing to call, text or write to
            let known = ownNumbers.isEmpty ? ownMails.contains { mails.contains($0) } : ownNumbers.contains { numbers.contains($0) }
            if known { return false }
            numbers.formUnion(ownNumbers)
            mails.formUnion(ownMails)
            return true
        }
    }

    /// An iPhone number as one of the Android phone's kinds (protocol §5); a label the user typed is kept.
    static func phone(_ number: String, label: String?) -> Phone {
        let n = number.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        switch label {
        case CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone: return Phone(n: n, type: "mobile")
        case CNLabelHome: return Phone(n: n, type: "home")
        case CNLabelWork: return Phone(n: n, type: "work")
        case CNLabelPhoneNumberMain: return Phone(n: n, type: "main")
        // The system's other labels are internal codes ("_$!<HomeFAX>!$_"), not words to store.
        case let custom? where !custom.isEmpty && !custom.hasPrefix("_$!<"): return Phone(n: n, type: "other", label: custom)
        default: return Phone(n: n, type: "other")
        }
    }

    static func contact(_ c: CNContact) -> ImportContact {
        let phones = c.phoneNumbers.map { phone($0.value.stringValue, label: $0.label) }.filter { !$0.n.isEmpty }
        let emails = c.emailAddresses.map { $0.value as String }.filter { !$0.isEmpty }
        let full = CNContactFormatter.string(from: c, style: .fullName) ?? ""
        let name = [full, c.organizationName, phones.first?.n ?? "", emails.first ?? ""].first { !$0.isEmpty } ?? ""
        let photo = c.isKeyAvailable(CNContactThumbnailImageDataKey) ? c.thumbnailImageData?.base64EncodedString() : nil
        return ImportContact(id: c.identifier, name: name, phones: phones, emails: emails, photo: photo)
    }

    /// Every contact this app may read: all of them, or the ones chosen with iOS 18's limited access.
    /// Call it off the main thread.
    static func readFromThisPhone() throws -> [ImportContact] {
        let keys: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactThumbnailImageDataKey as CNKeyDescriptor,
            CNContactImageDataAvailableKey as CNKeyDescriptor,
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        request.sortOrder = .userDefault
        var out: [ImportContact] = []
        let store = CNContactStore()
        try store.enumerateContacts(with: request) { c, _ in
            var own = contact(c)
            if c.imageDataAvailable, let full = fullPhoto(of: c.identifier, in: store) {
                own.photo = jpeg(full, maxSide: listPhotoSide)?.base64EncodedString() ?? own.photo
                own.photoPixels = longerSide(full)
            }
            out.append(own)
        }
        return out
    }

    private static let listPhotoSide: CGFloat = 320

    private static func longerSide(_ data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return 0 }
        return max(info[kCGImagePropertyPixelWidth] as? Int ?? 0, info[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    private static func jpeg(_ data: Data, maxSide: CGFloat) -> Data? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: maxSide] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, nil)
        return CGImageDestinationFinalize(target) ? out as Data : nil
    }

    /// A new card in this device's Contacts.
    static func save(name: String, phones: [Phone], emails: [String], photo: String?) async throws {
        let c = CNMutableContact()
        c.givenName = name
        c.imageData = photo.flatMap { Data(base64Encoded: $0) }
        c.phoneNumbers = phones.map { CNLabeledValue(label: label($0.type), value: CNPhoneNumber(stringValue: $0.n)) }
        c.emailAddresses = emails.map { CNLabeledValue(label: CNLabelHome, value: $0 as NSString) }
        let request = CNSaveRequest()
        request.add(c, toContainerWithIdentifier: nil)
        try await Task.detached { try CNContactStore().execute(request) }.value
    }

    private static func label(_ type: String) -> String {
        switch type {
        case "home": CNLabelHome
        case "work": CNLabelWork
        case "other": CNLabelOther
        default: CNLabelPhoneNumberMobile
        }
    }

    /// The picture as saved on the card, in full size.
    static func fullPhoto(of id: String, in store: CNContactStore = CNContactStore()) -> Data? {
        let keys = [CNContactImageDataKey as CNKeyDescriptor]
        return (try? store.unifiedContact(withIdentifier: id, keysToFetch: keys))?.imageData
    }
}
