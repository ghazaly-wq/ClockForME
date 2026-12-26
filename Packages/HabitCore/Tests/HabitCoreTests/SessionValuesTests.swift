import Observation
import XCTest
@testable import HabitCore

final class SessionValuesTests: XCTestCase {
    private let page = UUID(), tab = UUID(), a = UUID(), b = UUID()
    private let day = DayKey(year: 2026, month: 12, day: 26)

    private func session(_ values: [UUID: BlockValue] = [:], day: DayKey? = nil, at start: Double = 0, finished: Bool = false) -> PageSession {
        var s = PageSession(
            pageID: page, tabID: tab, day: day ?? self.day, startedAt: Date(timeIntervalSince1970: start),
            finishedAt: finished ? Date(timeIntervalSince1970: start + 60) : nil
        )
        for (id, value) in values { s.set(value, for: id) }
        return s
    }

    private final class Flag: @unchecked Sendable { var fired = false }

    /// Whether `change` invalidates something that read `read`.
    private func invalidates(_ read: () -> Void, _ change: () -> Void) -> Bool {
        let flag = Flag()
        withObservationTracking(read) { flag.fired = true }
        change()
        return flag.fired
    }

    func testRoundTripIsIdentical() {
        let original = session([a: .number(5), b: .rows([SetRow(values: [50, nil])])], finished: true)
        XCTAssertEqual(SessionValues(original).session, original)
    }

    func testSetAndClear() {
        let values = SessionValues(session())
        values.set(.number(7), for: a)
        XCTAssertEqual(values.value(for: a), .number(7))
        XCTAssertEqual(values.session.values, [a.uuidString: .number(7)])
        values.set(nil, for: a)
        XCTAssertTrue(values.session.values.isEmpty)
    }

    func testChangingOneBlockDoesNotTouchAnother() {
        let values = SessionValues(session([a: .number(1), b: .number(2)]))
        XCTAssertFalse(invalidates({ _ = values.value(for: b) }, { values.set(.number(9), for: a) }))
        XCTAssertTrue(invalidates({ _ = values.value(for: a) }, { values.set(.number(10), for: a) }))
        XCTAssertFalse(invalidates({ _ = values.isFinished }, { values.set(.number(11), for: a) }))
        XCTAssertFalse(invalidates({ _ = values.value(for: a) }, { values.set(.number(11), for: a) }), "same value")
    }

    func testWholeSessionReadersSeeNewAndChangedValues() {
        let values = SessionValues(session([a: .number(1)]))
        XCTAssertTrue(invalidates({ _ = values.session }, { values.set(.number(2), for: a) }))
        XCTAssertTrue(invalidates({ _ = values.session }, { values.set(.number(3), for: b) }), "a value that was not there before")
        XCTAssertTrue(invalidates({ _ = values.session }, { values.set(nil, for: b) }))
    }

    func testReplace() {
        let values = SessionValues(session([a: .number(1), b: .number(2)]))
        let other = session([b: .number(5)], at: 500, finished: true)
        XCTAssertTrue(invalidates({ _ = values.isFinished }, { values.replace(with: other) }))
        XCTAssertEqual(values.session, other)
        XCTAssertNil(values.value(for: a))
    }

    func testLastValuesMatchesLastValue() {
        let d1 = DayKey(year: 2026, month: 12, day: 20), d2 = DayKey(year: 2026, month: 12, day: 22), later = DayKey(year: 2026, month: 12, day: 28)
        let history = [
            session([a: .number(2), b: .text("  ")], day: d2, at: 200, finished: true),
            session([a: .number(1), b: .text("x")], day: d1, at: 100, finished: true),
            session([a: .number(8)], day: d2, at: 210),
            session([a: .number(9)], day: later, at: 900, finished: true)
        ]
        let current = session(at: 300)
        let all = PageLogic.lastValues(in: history, pageID: page, before: current)
        for id in [a, b] {
            XCTAssertEqual(all[id.uuidString], PageLogic.lastValue(of: id, in: history, pageID: page, before: current))
        }
        XCTAssertEqual(all[a.uuidString], .number(2))
        XCTAssertEqual(all[b.uuidString], .text("x"))
    }
}
