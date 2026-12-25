import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Entry point of the Dropplink SDK.
///
/// ```swift
/// Dropplink.initialize(config: DropplinkConfig(keyId: "ak_…", secret: "…"))
/// Dropplink.setDeepLinkListener { link in router.open(link.path, link.params) }
/// Dropplink.track("add_to_cart", props: ["sku": "TSHIRT-M", "qty": 1])
/// ```
///
/// Every call is safe from any thread, never throws and never blocks on the network.
public enum Dropplink {
    /// The SDK version. Wrappers append a suffix to what is sent to the server (`0.2.1-flutter`).
    public static let version = "0.2.1"

    /// The process-wide SDK instance. Tests build their own `DropplinkCore` with fakes instead.
    static let core = DropplinkCore(environment: .live())

    /// Starts the SDK and sends `/v1/init` in the background. Call once, as early as possible
    /// (`App.init` or `application(_:didFinishLaunchingWithOptions:)`). Later calls are ignored.
    public static func initialize(config: DropplinkConfig) {
        core.initialize(config: config)
    }

    /// Receives every deep link: the deferred one after a fresh install and Universal Link opens.
    /// Called on the main thread. A link that arrives while no listener is set is held in memory
    /// (only the latest one) and delivered as soon as a listener is set. Pass `nil` to remove it.
    public static func setDeepLinkListener(_ listener: ((DeepLink) -> Void)?) {
        core.dispatcher.setListener(listener)
    }

    /// Reports a Universal Link the app was opened with. The link is resolved through the server and
    /// delivered to the listener. URLs that aren't `http(s)` are ignored.
    public static func handleDeepLink(_ url: URL) {
        core.handleDeepLink(url)
    }

    /// Convenience for `onContinueUserActivity` / `scene(_:continue:)`: forwards the activity's
    /// `webpageURL` to `handleDeepLink(_:)`. Returns `true` when the activity was a web link.
    @discardableResult
    public static func handleUserActivity(_ activity: NSUserActivity) -> Bool {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL else {
            return false
        }
        core.handleDeepLink(url)
        return true
    }

    /// Reports a tap on a notification: call from `userNotificationCenter(_:didReceive:withCompletionHandler:)`
    /// with `response.notification.request.content.userInfo`. For a Dropplink message it records the open
    /// (`dropplink_push_open`, which the message's reports count) and opens the message's link through the
    /// deep link listener. Returns whether the notification was Dropplink's; others are left alone.
    @discardableResult
    public static func handlePushOpen(userInfo: [AnyHashable: Any]) -> Bool {
        guard let open = PushOpen.parse(userInfo) else { return false }
        core.handlePushOpen(open)
        return true
    }

    #if canImport(UserNotifications) && !os(watchOS)
    /// Reports what the user did with a notification: call from
    /// `userNotificationCenter(_:didReceive:withCompletionHandler:)` with the response. A tap records the open
    /// like `handlePushOpen(userInfo:)`; a swipe-away records `dropplink_push_dismiss` (iOS reports it because
    /// Dropplink pushes use the `dropplink` category, which `initialize` registers with `.customDismissAction`).
    /// Returns whether the notification was Dropplink's.
    @discardableResult
    public static func handleNotificationResponse(_ response: UNNotificationResponse) -> Bool {
        let userInfo = response.notification.request.content.userInfo
        guard let open = PushOpen.parse(userInfo) else { return false }
        if response.actionIdentifier == UNNotificationDismissActionIdentifier {
            core.events.pushReceipt(PushReceipts.dismissEvent, messageId: open.messageId)
        } else {
            core.handlePushOpen(open)
        }
        return true
    }
    #endif

    /// The last attribution the server returned, or `nil` before the first successful init. Cached on disk.
    public static var attribution: Attribution? { core.attribution }

    /// This install's id, for the dashboard's Install debugger. `nil` before `initialize`.
    public static var installId: String? { core.installId }

    // MARK: Events, revenue and users

