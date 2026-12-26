import XCTest
@testable import HabitCore

final class LinkRepairTests: XCTestCase {
    func testNothingMissing() {
        let page = UUID()
        XCTAssertTrue(LinkRepair.missingPages(linked: [page, page], existing: [page, UUID()]).isEmpty)
        XCTAssertTrue(LinkRepair.missingPages(linked: [], existing: []).isEmpty)
    }

    func testFindsLinksToDeletedPages() {
        let kept = UUID(), deleted = UUID()
        XCTAssertEqual(LinkRepair.missingPages(linked: [kept, deleted, deleted], existing: [kept]), [deleted])
        XCTAssertEqual(LinkRepair.missingPages(linked: [deleted], existing: []), [deleted])
    }
}
