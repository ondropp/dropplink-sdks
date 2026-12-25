import Foundation
import React
import Dropplink

/// Thin bridge to the native Dropplink SDK. All behaviour (storage, signing, retries, pending-link
/// buffering) lives in the `Dropplink` pod; this class only converts arguments.
///
/// A classic `RCTEventEmitter` module (exported in `RNDropplink.m`): React Native 0.76+ serves it
/// to JS through the TurboModule interop layer under the New Architecture.
@objc(RNDropplink)
final class RNDropplink: RCTEventEmitter {
    private static let deepLinkEvent = "DropplinkDeepLink"
    private static let platformWrapper = "rn"

    override static func requiresMainQueueSetup() -> Bool { false }

    override func supportedEvents() -> [String]! { [Self.deepLinkEvent] }

    @objc(initializeSdk:resolver:rejecter:)
    func initializeSdk(
        _ config: NSDictionary,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        let keyId = config["keyId"] as? String ?? ""
        let secret = config["secret"] as? String ?? ""
        let debug = config["debug"] as? Bool ?? false
        let appGroup = config["appGroup"] as? String

        let sdkConfig: DropplinkConfig
        if let baseUrl = config["baseUrl"] as? String {
            guard let url = URL(string: baseUrl) else {
                reject("dropplink_initialize_failed", "baseUrl is not a valid URL: \(baseUrl)", nil)
                return
            }
            sdkConfig = DropplinkConfig(
                keyId: keyId, secret: secret, debug: debug, baseURL: url,
                platformWrapper: Self.platformWrapper, appGroup: appGroup)
        } else {
            // Leave the SDK's default baseURL in place.
            sdkConfig = DropplinkConfig(
                keyId: keyId, secret: secret, debug: debug, platformWrapper: Self.platformWrapper,
                appGroup: appGroup)
        }
        Dropplink.initialize(config: sdkConfig)
        resolve(nil)
    }

    @objc(handleDeepLink:resolver:rejecter:)
    func handleDeepLink(
        _ url: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        // Unparseable strings are dropped, like non-http(s) URLs are by the SDK.
        if let parsed = URL(string: url) {
            Dropplink.handleDeepLink(parsed)
        }
        resolve(nil)
    }

    @objc(getAttribution:rejecter:)
    func getAttribution(
        _ resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        resolve(Dropplink.attribution?.dictionary)
    }

    @objc(getInstallId:rejecter:)
    func getInstallId(
        _ resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        resolve(Dropplink.installId)
    }

    /// JS calls this with `true` when its first deep-link listener is added (the SDK then delivers
    /// any link it buffered) and `false` when the last one is removed (the SDK buffers again).
    @objc(setDeepLinkListenerEnabled:)
    func setDeepLinkListenerEnabled(_ enabled: Bool) {
        guard enabled else {
            Dropplink.setDeepLinkListener(nil)
            return
        }
        Dropplink.setDeepLinkListener { [weak self] link in
            self?.sendEvent(withName: Self.deepLinkEvent, body: link.dictionary)
        }
    }

    // Events and users (sdk-spec section 11). The SDK validates, queues and sends; it never throws.

    @objc(track:props:revenue:)
    func track(_ name: String, props: NSDictionary?, revenue: NSDictionary?) {
        Dropplink.track(
            name, props: props.map(Self.props(from:)), revenue: revenue.map(Self.revenue(from:)))
    }

    @objc(identify:email:phone:)
    func identify(_ userId: String, email: String?, phone: String?) {
        Dropplink.identify(userId: userId, email: email, phone: phone)
    }

    @objc func logout() {
        Dropplink.logout()
    }

    @objc(setEmail:)
    func setEmail(_ email: String?) {
        Dropplink.setEmail(email)
    }

    @objc(setPhone:)
    func setPhone(_ phone: String?) {
        Dropplink.setPhone(phone)
    }

    @objc(setConsent:)
    func setConsent(_ consent: NSDictionary) {
        Dropplink.setConsent(email: consent["email"] as? Bool, sms: consent["sms"] as? Bool,
                             whatsapp: consent["whatsapp"] as? Bool, version: consent["version"] as? String)
    }

