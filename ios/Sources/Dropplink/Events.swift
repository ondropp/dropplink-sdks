import Foundation

/// Revenue attached to an event by `Dropplink.track(_:props:revenue:)`.
///
/// Revenue the app reports is shown as **app-reported**. Purchases that pay creators must be sent from
/// the brand's server (`/v1/s2s/events`).
public struct Revenue: Equatable, Sendable {
    /// ≥ 0. Rounded half-up to 2 decimals.
    public let amount: Double
    /// ISO 4217, e.g. `"INR"`. Trimmed and upper-cased.
    public let currency: String
    /// The brand's order id, 1–128 characters. An empty string is treated as `nil`.
    public let orderId: String?

    public init(amount: Double, currency: String, orderId: String? = nil) {
        self.amount = amount
        self.currency = currency
        self.orderId = orderId
    }
}

// MARK: - Queue entries (internal)
// Spec §11: the queue file is `{ "v": 1, "lastUserId", "items": [ { "kind": "event" | "identify" | "contact", … } ],
// "pushToken"?, "pushProvider"?, "pushSent"? }`.
// Events are stored exactly as they are sent, so a retry sends the same `eventId` and `ts`.

/// A prop value after validation: the JSON types the server accepts.
enum PropValue: Codable, Equatable, Sendable {
    case string(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

struct WireRevenue: Codable, Equatable, Sendable {
    let amount: Double
    let currency: String
    let orderId: String?
}

/// One event, in the shape `/v1/events` takes it.
struct QueuedEvent: Codable, Equatable, Sendable {
    let eventId: String
    let name: String
    /// Unix seconds, device clock, taken when `track` was called.
    let ts: Int64
    let props: [String: PropValue]?
    let revenue: WireRevenue?
}

/// One `/v1/identify` call. `userId == nil` is a logout.
struct QueuedIdentify: Codable, Equatable, Sendable {
    struct Traits: Codable, Equatable, Sendable {
        let emailHash: String?
        let phoneHash: String?
    }

    let userId: String?
    let traits: Traits?

    private enum CodingKeys: String, CodingKey { case userId, traits }

    init(userId: String?, traits: Traits?) {
        self.userId = userId
        self.traits = traits
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userId = try container.decodeIfPresent(String.self, forKey: .userId)
        traits = try container.decodeIfPresent(Traits.self, forKey: .traits)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Always present: `"userId": null` is how the server is told about a logout.
        try container.encode(userId, forKey: .userId)
        try container.encodeIfPresent(traits, forKey: .traits)
    }
}

/// One `/v1/contact` update (spec §11, Contacts): only the fields the app set. `.remove` is sent as JSON
/// `null`, which removes the stored value; an absent field leaves it. Holds the plain email / phone until
/// sent; never logged.
struct QueuedContact: Codable, Equatable, Sendable {
    enum Value<T: Codable & Equatable & Sendable>: Equatable, Sendable {
        case set(T)
        case remove
    }

    struct Consent: Codable, Equatable, Sendable {
        var email: Bool?
        var sms: Bool?
        var whatsapp: Bool?

        var isEmpty: Bool { email == nil && sms == nil && whatsapp == nil }
    }

    struct Push: Codable, Equatable, Sendable {
        let token: String
        /// `fcm` or `apns`.
        let provider: String
        /// Whether the phone shows this app's notifications now.
        let permission: Bool
    }

    var email: Value<String>?
    var phone: Value<String>?
    var consent: Consent?
    var consentVersion: String?
    var push: Value<Push>?
    /// The user's profile (P-5); `.remove` clears it all.
    var profile: Value<QueuedProfile>?

    private enum CodingKeys: String, CodingKey { case email, phone, consent, consentVersion, push, profile }

    init(email: Value<String>? = nil, phone: Value<String>? = nil, consent: Consent? = nil,
         consentVersion: String? = nil, push: Value<Push>? = nil, profile: Value<QueuedProfile>? = nil) {
        self.email = email
        self.phone = phone
        self.consent = consent
        self.consentVersion = consentVersion
        self.push = push
        self.profile = profile
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        email = try Self.decodeValue(String.self, container, .email)
        phone = try Self.decodeValue(String.self, container, .phone)
        consent = try container.decodeIfPresent(Consent.self, forKey: .consent)
        consentVersion = try container.decodeIfPresent(String.self, forKey: .consentVersion)
        push = try Self.decodeValue(Push.self, container, .push)
        profile = try Self.decodeValue(QueuedProfile.self, container, .profile)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try Self.encodeValue(email, &container, .email)
        try Self.encodeValue(phone, &container, .phone)
        try container.encodeIfPresent(consent, forKey: .consent)
        try container.encodeIfPresent(consentVersion, forKey: .consentVersion)
        try Self.encodeValue(push, &container, .push)
        try Self.encodeValue(profile, &container, .profile)
    }

    /// `later`'s fields win; `consent` is merged per channel, `profile` per field (custom per key).
    func merged(with later: QueuedContact) -> QueuedContact {
        var out = self
        if let email = later.email { out.email = email }
        if let phone = later.phone { out.phone = phone }
        if let consent = later.consent {
            var mergedConsent = out.consent ?? Consent()
            if let value = consent.email { mergedConsent.email = value }
            if let value = consent.sms { mergedConsent.sms = value }
            if let value = consent.whatsapp { mergedConsent.whatsapp = value }
            out.consent = mergedConsent
        }
        if let version = later.consentVersion { out.consentVersion = version }
        if let push = later.push { out.push = push }
        if let profile = later.profile {
            if case .set(let current)? = out.profile, case .set(let next) = profile {
                out.profile = .set(current.merged(with: next))
            } else {
                out.profile = profile
            }
        }
        return out
    }

    /// Field names, for logs (never the values).
    var fieldNames: String {
        var names: [String] = []
        if consent != nil { names.append("consent") }
        if consentVersion != nil { names.append("consentVersion") }
        if email != nil { names.append("email") }
        if phone != nil { names.append("phone") }
        if profile != nil { names.append("profile") }
        if push != nil { names.append("push") }
        return names.joined(separator: ", ")
    }

    private static func decodeValue<T: Codable & Equatable & Sendable>(_ type: T.Type, _ container: KeyedDecodingContainer<CodingKeys>,
                                       _ key: CodingKeys) throws -> Value<T>? {
        guard container.contains(key) else { return nil }
        if try container.decodeNil(forKey: key) { return .remove }
        return .set(try container.decode(T.self, forKey: key))
    }

    private static func encodeValue<T: Codable & Equatable & Sendable>(_ value: Value<T>?, _ container: inout KeyedEncodingContainer<CodingKeys>,
                                       _ key: CodingKeys) throws {
        switch value {
        case .set(let inner)?: try container.encode(inner, forKey: key)
        case .remove?: try container.encodeNil(forKey: key)
        case nil: break
        }
    }
}

/// One `/v1/push/device` update (push-plan section 4.1): this device's token and notification permission, or
/// `push == nil` to remove the token. Needs no identify: the server reaches the device with or without a login.
/// The device's push state: a token (or nil, removed), or `trackingOff`: the user turned tracking off, so the server
/// stops marketing to this phone and keeps the token (push-plan 4.4, P-3). The only thing sent while tracking is off.
struct QueuedPushDevice: Codable, Equatable, Sendable {
    var push: QueuedContact.Push?
    var trackingOff: Bool

    private enum CodingKeys: String, CodingKey { case push, tracking }

    init(push: QueuedContact.Push?, trackingOff: Bool = false) {
        self.push = push
        self.trackingOff = trackingOff
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        push = try container.decodeIfPresent(QueuedContact.Push.self, forKey: .push)
        trackingOff = try container.decodeIfPresent(Bool.self, forKey: .tracking) == false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if trackingOff {
            try container.encode(false, forKey: .tracking)
            return
        }
        // Always present: `"push": null` is how the server is told to remove the token.
        try container.encode(push, forKey: .push)
    }
}

enum QueueItem: Codable, Equatable, Sendable {
    case event(QueuedEvent)
    case identify(QueuedIdentify)
    case contact(QueuedContact)
    case pushDevice(QueuedPushDevice)

    private enum CodingKeys: String, CodingKey { case kind }

    var event: QueuedEvent? {
        if case .event(let event) = self { return event }
        return nil
    }

    init(from decoder: Decoder) throws {
        let kind = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .kind)
        switch kind {
        case "event": self = .event(try QueuedEvent(from: decoder))
        case "identify": self = .identify(try QueuedIdentify(from: decoder))
        case "contact": self = .contact(try QueuedContact(from: decoder))
        case "push_device": self = .pushDevice(try QueuedPushDevice(from: decoder))
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: [CodingKeys.kind], debugDescription: "unknown kind \(kind)"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .event(let event):
            try container.encode("event", forKey: .kind)
            try event.encode(to: encoder)
        case .identify(let identify):
            try container.encode("identify", forKey: .kind)
            try identify.encode(to: encoder)
        case .contact(let contact):
            try container.encode("contact", forKey: .kind)
            try contact.encode(to: encoder)
        case .pushDevice(let device):
            try container.encode("push_device", forKey: .kind)
            try device.encode(to: encoder)
        }
    }
}

/// The on-disk queue file.
struct QueueFile: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var v: Int = QueueFile.currentVersion
    /// The last user id queued or sent, so repeated `identify` calls with it are no-ops.
    var lastUserId: String?
    var items: [QueueItem] = []
    /// The app's push token (APNs as lower-case hex) and provider, kept across logout and tracking off.
    var pushToken: String?
    var pushProvider: String?
    /// `d:<provider>:<token>|<permission>` last queued for this device.
    var pushSent: String?
    /// When `pushSent` was queued (Unix seconds), so an unchanged token is still sent once a month.
    var pushSentAt: Int64?
    /// `true` after the app's `setPushToken(nil)`: no launch pickup from Firebase.
    var pushAutoOff: Bool?

