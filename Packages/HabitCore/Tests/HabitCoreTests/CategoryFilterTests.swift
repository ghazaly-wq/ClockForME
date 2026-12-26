import XCTest
@testable import HabitCore

final class CategoryFilterTests: XCTestCase {
    private let study = UUID(), sport = UUID(), deleted = UUID()
    private var existing: Set<UUID> { [study, sport] }

    func testMatching() {
        XCTAssertTrue(CategoryFilter.all.matches(nil, existing: existing))
        XCTAssertTrue(CategoryFilter.all.matches(study, existing: existing))
        XCTAssertTrue(CategoryFilter.only(study).matches(study, existing: existing))
        XCTAssertFalse(CategoryFilter.only(study).matches(sport, existing: existing))
        XCTAssertFalse(CategoryFilter.only(study).matches(nil, existing: existing))
        XCTAssertTrue(CategoryFilter.uncategorized.matches(nil, existing: existing))
        XCTAssertFalse(CategoryFilter.uncategorized.matches(sport, existing: existing))
    }

    func testDeletedCategoryCountsAsNone() {
        XCTAssertTrue(CategoryFilter.uncategorized.matches(deleted, existing: existing))
        XCTAssertFalse(CategoryFilter.only(deleted).matches(deleted, existing: existing))
        XCTAssertEqual(CategoryFilter.only(deleted).valid(existing: existing), .all)
        XCTAssertEqual(CategoryFilter.only(study).valid(existing: existing), .only(study))
        XCTAssertEqual(CategoryFilter.uncategorized.valid(existing: []), .uncategorized)
    }

    func testBackupsWithAndWithoutCategories() throws {
        let task = BackupTask(
            id: UUID(), title: "t", kindRaw: "main", repetitionData: nil, startDayISO: "2026-12-01", endDayISO: nil, notes: "",
            createdAt: Date(timeIntervalSince1970: 0), sortOrder: 0, alarmID: nil, timeData: nil, pageID: nil,
            routineEndISO: nil, extraPrayersData: nil, categoryID: study
        )
        let category = BackupCategory(id: study, name: "دراسية", symbol: "book.fill", colorName: "blue", sortOrder: 0, createdAt: Date(timeIntervalSince1970: 0))
        let document = BackupDocument(createdAt: Date(timeIntervalSince1970: 0), appVersion: "1", tasks: [task], categories: [category])
        let data = try BackupCoding.encode(document)
        XCTAssertEqual(try BackupCoding.decode(data), document)

        // A backup made before categories existed has neither key.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["categories"] = nil
        var tasks = try XCTUnwrap(json["tasks"] as? [[String: Any]])
        tasks[0]["categoryID"] = nil
        json["tasks"] = tasks
        let old = try BackupCoding.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.categories)
        XCTAssertNil(old.tasks[0].categoryID)
    }

    func testPageCategoryDefaultsToNone() throws {
        var page = PageDefinition(name: "p")
        page.categoryID = study
        let data = try JSONEncoder().encode(page)
        XCTAssertEqual(try JSONDecoder().decode(PageDefinition.self, from: data).categoryID, study)
        XCTAssertNil(try JSONDecoder().decode(PageDefinition.self, from: Data("{\"name\":\"x\"}".utf8)).categoryID)
    }
}
