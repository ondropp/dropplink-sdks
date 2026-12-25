import Foundation

/// What you know about the logged-in user, for demographics, targeting and personalised messages
/// (`{{user.first_name}}`) on every channel. Only the fields you set are sent; add a field to `remove` to clear it.
///
/// You collect this data and your users' consent to it, and you are responsible for both. Turn user profiles on for
/// the app in the Dropplink dashboard first (that records your acceptance); until then the server ignores them. Never
/// send profiles of users under 18, and never sensitive data (health, religion, caste, sexuality, politics, ID or
/// bank numbers) in custom fields.
///
/// ```swift
/// Dropplink.setProfile(DropplinkProfile(consentVersion: "2026-12-01", name: "Asha Rao", gender: .female,
///                                       birthYear: 1994, city: "Pune", language: "hi", custom: ["tier": .text("gold")]))
/// ```
public struct DropplinkProfile: Equatable, Sendable {
    public enum Gender: String, Sendable {
        case female, male, other
        case nonBinary = "non_binary"
        case preferNotToSay = "prefer_not_to_say"
    }

    /// Built-in fields `remove` can clear.
    public enum Field: String, Sendable {
        case name, gender, birthYear, city, language
    }

    public enum CustomValue: Equatable, Sendable {
        case text(String)
        case integer(Int)
        case number(Double)
        case bool(Bool)
    }

    /// The consent text the user agreed to, e.g. `"2026-12-01"`: required, it is how you confirm you have consent.
    public var consentVersion: String
    public var name: String?
    public var gender: Gender?
    /// The year only, never a full date of birth.
    public var birthYear: Int?
    public var city: String?
    /// ISO 639-1 code, e.g. `"hi"`.
    public var language: String?
    /// Up to 30 per user; keys snake_case (`favourite_category`).
    public var custom: [String: CustomValue]
    public var remove: Set<Field>
    public var removeCustom: Set<String>

    public init(consentVersion: String, name: String? = nil, gender: Gender? = nil, birthYear: Int? = nil, city: String? = nil,
                language: String? = nil, custom: [String: CustomValue] = [:], remove: Set<Field> = [], removeCustom: Set<String> = []) {
        self.consentVersion = consentVersion
        self.name = name
        self.gender = gender
        self.birthYear = birthYear
        self.city = city
        self.language = language
        self.custom = custom
        self.remove = remove
        self.removeCustom = removeCustom
    }
}

/// A queued profile change: top-level fields (null removes one) and custom fields (null removes one).
struct QueuedProfile: Codable, Equatable, Sendable {
    var fields: [String: PropValue]
    var custom: [String: PropValue]

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(fields: [String: PropValue], custom: [String: PropValue] = [:]) {
        self.fields = fields
        self.custom = custom
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var fields: [String: PropValue] = [:]
        var custom: [String: PropValue] = [:]
        for key in container.allKeys {
            if key.stringValue == "custom" {
                custom = try container.decode([String: PropValue].self, forKey: key)
            } else {
                fields[key.stringValue] = try container.decode(PropValue.self, forKey: key)
            }
        }
        self.fields = fields
        self.custom = custom
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for key in fields.keys.sorted() { try container.encode(fields[key]!, forKey: Key(key)) }
        if !custom.isEmpty { try container.encode(custom, forKey: Key("custom")) }
    }

    /// `later`'s fields win; custom fields are merged per key.
    func merged(with later: QueuedProfile) -> QueuedProfile {
        QueuedProfile(fields: fields.merging(later.fields) { _, new in new }, custom: custom.merging(later.custom) { _, new in new })
    }
}
