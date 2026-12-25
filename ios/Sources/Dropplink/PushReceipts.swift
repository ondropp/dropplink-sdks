import Foundation

/// Delivery receipts the app's Notification Service Extension leaves in the shared App Group (spec §11, Push
/// receipts): the extension can't send events itself, so the app sends them at its next launch or foreground.
/// The extension side is `DropplinkNotificationService` (same keys; keep the two in step).
enum PushReceipts {
    static let deliveredKey = "dropplink.delivered"
    static let deliveredEvent = "dropplink_push_delivered"
    static let dismissEvent = "dropplink_push_dismiss"
    /// Registered with `.customDismissAction` so iOS reports a swipe-away; the server sets it on every push.
    static let category = "dropplink"
    static let maxKept = 200

    /// The message ids the extension recorded, removed from the group so each is sent once.
    static func drain(appGroup: String) -> [String] {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return [] }
        let ids = (defaults.stringArray(forKey: deliveredKey) ?? []).filter { PushOpen.parse([PushOpen.messageKey: $0]) != nil }
        if !ids.isEmpty { defaults.removeObject(forKey: deliveredKey) }
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
