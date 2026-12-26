import XCTest
@testable import HabitCore

final class FeatureGateTests: XCTestCase {
    func testEveryFeatureOpensBetweenTheFirstAndLastLevel() {
        for feature in AppFeature.allCases {
            XCTAssertTrue((2..<GradualAccess.finalLevel).contains(feature.unlockLevel), feature.rawValue)
        }
        XCTAssertEqual(Set(AppFeature.allCases.map(\.unlockLevel)), Set(2...14))
        XCTAssertEqual(Set(AppFeature.allCases.map(\.arabicName)).count, AppFeature.allCases.count)
    }

    func testOffMeansOpen() {
        XCTAssertTrue(AppFeature.allCases.allSatisfy { GradualAccess().isOpen($0) })
    }

    func testLocksByLevelAndNeverLocksAgain() {
        var access = GradualAccess()
        access.start(level: 3)
        XCTAssertTrue(access.isOpen(.categories))
        XCTAssertFalse(access.isOpen(.smallTasks))
        XCTAssertEqual(access.reach(level: 5).opened, [.smallTasks, .severalTimes, .statistics, .partsPerTime, .rewards])
        XCTAssertEqual(access.reach(level: 4), GradualAccess.Change())
        XCTAssertTrue(access.isOpen(.rewards))
        XCTAssertEqual(access.reach(level: 5), GradualAccess.Change())
    }

    func testEndsAtTheLastLevel() {
        var access = GradualAccess(isOn: true, highestLevel: 14)
        XCTAssertTrue(AppFeature.allCases.allSatisfy { access.isOpen($0) })
        XCTAssertEqual(access.reach(level: 15), GradualAccess.Change(opened: [], finished: true))
        XCTAssertFalse(access.isOn)
        access.start(level: 15)
        XCTAssertFalse(access.isOn)
    }
}
