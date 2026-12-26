import XCTest
@testable import HabitCore

final class SlotCustomTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Riyadh")!
        return c
    }

    private struct Prayers: PrayerTimeProviding {
        func times(for day: DayKey, calendar: Calendar) -> [Prayer: Date]? {
            let hours: [Prayer: Int] = [.fajr: 5, .dhuhr: 12, .asr: 15, .maghrib: 18, .isha: 19]
            return hours.compactMapValues { calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: $0)) }
        }
    }

    private let day = DayKey(year: 2026, month: 12, day: 10)
    private let maghrib = AlarmSlot.prayer(.maghrib).key

    private func prayers(_ custom: [String: SlotCustom], split: Bool = true, delivery: AlarmDelivery = .notification) -> AlarmRule {
        AlarmRule(
            title: "الصلاة", repetition: .daily, time: .prayer(.fajr, .after, hours: 0, minutes: 0), isMainTask: true,
            extraPrayers: [.dhuhr, .asr, .maghrib, .isha], delivery: delivery, splitIntoParts: split, slotCustom: custom
        )
    }

    private func hours(_ dates: [Date]) -> [Int] { dates.map { calendar.component(.hour, from: $0) } }

    private func fires(_ rule: AlarmRule) -> [Int] {
        hours(NotificationPlanner.fireDates(of: rule, on: day, provider: Prayers(), calendar: calendar))
    }

    private func child(_ parent: AlarmRule, _ slot: AlarmSlot, enabled: Bool = true) -> AlarmRule? {
        parent.slotCustom[slot.key]?.alarmRule(
            id: UUID(), partID: UUID(), title: "x", repetition: parent.repetition, endDay: parent.endDay,
            isEnabled: enabled, parent: parent, slotTime: parent.time(of: slot)
        )
    }

    /// The owner's example: Maghrib rings, the other prayers are notifications.
    func testOneSlotRingsAndTheRestNotify() throws {
        let parent = prayers([maghrib: SlotCustom(mode: .alarm)])
        XCTAssertEqual(fires(parent), [5, 12, 15, 19])
        let own = try XCTUnwrap(child(parent, .prayer(.maghrib)))
        XCTAssertEqual(fires(own), [18])
        XCTAssertEqual(own.delivery, .alarm)
        XCTAssertTrue(own.opensTasks)
        XCTAssertFalse(own.isMainTask)
    }

    /// A page's alarm has `isMainTask` off, and must leave the slot too or the page rings twice.
    func testPageAlarmLeavesTheSlot() {
        var schedule = PageSchedule(repetition: .daily, time: .prayer(.asr, .after, hours: 0, minutes: 0), extraPrayers: [.maghrib])
        schedule.splitIntoParts = true
        schedule.slotCustom = [maghrib: SlotCustom(mode: .notification), "prayer.fajr": SlotCustom(mode: .silent)]
        var page = PageDefinition(name: "p", schedule: schedule, isMainTask: true)
        let rule = PageLogic.alarmRule(for: page)!
        XCTAssertFalse(rule.isMainTask)
        XCTAssertEqual(fires(rule), [15])
        XCTAssertEqual(Array(rule.slotCustom.keys), [maghrib])
        // Not a main task: there are no small tasks, so the page rings at every time.
        page.isMainTask = false
        XCTAssertEqual(fires(PageLogic.alarmRule(for: page)!), [15, 18])
    }

    func testSilentAndSwitchedOff() {
        let custom = [maghrib: SlotCustom(mode: .silent)]
        XCTAssertEqual(fires(prayers(custom)), [5, 12, 15, 19])
        XCTAssertNil(child(prayers(custom), .prayer(.maghrib)))
        // "Each time is a small task" off: the choices are kept but don't apply.
        XCTAssertEqual(fires(prayers(custom, split: false)), [5, 12, 15, 18, 19])
        XCTAssertEqual(NotificationPlanner.dueTimes(of: prayers(custom), on: day, provider: Prayers(), calendar: calendar).count, 5)
    }

    func testOwnTimeKeepsTheBigTasksWay() throws {
        let parent = prayers([maghrib: SlotCustom(time: .clock(hour: 17, minute: 0))], delivery: .alarm)
        XCTAssertEqual(fires(parent), [5, 12, 15, 19])
        let own = try XCTUnwrap(child(parent, .prayer(.maghrib)))
        XCTAssertEqual(own.delivery, .alarm)
        XCTAssertEqual(fires(own), [17])
        XCTAssertEqual(hours(NotificationPlanner.dueTimes(of: parent, on: day, provider: Prayers(), calendar: calendar)), [5, 12, 15, 17, 19])
    }

    /// Only a name: the big task's alarm still rings for it.
    func testNameAloneNeedsNoAlarm() {
        let custom = SlotCustom(title: "المغرب في المسجد", note: "  ")
        XCTAssertFalse(custom.leavesParent)
        XCTAssertFalse(custom.isDefault)
        XCTAssertTrue(SlotCustom(title: " ").isDefault)
    }

    func testTypedSmallTask() {
        func rule(_ custom: SlotCustom) -> AlarmRule? {
            custom.alarmRule(id: UUID(), partID: UUID(), title: "x", repetition: .daily, endDay: nil, isEnabled: true, parent: nil, slotTime: nil)
        }
        XCTAssertNil(rule(SlotCustom()))
        XCTAssertNil(rule(SlotCustom(mode: .alarm)))   // no time yet
        XCTAssertNotNil(rule(SlotCustom(mode: .notification, time: .clock(hour: 9, minute: 0))))
        XCTAssertNil(rule(SlotCustom(time: .clock(hour: 9, minute: 0))))
    }

    func testChoicesMoveWithAChangedClockTime() {
        func slot(_ h: Int) -> AlarmSlot { .clock(ClockTime(hour: h, minute: 0)) }
        let all = [slot(7).key: SlotCustom(mode: .alarm)]
        XCTAssertEqual(SlotCustom.moved(all, from: [slot(7), slot(9)], to: [slot(8), slot(9)]), [slot(8).key: SlotCustom(mode: .alarm)])
        XCTAssertEqual(SlotCustom.moved(all, from: [slot(7), slot(9)], to: [slot(7), slot(9), slot(10)]), all)
        XCTAssertEqual(SlotCustom.moved(all, from: [slot(7), slot(9)], to: [slot(9)]), all)
        XCTAssertEqual(SlotCustom.kept(all, for: [slot(9)]), [:])
        XCTAssertEqual(SlotCustom.kept([slot(9).key: SlotCustom()], for: [slot(9)]), [:])
    }

    func testOldDataHasNoChoices() throws {
        let rule = prayers([maghrib: SlotCustom(mode: .alarm, challenge: AlarmChallenge())])
        let data = try JSONEncoder().encode(rule)
        XCTAssertEqual(try JSONDecoder().decode(AlarmRule.self, from: data), rule)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["slotCustom"] = nil
        let old = try JSONDecoder().decode(AlarmRule.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.slotCustom, [:])
        XCTAssertNil(old.partTaskID)
    }
}
