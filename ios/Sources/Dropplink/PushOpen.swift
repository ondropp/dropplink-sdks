import Foundation

/// A notification tap (spec §11, Push opens). Messages Dropplink sends carry `dropplink_mid` (the message
/// id) and, when the message has a link, `dropplink_link` in their payload. Anything else isn't ours.
struct PushOpen: Equatable {
    static let messageKey = "dropplink_mid"
    static let linkKey = "dropplink_link"
    static let event = "dropplink_push_open"
    static let messageProp = "message_id"
    /// Opens remembered this launch, so the same tap reported twice counts once.
    static let remembered = 50

    let messageId: String
    let link: URL?

    /// The open, or `nil` for a notification Dropplink didn't send.
    static func parse(_ userInfo: [AnyHashable: Any]) -> PushOpen? {
        guard let raw = userInfo[messageKey] as? String else { return nil }
        let messageId = raw.trimmingCharacters(in: .whitespaces)
        guard (1...64).contains(messageId.count),
              messageId.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "_" || $0 == "-" })
        else { return nil }
        var link: URL?
        if let text = (userInfo[linkKey] as? String)?.trimmingCharacters(in: .whitespaces),
           let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            link = url
        }
        return PushOpen(messageId: messageId, link: link)
    }
}