    private enum CodingKeys: String, CodingKey { case v, lastUserId, items, pushToken, pushProvider, pushSent, pushSentAt, pushAutoOff }

    init(lastUserId: String? = nil, items: [QueueItem] = []) {
        self.lastUserId = lastUserId
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        v = try container.decode(Int.self, forKey: .v)
        lastUserId = try container.decodeIfPresent(String.self, forKey: .lastUserId)
        items = try container.decode([QueueItem].self, forKey: .items)
        pushToken = try container.decodeIfPresent(String.self, forKey: .pushToken)
        pushProvider = try container.decodeIfPresent(String.self, forKey: .pushProvider)
        pushSent = try container.decodeIfPresent(String.self, forKey: .pushSent)
        pushSentAt = try container.decodeIfPresent(Int64.self, forKey: .pushSentAt)
        pushAutoOff = try container.decodeIfPresent(Bool.self, forKey: .pushAutoOff)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(v, forKey: .v)
        try container.encode(lastUserId, forKey: .lastUserId)
        try container.encode(items, forKey: .items)
        try container.encodeIfPresent(pushToken, forKey: .pushToken)
        try container.encodeIfPresent(pushProvider, forKey: .pushProvider)
        try container.encodeIfPresent(pushSent, forKey: .pushSent)
        try container.encodeIfPresent(pushSentAt, forKey: .pushSentAt)
        try container.encodeIfPresent(pushAutoOff, forKey: .pushAutoOff)
    }
}

