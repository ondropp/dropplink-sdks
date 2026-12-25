import XCTest
@testable import Dropplink

/// Spec §11, Push receipts: what the Notification Service Extension leaves in the App Group.
final class PushReceiptsTests: XCTestCase {
    private let group = "group.test.dropplink.\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults(suiteName: group)?.removePersistentDomain(forName: group)
        super.tearDown()
    }

    func testDrainsEachRecordedMessageOnceAndDropsBadIds() {
        // The keys the extension (DropplinkDelivery.record) writes.
        UserDefaults(suiteName: group)!.set(["bc_1", "bc_2", "bc_1", "has spaces"], forKey: "dropplink.delivered")
        XCTAssertEqual(PushReceipts.drain(appGroup: group), ["bc_1", "bc_2"])
        XCTAssertEqual(PushReceipts.drain(appGroup: group), [])
    }
}
