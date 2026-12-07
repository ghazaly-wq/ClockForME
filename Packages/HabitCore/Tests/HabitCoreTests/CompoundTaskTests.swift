import XCTest
@testable import HabitCore

final class CompoundTaskTests: XCTestCase {
    private let cal = TestSupport.calendar
    private let day = TestSupport.day(2026, 11, 15)
    private let start = TestSupport.day(2026, 11, 1)

    private func spec(_ kind: TaskKind = .main, _ rep: Repetition? = .daily, parent: UUID? = nil,
                      start: DayKey? = nil, end: DayKey? = nil) -> TaskSpec {
        TaskSpec(id: UUID(), kind: kind, repetition: rep, startDay: start ?? self.start, endDay: end, parentID: parent)
    }

    func testSmallTasksReplaceTheBigTaskInTheDayPercent() {
        let big = spec()
        let a = spec(parent: big.id), b = spec(parent: big.id), c = spec(parent: big.id)
        let plain = spec()
        let specs = [big, a, b, c, plain]

        XCTAssertEqual(DayProgress.compute(day: day, specs: specs, completedIDs: [], calendar: cal).total, 4)
        let progress = DayProgress.compute(day: day, specs: specs, completedIDs: [a.id, b.id, plain.id], calendar: cal)
        XCTAssertEqual(progress, DayProgress(total: 4, completed: 3))
        XCTAssertTrue(progress.countsForStreak)   // 75%
    }

    func testBigTaskWithoutSmallTasksCountsAsOne() {
        let big = spec()
        let ended = spec(parent: big.id, end: TestSupport.day(2026, 11, 10))
        let specs = [big, ended]
        XCTAssertEqual(DayProgress.compute(day: day, specs: specs, completedIDs: [big.id], calendar: cal),
                       DayProgress(total: 1, completed: 1))
    }

    func testSecondaryBigTaskDoesNotTouchTheDay() {
        let big = spec(.secondary)
        let a = spec(.secondary, parent: big.id)
        XCTAssertEqual(DayProgress.compute(day: day, specs: [big, a], completedIDs: [a.id], calendar: cal).total, 0)
    }

    func testBigTaskIsDoneOnlyWhenEverySmallTaskIs() {
        let big = spec()
        let a = spec(parent: big.id), b = spec(parent: big.id)
        let specs = [big, a, b]

        XCTAssertTrue(CompoundRules.doneParents(on: day, specs: specs, completedByDay: [day: [a.id]], calendar: cal).isEmpty)
        XCTAssertEqual(CompoundRules.doneParents(on: day, specs: specs, completedByDay: [day: [a.id, b.id]], calendar: cal),
                       [big.id])
        // Done on another day does not count for this day.
        let other = TestSupport.day(2026, 11, 14)
        XCTAssertTrue(CompoundRules.doneParents(on: day, specs: specs, completedByDay: [other: [a.id, b.id]], calendar: cal).isEmpty)
    }

    func testSmallTaskAddedLaterDoesNotUndoPastDays() {
        let big = spec()
        let a = spec(parent: big.id)
        let later = spec(parent: big.id, start: TestSupport.day(2026, 11, 20))
        let specs = [big, a, later]
        XCTAssertEqual(CompoundRules.doneParents(on: day, specs: specs, completedByDay: [day: [a.id]], calendar: cal), [big.id])
    }

    func testCompletedCountAcrossHistory() {
        let big = spec()
        let a = spec(parent: big.id), b = spec(parent: big.id)
        let d1 = TestSupport.day(2026, 11, 13), d2 = TestSupport.day(2026, 11, 14)
        let history: [DayKey: Set<UUID>] = [d1: [a.id, b.id], d2: [a.id], day: [a.id, b.id]]
        XCTAssertEqual(CompoundRules.completedCount(specs: [big, a, b], completedByDay: history, through: day, calendar: cal), 2)
        XCTAssertEqual(CompoundRules.completedCount(specs: [big, a, b], completedByDay: history, through: d2, calendar: cal), 1)
    }

    func testAnytimeBigTaskIsDoneOnTheDayItsLastSmallTaskWasDone() {
        let big = spec(.secondary, nil)
        let a = spec(.secondary, nil, parent: big.id), b = spec(.secondary, nil, parent: big.id)
        let specs = [big, a, b]
        let d1 = TestSupport.day(2026, 11, 13)
        let history: [DayKey: Set<UUID>] = [d1: [a.id], day: [b.id]]
        XCTAssertTrue(CompoundRules.doneParents(on: d1, specs: specs, completedByDay: history, calendar: cal).isEmpty)
        XCTAssertEqual(CompoundRules.doneParents(on: day, specs: specs, completedByDay: history, calendar: cal), [big.id])
        XCTAssertEqual(CompoundRules.completedCount(specs: specs, completedByDay: history, through: day, calendar: cal), 1)
    }

    func testBigTaskGivesFifteenXPOnTopOfItsSmallTasks() {
        let without = ProgressCalculator.summary(completedTasks: 3, completeDays: 0, bestStreak: 0)
        let with = ProgressCalculator.summary(completedTasks: 3, completeDays: 0, bestStreak: 0, completedCompounds: 1)
        XCTAssertEqual(without.totalXP, 30)
        XCTAssertEqual(with.totalXP, 45)
        XCTAssertEqual(with.points - without.points, ProgressRules.pointsPerCompoundTask)
    }
}

final class CompoundBackupTests: XCTestCase {
    func testBackupKeepsTheBigTaskLinkAndReadsOldBackups() throws {
        let parent = UUID()
        let task = BackupTask(
            id: UUID(), title: "قراءة", kindRaw: "main", repetitionData: nil, startDayISO: "2026-12-07", endDayISO: nil,
            notes: "", createdAt: Date(timeIntervalSince1970: 0), sortOrder: 0, alarmID: nil, timeData: nil, pageID: nil,
            routineEndISO: nil, extraPrayersData: nil, parentID: parent
        )
        let data = try JSONEncoder().encode(task)
        XCTAssertEqual(try JSONDecoder().decode(BackupTask.self, from: data).parentID, parent)

        // A backup made before small tasks existed has no parentID key.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "parentID")
        let old = try JSONSerialization.data(withJSONObject: json)
        XCTAssertNil(try JSONDecoder().decode(BackupTask.self, from: old).parentID)
    }
}
