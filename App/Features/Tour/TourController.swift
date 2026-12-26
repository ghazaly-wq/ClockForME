import HabitCore
import Observation
import SwiftUI
import UIKit

/// Runs the first-run tour: holds the current step, where its targets are on screen, and what the owner did.
@MainActor
@Observable
final class TourController {
    private(set) var script = TourScript(step: nil)
    /// Where each target is, in window coordinates.
    private(set) var frames: [TourTarget: CGRect] = [:]
    /// A suggested name the owner tapped; the task editor takes it.
    var pickedName: String?
    /// The task editor has a name typed.
    var hasName = false
    /// The task made in the tour, so the right row is pointed at.
    var createdTaskID: UUID?
    private var isEditorOpen = false
    private var endsWithQuestion = false

    private unowned let router: AppRouter
    private static let stepKey = "tourStep"
    private static let seenKey = "tourSeen"

    init(router: AppRouter) { self.router = router }

    var step: TourStep? { script.step }
    var isRunning: Bool { script.step != nil }

    // MARK: - Start and end

    /// At launch: starts for someone new, goes on after the app was closed in the middle, and stays away from
    /// anyone who already has data.
    func startIfNeeded(hasData: Bool) {
        let defaults = UserDefaults.standard
        guard !isRunning, !defaults.bool(forKey: Self.seenKey) else { return }
        if let saved = defaults.object(forKey: Self.stepKey) as? Int, let step = TourStep(rawValue: saved) {
            begin(at: step.resumePoint)
        } else if hasData {
            defaults.set(true, forKey: Self.seenKey)
        } else {
            begin(at: .hello)
        }
    }

    func restart() { begin(at: .hello) }

    private func begin(at step: TourStep) {
        createdTaskID = nil
        pickedName = nil
        router.holdsCelebrations = true
        if step == .hello { router.selectedTab = .home }
        else if step.rawValue <= TourStep.saveAlarmTask.rawValue, step != .openTasks { router.selectedTab = .tasks }
        script = TourScript(step: step)
        stepChanged()
    }

    func skip() {
        script.skip()
        ended()
    }

    private func ended() {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        UserDefaults.standard.removeObject(forKey: Self.stepKey)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        // An alert can't appear over the editor: ask once it is closed.
        if isEditorOpen { endsWithQuestion = true } else { router.tourEnded() }
    }

    // MARK: - Events

    func report(_ event: TourEvent) {
        if event == .editorOpened { isEditorOpen = true }
        if event == .editorClosed {
            isEditorOpen = false
            if endsWithQuestion {
                endsWithQuestion = false
                router.tourEnded()
            }
        }
        guard isRunning, script.handle(event) else { return }
        stepChanged()
    }

    private func stepChanged() {
        guard let step = script.step else { return ended() }
        UserDefaults.standard.set(step.rawValue, forKey: Self.stepKey)
        if step != .nameTask, step != .nameAlarmTask {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        AccessibilityNotification.Announcement(TourText.message(for: step)).post()
        // A tab opened earlier than it was asked for counts.
        if case .opened(let target)? = step.waitsFor.first, target == router.selectedTab.tourTarget { report(.opened(target)) }
    }

    // MARK: - Targets

    func setFrame(_ frame: CGRect, of target: TourTarget) {
        guard frames[target] != frame else { return }
        frames[target] = frame
    }
}

extension AppTab {
    var tourTarget: TourTarget? {
        switch self {
        case .home: return nil
        case .tasks: return .tasksTab
        case .alarms: return .alarmsTab
        case .achievements: return .achievementsTab
        case .pages: return .pagesTab
        }
    }
}

private struct TourTargetModifier: ViewModifier {
    let target: TourTarget?
    @Environment(TourController.self) private var tour: TourController?

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if let target { tour?.setFrame(frame, of: target) }
        }
    }
}

extension View {
    /// Lets the tour point at this view (nil = not a target).
    func tourTarget(_ target: TourTarget?) -> some View { modifier(TourTargetModifier(target: target)) }

    /// Draws the tour over this view. The task editor needs its own, because a sheet covers the main one.
    func tourHost(isEditor: Bool) -> some View { overlay { TourOverlay(isEditor: isEditor) } }
}
