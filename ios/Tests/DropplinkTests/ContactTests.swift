import XCTest
@testable import Dropplink

/// Spec §11, Contacts: setEmail / setPhone / setConsent / setPushToken through the queue.
final class ContactTests: XCTestCase {
    private let token = "fcm-token-example-0123456789abcdef"

    private func readyHarness(_ harness: TestHarness = TestHarness()) async throws -> TestHarness {
        harness.http.script("/v1/init", .status(200, try Fixtures.initOrganic()))
        harness.http.script("/v1/identify", .status(200, try Fixtures.identifyOK()))
        harness.http.script("/v1/contact", .status(200, try String(decoding: Contract.data("contact/response.json"), as: UTF8.self)))
        harness.http.script("/v1/push/device", .status(200, try String(decoding: Contract.data("push-device/response.json"), as: UTF8.self)))
        await harness.initialize()
        return harness
    }

    /// Applies the queued calls, including the permission check a token or identify starts.
    private func settle(_ harness: TestHarness) async {
        harness.drainEvents()
        await harness.events.syncPush().value
        harness.drainEvents()
    }

    func testMatchesTheContractFixtures() async throws {
        let harness = try await readyHarness()
        harness.events.identify(userId: "u_123", email: nil, phone: nil)
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        harness.events.setEmail("  Priya@Example.com ")
        harness.events.setPhone("+91 98765-43210")
        harness.events.setConsent(email: true, sms: false, whatsapp: nil, version: "2026-12-01")
        harness.events.setConsent(email: nil, sms: nil, whatsapp: true, version: nil)
        await harness.fireTimers()

        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/identify", "/v1/push/device", "/v1/contact"])
        var device = try XCTUnwrap(harness.bodies(to: "/v1/push/device").first)
        var deviceFixture = try Contract.json("push-device/request.json")
        device["installId"] = nil
        deviceFixture["installId"] = nil
        XCTAssertEqual(NSDictionary(dictionary: device), NSDictionary(dictionary: deviceFixture))
        var body = try XCTUnwrap(harness.bodies(to: "/v1/contact").first)
        var fixture = try Contract.json("contact/request.json")
        body["installId"] = nil
        fixture["installId"] = nil
        XCTAssertEqual(NSDictionary(dictionary: body), NSDictionary(dictionary: fixture))
        XCTAssertTrue(harness.logs.values.contains { $0.contains("contact sent (consent, consentVersion, email, phone)") })
        XCTAssertTrue(harness.logs.values.contains { $0.contains("push token sent") })
        XCTAssertFalse(harness.logs.values.contains { $0.contains("priya") || $0.contains("98765") || $0.contains(token) })
    }

    func testTheTokenIsSentWithoutALoginAndContactCallsStillNeedOne() async throws {
        let harness = try await readyHarness()
        harness.events.setEmail("priya@example.com")
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/push/device"])
        let push = try XCTUnwrap(harness.bodies(to: "/v1/push/device").first?["push"] as? [String: Any])
        XCTAssertEqual(push["token"] as? String, token)
        XCTAssertTrue(harness.logs.values.contains { $0.contains("setEmail dropped: call identify first") })
    }

    func testIdentifyAndLogoutDontResendTheTokenButPermissionChangesAndRemovalDo() async throws {
        let harness = try await readyHarness()
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.http.requests(to: "/v1/push/device").count, 1)

