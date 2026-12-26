import Foundation

/// A daily span ("from - to") in which ringing alarms arrive as plain notifications.
public struct QuietWindow: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var isEnabled: Bool
    /// Days the window starts on (one that passes midnight ends the next day).
    public var weekdays: Set<Weekday>
    public var start: TimeSpec
    public var end: TimeSpec

    public init(
        id: UUID = UUID(), name: String = "", isEnabled: Bool = true,
        weekdays: Set<Weekday> = Set(Weekday.allCases), start: TimeSpec, end: TimeSpec
    ) {
        self.id = id; self.name = name; self.isEnabled = isEnabled
        self.weekdays = weekdays; self.start = start; self.end = end
    }

    private enum CodingKeys: String, CodingKey { case id, name, isEnabled, weekdays, start, end }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        weekdays = try c.decodeIfPresent(Set<Weekday>.self, forKey: .weekdays) ?? Set(Weekday.allCases)
        start = try c.decode(TimeSpec.self, forKey: .start)
        end = try c.decode(TimeSpec.self, forKey: .end)
    }

    public var isPrayerBased: Bool { start.isPrayerBased || end.isPrayerBased }

    /// `start ..< end`. An end at or before the start belongs to the next day. Nil when the window doesn't start
    /// that day, or needs prayer times that are unavailable.
    public func range(startingOn day: DayKey, provider: PrayerTimeProviding?, calendar: Calendar) -> Range<Date>? {
        guard let weekday = day.weekday(calendar: calendar), weekdays.contains(weekday),
              let from = Self.moment(start, on: day, provider: provider, calendar: calendar),
              var to = Self.moment(end, on: day, provider: provider, calendar: calendar) else { return nil }
        if to <= from {
            guard let next = day.adding(days: 1, calendar: calendar),
                  let later = Self.moment(end, on: next, provider: provider, calendar: calendar) else { return nil }
            to = later
        }
        return to > from ? from..<to : nil
    }

    private static func moment(_ time: TimeSpec, on day: DayKey, provider: PrayerTimeProviding?, calendar: Calendar) -> Date? {
        NotificationPlanner.fireDate(
            of: AlarmRule(title: "", repetition: .daily, time: time), on: day, provider: provider, calendar: calendar
        )
    }
}

/// "Do not disturb": a switch, plus windows that turn it on by themselves. While it is on, ringing alarms arrive as
/// notifications. The alarms themselves are never changed, so everything rings again once it is off.
public struct QuietSchedule: Codable, Equatable, Sendable {
    public var manualOn: Bool
    public var windows: [QuietWindow]

    public init(manualOn: Bool = false, windows: [QuietWindow] = []) {
        self.manualOn = manualOn
        self.windows = windows
    }

    private enum CodingKeys: String, CodingKey { case manualOn, windows }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        manualOn = try c.decodeIfPresent(Bool.self, forKey: .manualOn) ?? false
        windows = try c.decodeIfPresent([QuietWindow].self, forKey: .windows) ?? []
    }

    /// Whether it can ever silence anything.
    public var isInUse: Bool { manualOn || windows.contains(where: \.isEnabled) }

    public func isQuiet(at date: Date, provider: PrayerTimeProviding?, calendar: Calendar) -> Bool {
        manualOn || activeWindow(at: date, provider: provider, calendar: calendar) != nil
    }

    /// The window that covers `date`, if any.
    public func activeWindow(at date: Date, provider: PrayerTimeProviding?, calendar: Calendar) -> QuietWindow? {
        let day = DayKey(date: date, calendar: calendar)
        // Two days back: an offset from Isha can start after midnight and still run past the next one.
        return windows.first { window in
            window.isEnabled && (-2...1).contains { offset in
                guard let startDay = day.adding(days: offset, calendar: calendar),
                      let range = window.range(startingOn: startDay, provider: provider, calendar: calendar) else { return false }
                return range.contains(date)
            }
        }
    }

    /// How a ring at `date` reaches the owner.
    public func delivery(of alarm: AlarmRule, at date: Date, provider: PrayerTimeProviding?, calendar: Calendar) -> AlarmDelivery {
        guard alarm.delivery == .alarm else { return .notification }
        return isQuiet(at: date, provider: provider, calendar: calendar) ? .notification : .alarm
    }

    // MARK: - Stored as text (settings and backups hold no raw data)

    public init(storedText: String) {
        self = (try? JSONDecoder().decode(QuietSchedule.self, from: Data(storedText.utf8))) ?? QuietSchedule()
    }

    public var storedText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
