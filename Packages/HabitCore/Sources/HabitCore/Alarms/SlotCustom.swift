import Foundation

/// The owner's own choices for one small task of a big task. Everything left alone follows the big task.
public struct SlotCustom: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// The way the big task's alarm does it (a typed small task then has no alarm of its own).
        case inherit
        case alarm
        case notification
        /// No ring and no notification.
        case silent
    }

    public var mode: Mode
    /// Name instead of the prayer or the time. Unused for a typed small task (its name is its own).
    public var title: String?
    public var note: String?
    /// Its own time. Nil = the big task's time for this slot.
    public var time: TimeSpec?
    public var challenge: AlarmChallenge?
    public var stopDestination: StopDestination?
    public var blocksApps: Bool

    public init(
        mode: Mode = .inherit, title: String? = nil, note: String? = nil, time: TimeSpec? = nil,
        challenge: AlarmChallenge? = nil, stopDestination: StopDestination? = nil, blocksApps: Bool = false
    ) {
        self.mode = mode; self.title = title; self.note = note; self.time = time
        self.challenge = challenge; self.stopDestination = stopDestination; self.blocksApps = blocksApps
    }

    private enum CodingKeys: String, CodingKey { case mode, title, note, time, challenge, stopDestination, blocksApps }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? .inherit
        title = try c.decodeIfPresent(String.self, forKey: .title)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        time = try c.decodeIfPresent(TimeSpec.self, forKey: .time)
        challenge = try c.decodeIfPresent(AlarmChallenge.self, forKey: .challenge)
        stopDestination = try c.decodeIfPresent(StopDestination.self, forKey: .stopDestination)
        blocksApps = try c.decodeIfPresent(Bool.self, forKey: .blocksApps) ?? false
    }

    private static func text(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Same choices without empty texts.
    public var cleaned: SlotCustom {
        var copy = self
        copy.title = Self.text(title)
        copy.note = Self.text(note)
        return copy
    }

    public var isDefault: Bool { cleaned == SlotCustom() }

    /// Needs an alarm of its own, so the big task's alarm leaves this time to it.
    public var hasOwnAlarm: Bool {
        switch mode {
        case .alarm, .notification: return true
        case .silent: return false
        case .inherit: return time != nil || Self.text(note) != nil || blocksApps
        }
    }

    /// The big task's alarm doesn't ring for this time.
    public var leavesParent: Bool { mode == .silent || hasOwnAlarm }

    /// The alarm of a small task, or nil when it has none of its own.
    /// - Parameters:
    ///   - parent: the big task's alarm (nil when it has none).
    ///   - slotTime: the time the big task's alarm gives it (nil for a typed small task, which must have its own).
    public func alarmRule(
        id: UUID, partID: UUID, title: String, repetition: Repetition, endDay: DayKey?,
        isEnabled: Bool, parent: AlarmRule?, slotTime: TimeSpec?
    ) -> AlarmRule? {
        guard hasOwnAlarm, let time = time ?? slotTime else { return nil }
        if mode == .inherit && (parent == nil || slotTime == nil) { return nil }
        let inherits = mode == .inherit
        return AlarmRule(
            id: id, title: title, note: Self.text(note) ?? (inherits ? parent?.note ?? "" : ""), isEnabled: isEnabled,
            repetition: repetition, time: time, isMainTask: false, linkedPageID: parent?.linkedPageID, endDay: endDay,
            delivery: inherits ? parent?.delivery ?? .alarm : (mode == .alarm ? .alarm : .notification),
            challenge: inherits ? parent?.challenge : challenge,
            stopDestination: inherits ? parent?.stopDestination : (stopDestination?.isValid == true ? stopDestination : nil),
            partTaskID: partID
        )
    }

    // MARK: - Choices of an alarm's times, by `AlarmSlot.key`

    /// When one clock time was changed to another, its choices move with it.
    public static func moved(_ all: [String: SlotCustom], from old: [AlarmSlot], to new: [AlarmSlot]) -> [String: SlotCustom] {
        let gone = Set(old.map(\.key)).subtracting(new.map(\.key))
        let added = Set(new.map(\.key)).subtracting(old.map(\.key))
        guard gone.count == 1, added.count == 1, let from = gone.first, let to = added.first,
              from.hasPrefix("clock."), to.hasPrefix("clock."), let custom = all[from] else { return all }
        var result = all
        result[from] = nil
        result[to] = custom
        return result
    }

    /// Only real choices, and only for times the alarm still has.
    public static func kept(_ all: [String: SlotCustom], for slots: [AlarmSlot]) -> [String: SlotCustom] {
        let keys = Set(slots.map(\.key))
        return all.filter { keys.contains($0.key) && !$0.value.isDefault }.mapValues(\.cleaned)
    }
}