        // The server moves the device between user and device itself.
        harness.events.identify(userId: "u_1", email: nil, phone: nil)
        harness.events.logout()
        harness.events.identify(userId: "u_2", email: nil, phone: nil)
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.http.requests(to: "/v1/push/device").count, 1, "same token and permission")
        XCTAssertEqual(harness.http.requests(to: "/v1/identify").count, 3)

        harness.notifications.value = false
        await settle(harness)
        await harness.fireTimers()
        let off = try XCTUnwrap(harness.bodies(to: "/v1/push/device").last?["push"] as? [String: Any])
        XCTAssertEqual(off["permission"] as? Bool, false)

        harness.events.setPushToken(nil, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertTrue(harness.bodies(to: "/v1/push/device").last?["push"] is NSNull)
    }

    func testAnUnchangedTokenIsSentAgainAfterAMonth() async throws {
        let harness = try await readyHarness()
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.http.requests(to: "/v1/push/device").count, 1)

        harness.clock.advance(31 * 24 * 3600)
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.http.requests(to: "/v1/push/device").count, 2)
    }

    func testEachLaunchPicksUpARotatedFirebaseToken() async throws {
        let queueFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("dropplink-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(QueueFileStore.fileName)
        let defaults = UserDefaults(suiteName: "dropplink.tests.\(UUID().uuidString)")!
        let first = TestHarness(defaults: defaults, queueFile: queueFile)
        first.firebaseToken.value = token
        _ = try await readyHarness(first)
        await first.events.pickUpFirebaseToken().value
        first.drainEvents()
        await first.fireTimers()
        XCTAssertEqual(first.paths, ["/v1/init", "/v1/push/device"], "no login needed")
        let sent = try XCTUnwrap(first.bodies(to: "/v1/push/device").first?["push"] as? [String: Any])
        XCTAssertEqual(sent["token"] as? String, token)
        XCTAssertEqual(sent["provider"] as? String, "fcm")

        // Next launch, Firebase rotated the token: it is sent without the app calling setPushToken.
        let rotated = "fcm-token-rotated-9876543210fedcba"
        let second = TestHarness(defaults: defaults, queueFile: queueFile)
        second.firebaseToken.value = rotated
        _ = try await readyHarness(second)
        await second.events.pickUpFirebaseToken().value
        second.drainEvents()
        await second.fireTimers()
        XCTAssertEqual(second.paths, ["/v1/init", "/v1/push/device"])
        let resent = try XCTUnwrap(second.bodies(to: "/v1/push/device").first?["push"] as? [String: Any])
        XCTAssertEqual(resent["token"] as? String, rotated)
    }

    func testNoPickupAfterTheAppRemovesItsTokenOrWhenItUsesApns() async throws {
        let harness = try await readyHarness()
        harness.events.setPushToken(nil, provider: "fcm")
        harness.firebaseToken.value = token
        await harness.events.pickUpFirebaseToken().value
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init"])

        let apns = try await readyHarness(TestHarness())
        apns.events.setPushToken("a1b2c3d4e5f60718293a4b5c6d7e8f90", provider: "apns")
        await settle(apns)
        apns.firebaseToken.value = token
        await apns.events.pickUpFirebaseToken().value
        await settle(apns)
        await apns.fireTimers()
        let pushes = apns.bodies(to: "/v1/push/device").compactMap { $0["push"] as? [String: Any] }
        XCTAssertEqual(pushes.map { $0["provider"] as? String }, ["apns"])
    }

    func testApnsTokensAreSentAsHex() {
        XCTAssertEqual(ContactValidation.hex(Data([0x0a, 0xff, 0x00])), "0aff00")
    }

    func testInvalidValuesAreDroppedLocally() async throws {
        let harness = try await readyHarness()
        harness.events.identify(userId: "u_1", email: nil, phone: nil)
        harness.events.setEmail("not-an-email")
        harness.events.setPhone("12345")
        harness.events.setPushToken("short", provider: "fcm")
        harness.events.setConsent(email: nil, sms: nil, whatsapp: nil, version: "v1")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/identify"])
    }

    func testARefusedContactIsDroppedAndTheQueueMovesOn() async throws {
        let harness = try await readyHarness()
        harness.http.script("/v1/contact", .status(400, Fixtures.error("invalid_phone")),
                            .status(200, #"{"contact":{},"warnings":[{"code":"consent_unsubscribed","channel":"email","message":"unsubscribed"}]}"#))
        harness.events.identify(userId: "u_1", email: nil, phone: nil)
        harness.events.setPhone("+919876543210")
        await harness.fireTimers()
        harness.events.setConsent(email: true, sms: nil, whatsapp: nil, version: nil)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/identify", "/v1/contact", "/v1/contact"])
        XCTAssertTrue(harness.events.snapshot.isEmpty)
        XCTAssertTrue(harness.logs.values.contains { $0.contains("consent_unsubscribed (email)") })
    }

    func testTrackingOffStopsContactAndTokenCallsButKeepsTheToken() async throws {
        let harness = try await readyHarness()
        harness.events.identify(userId: "u_1", email: nil, phone: nil)
        harness.events.setTrackingEnabled(false)
        harness.events.setEmail("priya@example.com")
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init"])
        XCTAssertEqual(harness.events.snapshot.pushToken, token)

        harness.events.setTrackingEnabled(true) // the kept token goes at once
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/push/device"])
    }

    func testAProfileMatchesTheContractFixtureMergesAndCanBeCleared() async throws {
        let harness = try await readyHarness()
        harness.events.identify(userId: "u_123", email: nil, phone: nil)
        harness.events.setProfile(DropplinkProfile(consentVersion: "2026-12-01", name: "Priya Sharma", gender: .female, birthYear: 1994,
                                                   city: "Pune", language: "hi", custom: ["tier": .text("gold")]))
        harness.events.setProfile(DropplinkProfile(consentVersion: "2026-12-01", custom: ["orders": .integer(12)]))
        await harness.fireTimers()
        let body = try XCTUnwrap(harness.bodies(to: "/v1/contact").last)
        let fixture = try Contract.json("contact/request.profile.json")
        XCTAssertEqual(NSDictionary(dictionary: try XCTUnwrap(body["profile"] as? [String: Any])),
                       NSDictionary(dictionary: try XCTUnwrap(fixture["profile"] as? [String: Any])))

        harness.events.clearProfile()
        await harness.fireTimers()
        XCTAssertTrue(try XCTUnwrap(harness.bodies(to: "/v1/contact").last)["profile"] is NSNull)
    }

    func testAProfileWithoutAConsentVersionIsDroppedAndBadFieldsAreLeftOut() async throws {
        let harness = try await readyHarness()
        harness.events.identify(userId: "u_123", email: nil, phone: nil)
        await harness.fireTimers()
        let before = harness.paths.count
        harness.events.setProfile(DropplinkProfile(consentVersion: " ", name: "A"))
        await harness.fireTimers()
        XCTAssertEqual(harness.paths.count, before)

        harness.events.setProfile(DropplinkProfile(consentVersion: "v1", birthYear: 94, city: "Pune", language: "Hindi", custom: ["Bad Key": .text("x")]))
        await harness.fireTimers()
        let profile = try XCTUnwrap(harness.bodies(to: "/v1/contact").last?["profile"] as? [String: Any])
        XCTAssertEqual(NSDictionary(dictionary: profile), NSDictionary(dictionary: ["consentVersion": "v1", "city": "Pune"]))
    }

    func testTrackingOffTellsTheServerOnceAndTheTokenComesBackWhenItIsOn() async throws {
        let harness = try await readyHarness()
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/push/device"])

        harness.events.setTrackingEnabled(false)
        harness.events.setTrackingEnabled(false) // a second call sends nothing more
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/push/device", "/v1/push/device"])
        var off = try XCTUnwrap(harness.bodies(to: "/v1/push/device").last)
        var offFixture = try Contract.json("push-device/request.tracking-off.json")
        off["installId"] = nil
        offFixture["installId"] = nil
        XCTAssertEqual(NSDictionary(dictionary: off), NSDictionary(dictionary: offFixture))

        harness.events.track("viewed", props: nil, revenue: nil)
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths.count, 3)

        harness.events.setTrackingEnabled(true)
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths.count, 4)
        let back = try XCTUnwrap(harness.bodies(to: "/v1/push/device").last)
        XCTAssertNil(back["tracking"], "a token means tracking is on")
        XCTAssertNotNil(back["push"])
    }

    func testAPushDeviceEntryRoundTripsThroughTheQueueFile() throws {
        for device in [QueuedPushDevice(push: .init(token: token, provider: "apns", permission: false)), QueuedPushDevice(push: nil), QueuedPushDevice(push: nil, trackingOff: true)] {
            let data = try APIClient.makeEncoder().encode(QueueItem.pushDevice(device))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(json["kind"] as? String, "push_device")
            if device.trackingOff {
                XCTAssertEqual(json["tracking"] as? Bool, false)
            } else {
                XCTAssertNotNil(json["push"], "push: null is sent, not left out")
            }
            XCTAssertEqual(try JSONDecoder().decode(QueueItem.self, from: data), .pushDevice(device))
        }
    }

    func testAContactEntryRoundTripsThroughTheQueueFile() throws {
        let contact = QueuedContact(email: .remove, consent: .init(email: true), push: .set(.init(token: token, provider: "apns", permission: false)))
        let data = try APIClient.makeEncoder().encode(QueueItem.contact(contact))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["kind"] as? String, "contact")
        XCTAssertTrue(json["email"] is NSNull)
        XCTAssertNil(json["phone"], "absent stays absent")
        XCTAssertEqual(try JSONDecoder().decode(QueueItem.self, from: data), .contact(contact))
    }
}
