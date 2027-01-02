import Foundation

/// Something on screen the tour points at.
public enum TourTarget: String, CaseIterable, Sendable {
    case tasksTab, alarmsTab, achievementsTab, pagesTab
    case addButton, settingsButton
    case taskName, repetition, alarmSwitch, timeKind, saveButton
    case taskCheck, todayCard
}

/// Something the owner did. Events a step doesn't wait for are ignored, so tapping elsewhere can't break the tour.
public enum TourEvent: Equatable, Sendable {
    /// The tour's own button ("يلا", "التالي").
    case next
    case opened(TourTarget)
    case editorOpened, editorClosed
    case weeklyChosen, alarmOn, prayerChosen
    case taskCreated, taskCompleted
}

public enum TourStep: Int, CaseIterable, Sendable {
    case hello, openTasks
    case addTask, nameTask, repeatTask, saveTask, completeTask, seeProgress
    case addAlarmTask, nameAlarmTask, turnAlarmOn, chooseTime, saveAlarmTask
    case openAlarms, openAchievements, openPages, settings

    public var target: TourTarget? {
        switch self {
        case .hello: return nil
        case .openTasks: return .tasksTab
        case .addTask, .addAlarmTask: return .addButton
        case .nameTask, .nameAlarmTask: return .taskName
        case .repeatTask: return .repetition
        case .saveTask, .saveAlarmTask: return .saveButton
        case .completeTask: return .taskCheck
        case .seeProgress: return .todayCard
        case .turnAlarmOn: return .alarmSwitch
        case .chooseTime: return .timeKind
        case .openAlarms: return .alarmsTab
        case .openAchievements: return .achievementsTab
        case .openPages: return .pagesTab
        case .settings: return .settingsButton
        }
    }

    /// What moves the tour on.
    public var waitsFor: [TourEvent] {
        switch self {
        case .hello, .seeProgress, .settings, .nameTask, .nameAlarmTask: return [.next]
        case .openTasks: return [.opened(.tasksTab)]
        case .addTask, .addAlarmTask: return [.editorOpened]
        case .repeatTask: return [.weeklyChosen]
        case .saveTask, .saveAlarmTask: return [.taskCreated]
        case .completeTask: return [.taskCompleted]
        case .turnAlarmOn: return [.alarmOn]
        // Following a prayer is offered, not required.
        case .chooseTime: return [.prayerChosen, .next]
        case .openAlarms: return [.opened(.alarmsTab)]
        case .openAchievements: return [.opened(.achievementsTab)]
        case .openPages: return [.opened(.pagesTab)]
        }
    }

    /// Happens inside the task editor, which is a sheet over everything else.
    public var isInEditor: Bool {
        switch self {
        case .nameTask, .repeatTask, .saveTask, .nameAlarmTask, .turnAlarmOn, .chooseTime, .saveAlarmTask: return true
        default: return false
        }
    }

    /// Where to go on from when the editor (or the app) was closed during this step.
    public var resumePoint: TourStep {
        guard isInEditor else { return self }
        return rawValue < TourStep.addAlarmTask.rawValue ? .addTask : .addAlarmTask
    }
}

/// The order of the first-run tour. Pure: the app reports events and shows `step`.
public struct TourScript: Equatable, Sendable {
    /// Nil once the tour is over.
    public private(set) var step: TourStep?

    public init(step: TourStep? = .hello) { self.step = step }

    /// Whether the event moved the tour.
    @discardableResult
    public mutating func handle(_ event: TourEvent) -> Bool {
        guard let current = step else { return false }
        if event == .editorClosed {
            guard current.isInEditor else { return false }
            step = current.resumePoint
            return true
        }
        // Saving early (before the later editor steps) is as good as saving when asked.
        if event == .taskCreated, current.isInEditor {
            step = current.rawValue < TourStep.addAlarmTask.rawValue ? .completeTask : .openAlarms
            return true
        }
        guard current.waitsFor.contains(event) else { return false }
        step = TourStep(rawValue: current.rawValue + 1)
        return true
    }

    public mutating func skip() { step = nil }
}
