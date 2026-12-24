import XCTest
@testable import Dropplink

/// Spec §11, Contacts: setEmail / setPhone / setConsent / setPushToken through the queue.
final class ContactTests: XCTestCase {
    private let token = "fcm-token-example-0123456789abcdef"

    private func readyHarness(_ harness: TestHarness = TestHarness()) async throws -> TestHarness {
        harness.http.script("/v1/init", .status(200, try Fixtures.initOrganic()))
        harness.http.script("/v1/identify", .status(200, try Fixtures.identifyOK()))
        harness.http.script("/v1/contact", .status(200, try String(decoding: Contract.data("contact/response.json"), as: UTF8.self)))
        await harness.initialize()
        return harness
    }

    /// Applies the queued calls, including the permission check a token or identify starts.
    private func settle(_ harness: TestHarness) async {
        harness.drainEvents()
        await harness.events.syncPush().value
        harness.drainEvents()
    }

    func testMatchesTheContractFixtureAndSendsOneMergedRequestAfterIdentify() async throws {
        let harness = try await readyHarness()
        harness.events.identify(userId: "u_123", email: nil, phone: nil)
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        harness.events.setEmail("  Priya@Example.com ")
        harness.events.setPhone("+91 98765-43210")
        harness.events.setConsent(email: true, sms: false, whatsapp: nil, version: "2026-12-01")
        harness.events.setConsent(email: nil, sms: nil, whatsapp: true, version: nil)
        await harness.fireTimers()

        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/identify", "/v1/contact"])
        var body = try XCTUnwrap(harness.bodies(to: "/v1/contact").first)
        var fixture = try Contract.json("contact/request.json")
        body["installId"] = nil
        fixture["installId"] = nil
        XCTAssertEqual(NSDictionary(dictionary: body), NSDictionary(dictionary: fixture))
        XCTAssertTrue(harness.logs.values.contains { $0.contains("contact sent (consent, consentVersion, email, phone, push)") })
        XCTAssertFalse(harness.logs.values.contains { $0.contains("priya") || $0.contains("98765") || $0.contains(token) })
    }

    func testContactCallsBeforeIdentifyAreDroppedButTheTokenWaitsForAUser() async throws {
        let harness = try await readyHarness()
        harness.events.setEmail("priya@example.com")
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init"])
        XCTAssertTrue(harness.logs.values.contains { $0.contains("setEmail dropped: call identify first") })

        harness.events.identify(userId: "u_123", email: nil, phone: nil)
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/identify", "/v1/contact"])
        let push = try XCTUnwrap(harness.bodies(to: "/v1/contact").first?["push"] as? [String: Any])
        XCTAssertEqual(push["token"] as? String, token)
    }

    func testTheTokenIsSentAgainForEachNewUserAndWhenThePermissionChanges() async throws {
        let harness = try await readyHarness()
        harness.events.identify(userId: "u_1", email: nil, phone: nil)
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.http.requests(to: "/v1/contact").count, 1)

        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.http.requests(to: "/v1/contact").count, 1, "same token and permission")

        harness.notifications.value = false
        await settle(harness)
        await harness.fireTimers()
        let off = try XCTUnwrap(harness.bodies(to: "/v1/contact").last?["push"] as? [String: Any])
        XCTAssertEqual(off["permission"] as? Bool, false)

        harness.events.logout()
        harness.events.identify(userId: "u_2", email: nil, phone: nil)
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.http.requests(to: "/v1/contact").count, 3, "sent again for the new user")

        harness.events.setPushToken(nil, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertTrue(harness.bodies(to: "/v1/contact").last?["push"] is NSNull)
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

    func testTrackingOffStopsContactCallsButKeepsTheToken() async throws {
        let harness = try await readyHarness()
        harness.events.identify(userId: "u_1", email: nil, phone: nil)
        harness.events.setTrackingEnabled(false)
        harness.events.setEmail("priya@example.com")
        harness.events.setPushToken(token, provider: "fcm")
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init"])
        XCTAssertEqual(harness.events.snapshot.pushToken, token)

        harness.events.setTrackingEnabled(true)
        harness.events.identify(userId: "u_1", email: nil, phone: nil)
        await settle(harness)
        await harness.fireTimers()
        XCTAssertEqual(harness.paths, ["/v1/init", "/v1/identify", "/v1/contact"])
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
