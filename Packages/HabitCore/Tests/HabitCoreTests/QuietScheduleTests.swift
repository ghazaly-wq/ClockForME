import XCTest
@testable import HabitCore

final class QuietScheduleTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Riyadh")!
        return c
    }

    /// Prayer times that move one minute later every day of the month.
    private struct Prayers: PrayerTimeProviding {
        func times(for day: DayKey, calendar: Calendar) -> [Prayer: Date]? {
            let hours: [Prayer: Int] = [.fajr: 5, .dhuhr: 12, .asr: 15, .maghrib: 18, .isha: 19]
            return hours.compactMapValues {
                calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: $0, minute: day.day))
            }
        }
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func quiet(_ schedule: QuietSchedule, _ date: Date, provider: PrayerTimeProviding? = Prayers()) -> Bool {
        schedule.isQuiet(at: date, provider: provider, calendar: calendar)
    }

    func testManualSwitch() {
        XCTAssertTrue(quiet(QuietSchedule(manualOn: true), date(10, 3)))
        XCTAssertFalse(quiet(QuietSchedule(), date(10, 3)))
    }

    func testPlainWindowIncludesStartNotEnd() {
        let s = QuietSchedule(windows: [QuietWindow(start: .clock(hour: 8, minute: 0), end: .clock(hour: 14, minute: 0))])
        XCTAssertFalse(quiet(s, date(10, 7, 59)))
        XCTAssertTrue(quiet(s, date(10, 8)))
        XCTAssertTrue(quiet(s, date(10, 13, 59)))
        XCTAssertFalse(quiet(s, date(10, 14)))
    }

    func testWindowPastMidnightBelongsToItsStartDay() {
        // Thursday 10 December 2026.
        let day = DayKey(year: 2026, month: 12, day: 10).weekday(calendar: calendar)!
        let s = QuietSchedule(windows: [QuietWindow(weekdays: [day], start: .clock(hour: 23, minute: 0), end: .clock(hour: 6, minute: 0))])
        XCTAssertTrue(quiet(s, date(10, 23, 30)))
        XCTAssertTrue(quiet(s, date(11, 5, 59)))
        XCTAssertFalse(quiet(s, date(11, 23, 30)))
        XCTAssertFalse(quiet(s, date(10, 5)))
    }

    func testPrayerWindowFollowsEachDay() {
        let s = QuietSchedule(windows: [QuietWindow(
            start: .prayer(.isha, .after, hours: 0, minutes: 30), end: .prayer(.fajr, .before, hours: 0, minutes: 0))])
        XCTAssertFalse(quiet(s, date(10, 19, 39)))
        XCTAssertTrue(quiet(s, date(10, 19, 40)))
        XCTAssertTrue(quiet(s, date(11, 5, 10)))
        XCTAssertFalse(quiet(s, date(11, 5, 11)))
        XCTAssertTrue(quiet(s, date(20, 19, 50)))
        XCTAssertFalse(quiet(s, date(20, 19, 40)))
        // No location: the window does nothing, so alarms ring.
        XCTAssertFalse(quiet(s, date(10, 23), provider: nil))
    }

    func testDisabledWindow() {
        let s = QuietSchedule(windows: [QuietWindow(isEnabled: false, start: .clock(hour: 0, minute: 0), end: .clock(hour: 23, minute: 0))])
        XCTAssertFalse(quiet(s, date(10, 12)))
        XCTAssertFalse(s.isInUse)
    }

    func testPlannerSplitsRingsByDelivery() {
        let rings = AlarmRule(title: "a", repetition: .daily, time: .clock(hour: 9, minute: 0), extraClockTimes: [ClockTime(hour: 20, minute: 0)])
        let note = AlarmRule(title: "b", repetition: .daily, time: .clock(hour: 10, minute: 0), delivery: .notification)
        let s = QuietSchedule(windows: [QuietWindow(start: .clock(hour: 8, minute: 0), end: .clock(hour: 14, minute: 0))])
        func plan(_ delivery: AlarmDelivery?, _ quiet: QuietSchedule?, limit: Int = 60) -> [Date] {
            NotificationPlanner.plan(alarms: [rings, note], from: date(10, 0), days: 1, limit: limit, provider: nil,
                                     calendar: calendar, delivering: delivery, quiet: quiet).map(\.fireDate)
        }
        XCTAssertEqual(plan(.alarm, s), [date(10, 20)])
        XCTAssertEqual(plan(.notification, s), [date(10, 9), date(10, 10)])
        XCTAssertEqual(plan(.alarm, nil), [date(10, 9), date(10, 20)])
        XCTAssertEqual(plan(.alarm, QuietSchedule(manualOn: true)), [])
        XCTAssertEqual(plan(.notification, QuietSchedule(manualOn: true)).count, 3)
        XCTAssertEqual(plan(nil, nil).count, 3)
        // The limit counts only the wanted kind.
        XCTAssertEqual(plan(.alarm, s, limit: 1), [date(10, 20)])
    }

    func testStoredText() {
        let s = QuietSchedule(manualOn: true, windows: [QuietWindow(name: "دوام", start: .clock(hour: 8, minute: 0), end: .prayer(.asr, .after, hours: 1, minutes: 0))])
        XCTAssertEqual(QuietSchedule(storedText: s.storedText), s)
        XCTAssertEqual(QuietSchedule(storedText: ""), QuietSchedule())
        XCTAssertEqual(QuietSchedule(storedText: "{}"), QuietSchedule())
    }
}