    @objc(setProfile:)
    func setProfile(_ profile: NSDictionary) {
        guard let version = profile["consentVersion"] as? String else { return }
        var custom: [String: DropplinkProfile.CustomValue] = [:]
        for (key, raw) in profile["custom"] as? [String: Any] ?? [:] {
            guard let number = raw as? NSNumber else {
                if let text = raw as? String { custom[key] = .text(text) }
                continue
            }
            if CFGetTypeID(number) == CFBooleanGetTypeID() { custom[key] = .bool(number.boolValue) }
            else if CFNumberIsFloatType(number), number.doubleValue != number.doubleValue.rounded() { custom[key] = .number(number.doubleValue) }
            else { custom[key] = .integer(number.intValue) }
        }
        Dropplink.setProfile(DropplinkProfile(
            consentVersion: version,
            name: profile["name"] as? String,
            gender: (profile["gender"] as? String).flatMap(DropplinkProfile.Gender.init(rawValue:)),
            birthYear: (profile["birthYear"] as? NSNumber)?.intValue,
            city: profile["city"] as? String,
            language: profile["language"] as? String,
            custom: custom,
            remove: Set((profile["remove"] as? [String] ?? []).compactMap(DropplinkProfile.Field.init(rawValue:))),
            removeCustom: Set(profile["removeCustom"] as? [String] ?? [])))
    }

    @objc func clearProfile() {
        Dropplink.clearProfile()
    }

    @objc(setPushToken:provider:)
    func setPushToken(_ token: String?, provider: String) {
        if provider == "apns" {
            Dropplink.setPushToken(token.flatMap(Self.data(hex:)))
        } else {
            Dropplink.setPushToken(fcmToken: token)
        }
    }

    /// `nil` unless the string is an even number of hex digits.
    private static func data(hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return Data(bytes)
    }

    @objc(setTrackingEnabled:)
    func setTrackingEnabled(_ enabled: Bool) {
        Dropplink.setTrackingEnabled(enabled)
    }

    /// iOS draws pushes itself; delivery receipts come from the Notification Service Extension.
    @objc(handlePushMessage:resolver:rejecter:)
    func handlePushMessage(
        _ data: NSDictionary,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        resolve(false)
    }

    @objc(handlePushOpen:resolver:rejecter:)
    func handlePushOpen(
        _ data: NSDictionary,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        var strings: [AnyHashable: Any] = [:]
        for (key, value) in data { if let key = key as? String, let value = value as? String { strings[key] = value } }
        resolve(Dropplink.handlePushOpen(userInfo: strings))
    }

    @objc(isTrackingEnabled:rejecter:)
    func isTrackingEnabled(
        _ resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        resolve(Dropplink.isTrackingEnabled)
    }

    /// JS booleans and numbers both arrive as `NSNumber`; only the `CFBoolean` singletons are
    /// booleans, so the SDK sends `true` rather than `1`. `NSNull` stays (a null prop), and arrays /
    /// dictionaries are passed on so the SDK drops them with its own debug log.
    private static func props(from dict: NSDictionary) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in dict {
            guard let key = key as? String else { continue }
            if let number = value as? NSNumber, isBoolean(number) {
                out[key] = number.boolValue
            } else if let number = value as? NSNumber {
                out[key] = number.doubleValue
            } else {
                out[key] = value
            }
        }
        return out
    }

    /// A missing or mistyped amount / currency becomes NaN / "", which the SDK rejects (dropping the
    /// event with a debug log), so validation stays in one place.
    private static func revenue(from dict: NSDictionary) -> Revenue {
        var amount = Double.nan
        if let number = dict["amount"] as? NSNumber, !isBoolean(number) {
            amount = number.doubleValue
        }
        return Revenue(
            amount: amount,
            currency: dict["currency"] as? String ?? "",
            orderId: dict["orderId"] as? String)
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    override func invalidate() {
        // JS context is going away (reload/teardown): let the SDK buffer links again.
        Dropplink.setDeepLinkListener(nil)
        super.invalidate()
    }
}
