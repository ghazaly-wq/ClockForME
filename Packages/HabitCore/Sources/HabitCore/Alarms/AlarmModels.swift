import Foundation

/// When an alarm rings on a day it occurs.
public enum TimeSpec: Codable, Equatable, Sendable {
    /// A plain clock time.
    case clock(hour: Int, minute: Int)
    /// Relative to a prayer: `hours` + `minutes` before or after it.
    case prayer(Prayer, Direction, hours: Int, minutes: Int)

    public var isPrayerBased: Bool {
        if case .prayer = self { return true }
        return false
    }
}

/// A plain time of day (an alarm's extra clock times).
public struct ClockTime: Codable, Hashable, Comparable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    public static func < (a: ClockTime, b: ClockTime) -> Bool { (a.hour, a.minute) < (b.hour, b.minute) }
}

/// One of the times an alarm rings at each day: a prayer (with the alarm's offset) or a clock time.
/// With "each time is a small task" on, each slot has its own small task, found by `key`.
public enum AlarmSlot: Hashable, Sendable {
    case prayer(Prayer)
    case clock(ClockTime)

    /// Stable text id: "prayer.fajr", "clock.07:30".
    public var key: String {
        switch self {
        case .prayer(let prayer): return "prayer." + prayer.rawValue
        case .clock(let time):
            let h = time.hour < 10 ? "0\(time.hour)" : "\(time.hour)"
            let m = time.minute < 10 ? "0\(time.minute)" : "\(time.minute)"
            return "clock.\(h):\(m)"
        }
    }
}

/// How an alarm reaches the owner.
public enum AlarmDelivery: String, Codable, CaseIterable, Equatable, Sendable {
    /// A real alarm: covers the screen and rings (AlarmKit).
    case alarm
    /// Only a notification: a banner and a sound, no ringing screen.
    case notification
}