    /// Records an in-app event. It's checked on the device (invalid events and props are dropped, with
    /// a debug log), written to an on-disk queue and sent in the background, so it survives being
    /// offline or killed.
    ///
    /// - Parameters:
    ///   - name: `snake_case`, e.g. `"add_to_cart"`: a lower-case letter, then up to 63 of `a-z 0-9 _`.
    ///   - props: Up to 20 values: `String` (≤ 256 characters), numbers, `Bool` or `NSNull`. No personal
    ///     data: a value containing an email or that is a phone number is dropped.
    ///   - revenue: Shown as **app-reported**. Purchases that pay creators must be sent from your server
    ///     (`/v1/s2s/events`); use `track` for the funnel.
    public static func track(_ name: String, props: [String: Any]? = nil, revenue: Revenue? = nil) {
        core.events.track(name, props: props, revenue: revenue)
    }

    /// Links your own user id to this install when the user signs up or logs in. Use an opaque id, not
    /// an email or phone number. `email` and `phone` (E.164, e.g. `+919876543210`) are hashed with
    /// SHA-256 on the device; the plain values never leave it. Calling it again with the same user id
    /// does nothing, so it's fine to call on every launch.
    public static func identify(userId: String, email: String? = nil, phone: String? = nil) {
        core.events.identify(userId: userId, email: email, phone: phone)
    }

    /// Unlinks the user. Events tracked after it carry no user.
    public static func logout() {
        core.events.logout()
    }

    // MARK: Contacts and push (re-engagement)

    /// The logged-in user's email, for re-engagement messages. Call after `identify`; `nil` removes it.
    /// Sent to Dropplink (encrypted there), unlike identify's hashed traits.
    public static func setEmail(_ email: String?) {
        core.events.setEmail(email)
    }

    /// The logged-in user's phone, international format (`+919876543210`). Call after `identify`;
    /// `nil` removes it.
    public static func setPhone(_ phone: String?) {
        core.events.setPhone(phone)
    }

    /// What the user chose on your consent screen. Pass only the channels the user saw a choice for;
    /// `version` names the consent text they saw, e.g. `"2026-12-01"`. A user who unsubscribed from a
    /// channel can't be opted back in from the app (only from your server). Call after `identify`.
    public static func setConsent(email: Bool? = nil, sms: Bool? = nil, whatsapp: Bool? = nil, version: String? = nil) {
        core.events.setConsent(email: email, sms: sms, whatsapp: whatsapp, version: version)
    }

    /// The logged-in user's profile: name, gender, birth year, city, language and custom fields, for demographics,
    /// targeting and `{{user.first_name}}` in messages. Call after `identify`; only the fields set are sent, merged
    /// with earlier ones. Needs user profiles turned on for the app in the dashboard, and your users' consent (see
    /// `DropplinkProfile`).
    public static func setProfile(_ profile: DropplinkProfile) {
        core.events.setProfile(profile)
    }

    /// Removes the logged-in user's whole profile, e.g. when they withdraw consent. Call after `identify`.
    public static func clearProfile() {
        core.events.clearProfile()
    }

    /// This device's APNs token, from `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    /// Sent at once, with or without a login (an app without accounts still gets push), with whether
    /// notifications are allowed (checked by the SDK at launch and when the app returns to the foreground);
    /// after `identify` the server reaches this phone as that user. `nil` removes it.
    public static func setPushToken(_ deviceToken: Data?) {
        core.events.setPushToken(deviceToken.map(ContactValidation.hex), provider: "apns")
    }

    /// For apps that send through Firebase Cloud Messaging: the FCM registration token instead of the
    /// APNs one. `nil` removes it.
    public static func setPushToken(fcmToken: String?) {
        core.events.setPushToken(fcmToken, provider: "fcm")
    }

    /// `false` clears the event queue and stops `track`, `identify`, `logout` and the contact calls until it's set back to
    /// `true`, across launches (for consent). Install attribution and deep links keep working.
    public static func setTrackingEnabled(_ enabled: Bool) {
        core.events.setTrackingEnabled(enabled)
    }

    /// The current `setTrackingEnabled(_:)` setting. `true` by default.
    public static var isTrackingEnabled: Bool { core.events.isTrackingEnabled }
}
