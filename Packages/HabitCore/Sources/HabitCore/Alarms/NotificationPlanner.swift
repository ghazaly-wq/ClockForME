import Foundation

/// One notification the app should have scheduled with the system.
public struct PlannedNotification: Equatable, Sendable {
    /// `alarm.<alarm id>.<yyyyMMddHHmm>` — stable, so planning twice yields the same ids.
    public let identifier: String
    public let alarmID: UUID
    public let fireDate: Date

    public init(identifier: String, alarmID: UUID, fireDate: Date) {
        self.identifier = identifier
        self.alarmID = alarmID
        self.fireDate = fireDate
    }
}

public enum NotificationPlanner {
    /// The system keeps at most 64 pending notifications; we plan 60 and keep a few spare.
    public static let defaultLimit = 60
    public static let defaultHorizonDays = 14

    /// The moment an alarm rings on `day`, or nil if it doesn't occur that day
    /// (or a prayer time is needed but unavailable). With several prayers: the earliest one.
    public static func fireDate(
        of alarm: AlarmRule,
        on day: DayKey,
        provider: PrayerTimeProviding?,
        calendar: Calendar
    ) -> Date? {
        fireDates(of: alarm, on: day, provider: provider, calendar: calendar).first
    }

    /// Every moment an alarm rings on `day`, earliest first: one per clock time for a clock alarm,
    /// one per chosen prayer for a prayer alarm. Empty when it doesn't occur that day
    /// (including after the routine's end day) or prayer times are unavailable.
    public static func fireDates(
        of alarm: AlarmRule,
        on day: DayKey,
        provider: PrayerTimeProviding?,
        calendar: Calendar
    ) -> [Date] {
        slotFires(of: alarm, on: day, provider: provider, calendar: calendar).map(\.date)
    }

    /// Every moment the alarm's task is due on `day`, earliest first: like `fireDates`, but including the small tasks
    /// that have an alarm of their own (at their own time) or none.
    public static func dueTimes(
        of alarm: AlarmRule, on day: DayKey, provider: PrayerTimeProviding?, calendar: Calendar
    ) -> [Date] {
        allSlotTimes(of: alarm, on: day, provider: provider, calendar: calendar).map { item in
            guard let own = alarm.custom(of: item.slot)?.time else { return item.date }
            let probe = AlarmRule(title: "", repetition: alarm.repetition, time: own)
            return fireDate(of: probe, on: day, provider: provider, calendar: calendar) ?? item.date
        }.sorted()
    }

    /// Like `fireDates`, with the slot (prayer or clock time) each moment belongs to. Earliest first.
    public static func slotFires(
        of alarm: AlarmRule,
        on day: DayKey,
        provider: PrayerTimeProviding?,
        calendar: Calendar
    ) -> [(slot: AlarmSlot, date: Date)] {
        // A small task with its own alarm (or none) isn't rung by the big task's alarm.
        allSlotTimes(of: alarm, on: day, provider: provider, calendar: calendar)
            .filter { alarm.custom(of: $0.slot)?.leavesParent != true }
    }

    private static func allSlotTimes(
        of alarm: AlarmRule,
        on day: DayKey,
        provider: PrayerTimeProviding?,
        calendar: Calendar
    ) -> [(slot: AlarmSlot, date: Date)] {
        guard alarm.repetition.occurs(on: day, calendar: calendar) else { return [] }
        if let end = alarm.endDay, day > end { return [] }
        var result: [(slot: AlarmSlot, date: Date)] = []
        switch alarm.time {
        case .clock:
            for slot in alarm.slots {
                guard case .clock(let clock) = slot,
                      let date = calendar.date(from: DateComponents(
                        year: day.year, month: day.month, day: day.day, hour: clock.hour, minute: clock.minute))
                else { continue }
                result.append((slot, date))
            }
        case let .prayer(_, direction, hours, minutes):
            guard let times = provider?.times(for: day, calendar: calendar) else { return [] }
            let offset = TimeInterval(max(hours, 0) * 3600 + max(minutes, 0) * 60)
            for slot in alarm.slots {
                guard case .prayer(let prayer) = slot, let base = times[prayer] else { continue }
                result.append((slot, direction == .before ? base.addingTimeInterval(-offset) : base.addingTimeInterval(offset)))
            }
        }
        return result.sorted { $0.date < $1.date }
    }

    /// Identifies "this alarm on this day" for `plan(... skipping:)`.
    public static func doneKey(alarmID: UUID, day: DayKey) -> String {
        "\(alarmID.uuidString)|\(day.isoString)"
    }

    /// Identifies one time of an alarm on a day (its small task is done, so only that ring is skipped).
    public static func doneKey(alarmID: UUID, day: DayKey, slot: AlarmSlot) -> String {
        doneKey(alarmID: alarmID, day: day, slotKey: slot.key)
    }

    /// Same as `doneKey(alarmID:day:slot:)` from a stored `AlarmSlot.key`.
    public static func doneKey(alarmID: UUID, day: DayKey, slotKey: String) -> String {
        doneKey(alarmID: alarmID, day: day) + "|" + slotKey
    }

    /// The next notifications to schedule, soonest first: enabled alarms within
    /// `days` days from `now`, capped at `limit`.
    ///
    /// `skipping` holds `doneKey`s of alarm/day pairs whose linked task is already done, so that day's rings are
    /// left out (a task you finished early shouldn't ring later).
    ///
    /// `delivering` keeps only the rings that arrive that way; `quiet` turns the ringing ones inside it into
    /// notifications. Decided for each ring, and before the limit, so the kept ones aren't crowded out.
    public static func plan(
        alarms: [AlarmRule],
        from now: Date,
        days: Int = defaultHorizonDays,
        limit: Int = defaultLimit,
        provider: PrayerTimeProviding?,
        calendar: Calendar,
        skipping: Set<String> = [],
        delivering: AlarmDelivery? = nil,
        quiet: QuietSchedule? = nil
    ) -> [PlannedNotification] {
        let enabled = alarms.filter(\.isEnabled)
        guard !enabled.isEmpty, days > 0, limit > 0 else { return [] }

        let today = DayKey(date: now, calendar: calendar)
        var result: [PlannedNotification] = []
        // Start one day early: "30 min after Isha" can land after midnight of the next day.
        for offset in -1..<days {
            guard let day = today.adding(days: offset, calendar: calendar) else { continue }
            for alarm in enabled {
                if !skipping.isEmpty, skipping.contains(doneKey(alarmID: alarm.id, day: day)) { continue }
                for (slot, fire) in slotFires(of: alarm, on: day, provider: provider, calendar: calendar) where fire > now {
                    if !skipping.isEmpty, skipping.contains(doneKey(alarmID: alarm.id, day: day, slot: slot)) { continue }
                    if let delivering {
                        let actual = quiet?.delivery(of: alarm, at: fire, provider: provider, calendar: calendar) ?? alarm.delivery
                        guard actual == delivering else { continue }
                    }
                    result.append(PlannedNotification(
                        identifier: "alarm.\(alarm.id.uuidString).\(stamp(fire, calendar: calendar))",
                        alarmID: alarm.id,
                        fireDate: fire
                    ))
                }
            }
        }
        result.sort { ($0.fireDate, $0.identifier) < ($1.fireDate, $1.identifier) }
        return Array(result.prefix(limit))
    }

    static func stamp(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        func pad(_ n: Int?, _ w: Int) -> String {
            let s = String(n ?? 0)
            return String(repeating: "0", count: max(0, w - s.count)) + s
        }
        return pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2) + pad(c.hour, 2) + pad(c.minute, 2)
    }
}