/// An alarm definition (the app stores it in SwiftData; this is the pure form).
public struct AlarmRule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var note: String
    public var isEnabled: Bool
    public var repetition: Repetition
    public var time: TimeSpec
    public var isMainTask: Bool
    /// Set when the alarm belongs to a custom page (stopping it opens that page).
    public var linkedPageID: UUID?
    /// More prayers that ring with the same before/after offset as `time` (which must then be prayer-based).
    public var extraPrayers: [Prayer]
    /// Last day a weekly/monthly routine still rings (inclusive). `nil` = never ends.
    public var endDay: DayKey?
    /// A ringing alarm (default) or just a notification.
    public var delivery: AlarmDelivery
    /// What must be done before the alarm stops ringing; nil = a normal alarm.
    public var challenge: AlarmChallenge?
    /// Where the stop button leads instead of this app; nil = this app.
    public var stopDestination: StopDestination?
    /// More clock times the alarm rings at each day (when `time` is a clock time).
    public var extraClockTimes: [ClockTime]
    /// Main-task alarm with several times: each time (each prayer or clock time) is a small task inside the
    /// linked task, so the task is done when all of them are, and each ring is skipped once its own part is done.
    public var splitIntoParts: Bool
    /// With `splitIntoParts`: the owner's choices for each time, by `AlarmSlot.key`.
    public var slotCustom: [String: SlotCustom]
    /// Set on the alarm of one small task (it is made from `SlotCustom`, never edited directly).
    public var partTaskID: UUID?

    public init(
        id: UUID = UUID(),
        title: String,
        note: String = "",
        isEnabled: Bool = true,
        repetition: Repetition,
        time: TimeSpec,
        isMainTask: Bool = false,
        linkedPageID: UUID? = nil,
        extraPrayers: [Prayer] = [],
        endDay: DayKey? = nil,
        delivery: AlarmDelivery = .alarm,
        challenge: AlarmChallenge? = nil,
        stopDestination: StopDestination? = nil,
        extraClockTimes: [ClockTime] = [],
        splitIntoParts: Bool = false,
        slotCustom: [String: SlotCustom] = [:],
        partTaskID: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.note = note
        self.isEnabled = isEnabled
        self.repetition = repetition
        self.time = time
        self.isMainTask = isMainTask
        self.linkedPageID = linkedPageID
        self.extraPrayers = extraPrayers
        self.endDay = endDay
        self.delivery = delivery
        self.challenge = challenge
        self.stopDestination = stopDestination
        self.extraClockTimes = extraClockTimes
        self.splitIntoParts = splitIntoParts
        self.slotCustom = slotCustom
        self.partTaskID = partTaskID
    }

    /// Belongs to a task, so stopping it opens the Tasks page.
    public var opensTasks: Bool { isMainTask || partTaskID != nil }

    /// The choices that apply to a slot (none unless each time is a small task).
    public func custom(of slot: AlarmSlot) -> SlotCustom? {
        splitIntoParts && slots.count > 1 ? slotCustom[slot.key] : nil
    }

    /// A ringing alarm that must be stopped with a challenge (a notification can't ask for one).
    public var hasChallenge: Bool { delivery == .alarm && challenge != nil }

    /// A challenge or a destination only makes sense for a ringing alarm.
    public var usesStopOverride: Bool {
        delivery == .alarm && (challenge != nil || stopDestination?.isValid == true)
    }

    /// Part of the alarm's fingerprint: changes when the challenge or the destination changes.
    public var stopOverrideFingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let challengeText = challenge.flatMap { try? encoder.encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let destinationText = stopDestination.flatMap { try? encoder.encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return challengeText + "|" + destinationText
    }

    /// Every prayer this alarm follows, the main one first. Empty for clock alarms.
    public var prayers: [Prayer] {
        guard case let .prayer(first, _, _, _) = time else { return [] }
        return [first] + extraPrayers.filter { $0 != first }
    }

    /// Every time the alarm rings at each day, earliest kind first: its prayers in prayer order, or its clock
    /// times sorted. One slot for an ordinary alarm.
    public var slots: [AlarmSlot] {
        switch time {
        case .prayer:
            let chosen = Set(prayers)
            return Prayer.allCases.filter { chosen.contains($0) }.map { .prayer($0) }
        case let .clock(hour, minute):
            let all = Set([ClockTime(hour: hour, minute: minute)] + extraClockTimes)
            return all.sorted().map { .clock($0) }
        }
    }

    /// The time of one slot on its own (a prayer keeps the alarm's offset).
    public func time(of slot: AlarmSlot) -> TimeSpec {
        switch (slot, time) {
        case let (.prayer(prayer), .prayer(_, direction, hours, minutes)):
            return .prayer(prayer, direction, hours: hours, minutes: minutes)
        case let (.clock(clock), _):
            return .clock(hour: clock.hour, minute: clock.minute)
        case (.prayer, .clock):
            return time
        }
    }

    /// Small tasks per time only make sense for a main-task alarm that rings more than once a day.
    public var makesParts: Bool { splitIntoParts && isMainTask && slots.count > 1 }

    private enum CodingKeys: String, CodingKey {
        case id, title, note, isEnabled, repetition, time, isMainTask, linkedPageID, extraPrayers, endDay, delivery, challenge, stopDestination
        case extraClockTimes, splitIntoParts, slotCustom, partTaskID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        note = try c.decode(String.self, forKey: .note)
        isEnabled = try c.decode(Bool.self, forKey: .isEnabled)
        repetition = try c.decode(Repetition.self, forKey: .repetition)
        time = try c.decode(TimeSpec.self, forKey: .time)
        isMainTask = try c.decode(Bool.self, forKey: .isMainTask)
        linkedPageID = try c.decodeIfPresent(UUID.self, forKey: .linkedPageID)
        extraPrayers = try c.decodeIfPresent([Prayer].self, forKey: .extraPrayers) ?? []
        endDay = try c.decodeIfPresent(DayKey.self, forKey: .endDay)
        delivery = try c.decodeIfPresent(AlarmDelivery.self, forKey: .delivery) ?? .alarm
        challenge = try c.decodeIfPresent(AlarmChallenge.self, forKey: .challenge)
        stopDestination = try c.decodeIfPresent(StopDestination.self, forKey: .stopDestination)
        extraClockTimes = try c.decodeIfPresent([ClockTime].self, forKey: .extraClockTimes) ?? []
        splitIntoParts = try c.decodeIfPresent(Bool.self, forKey: .splitIntoParts) ?? false
        slotCustom = try c.decodeIfPresent([String: SlotCustom].self, forKey: .slotCustom) ?? [:]
        partTaskID = try c.decodeIfPresent(UUID.self, forKey: .partTaskID)
    }
}