// MARK: - Wire types (internal)

struct EventsRequest: Encodable {
    let installId: String
    let events: [QueuedEvent]
}

struct IdentifyRequest: Encodable {
    let installId: String
    let identify: QueuedIdentify

    private enum CodingKeys: String, CodingKey { case installId }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(installId, forKey: .installId)
        try identify.encode(to: encoder)
    }
}

struct PushDeviceRequest: Encodable {
    let installId: String
    let device: QueuedPushDevice

    private enum CodingKeys: String, CodingKey { case installId }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(installId, forKey: .installId)
        try device.encode(to: encoder)
    }
}

struct ContactRequest: Encodable {
    let installId: String
    let contact: QueuedContact

    private enum CodingKeys: String, CodingKey { case installId }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(installId, forKey: .installId)
        try contact.encode(to: encoder)
    }
}

/// `/v1/contact` 200: only the warnings are read (the masked contact is for the brand's own checks).
struct ContactResponse: Decodable, Equatable {
    struct Warning: Decodable, Equatable {
        let code: String
        let channel: String
        let message: String
    }

    let warnings: [Warning]

    private enum CodingKeys: String, CodingKey { case warnings }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        warnings = try container.decodeIfPresent([Warning].self, forKey: .warnings) ?? []
    }
}

/// `/v1/events` 200. Missing arrays decode as empty, so a leaner server reply still parses.
struct EventsResponse: Decodable, Equatable {
    struct Rejected: Decodable, Equatable {
        let index: Int
        let eventId: String?
        let code: String
        let message: String
    }

    struct Warning: Decodable, Equatable {
        let eventId: String
        let code: String
        let props: [String]
    }

    let accepted: Int
    let duplicates: Int
    let rejected: [Rejected]
    let warnings: [Warning]

    private enum CodingKeys: String, CodingKey { case accepted, duplicates, rejected, warnings }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accepted = try container.decodeIfPresent(Int.self, forKey: .accepted) ?? 0
        duplicates = try container.decodeIfPresent(Int.self, forKey: .duplicates) ?? 0
        rejected = try container.decodeIfPresent([Rejected].self, forKey: .rejected) ?? []
        warnings = try container.decodeIfPresent([Warning].self, forKey: .warnings) ?? []
    }
}
