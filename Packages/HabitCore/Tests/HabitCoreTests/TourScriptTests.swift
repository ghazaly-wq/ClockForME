import XCTest
@testable import HabitCore

final class TourScriptTests: XCTestCase {
    private let path: [TourEvent] = [
        .next, .opened(.tasksTab),
        .editorOpened, .next, .weeklyChosen, .taskCreated, .taskCompleted, .next,
        .editorOpened, .next, .alarmOn, .prayerChosen, .taskCreated,
        .opened(.alarmsTab), .opened(.achievementsTab), .opened(.pagesTab), .next
    ]

    func testReachesTheEnd() {
        var script = TourScript()
        XCTAssertEqual(path.count, TourStep.allCases.count)
        for (index, event) in path.enumerated() {
            XCTAssertEqual(script.step?.rawValue, index)
            XCTAssertTrue(script.handle(event))
        }
        XCTAssertNil(script.step)
        XCTAssertFalse(script.handle(.next))
    }

    func testStrayEventsAreIgnored() {
        var script = TourScript(step: .addTask)
        for event in [TourEvent.next, .taskCompleted, .weeklyChosen, .opened(.pagesTab), .editorClosed, .taskCreated] {
            XCTAssertFalse(script.handle(event))
            XCTAssertEqual(script.step, .addTask)
        }
    }

    func testClosingTheEditorGoesBackToPlus() {
        for step in TourStep.allCases where step.isInEditor {
            var script = TourScript(step: step)
            XCTAssertTrue(script.handle(.editorClosed))
            XCTAssertEqual(script.step?.target, .addButton)
        }
        // Saving closes the editor too; by then the step is no longer in it.
        var script = TourScript(step: .saveTask)
        script.handle(.taskCreated)
        XCTAssertFalse(script.handle(.editorClosed))
        XCTAssertEqual(script.step, .completeTask)
    }

    func testSavingEarlyMovesOn() {
        var first = TourScript(step: .repeatTask)
        first.handle(.taskCreated)
        XCTAssertEqual(first.step, .completeTask)
        var second = TourScript(step: .turnAlarmOn)
        second.handle(.taskCreated)
        XCTAssertEqual(second.step, .openAlarms)
    }

    func testClockTimeInsteadOfPrayer() {
        var script = TourScript(step: .chooseTime)
        XCTAssertTrue(script.handle(.next))
        XCTAssertEqual(script.step, .saveAlarmTask)
    }

    func testSkipFromAnyStep() {
        for step in TourStep.allCases {
            var script = TourScript(step: step)
            script.skip()
            XCTAssertNil(script.step)
        }
    }
}
