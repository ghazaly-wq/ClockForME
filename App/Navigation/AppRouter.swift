import HabitCore
import Observation
import SwiftUI

struct LevelUpInfo: Identifiable, Equatable {
    let id = UUID()
    let level: Int
    let title: LevelTitle
    /// What this level opened in "gradual start".
    var opened: [AppFeature] = []
    var endedGradual = false
}

struct UnlockInfo: Identifiable {
    let id = UUID()
    let achievements: [AchievementDef]
}

/// A challenge that has to be done now; shown full screen until it is completed.
struct ActiveChallenge: Identifiable, Equatable {
    /// The ring's key (`alarm.<id>.<yyyyMMddHHmm>`).
    let id: String
    let alarmID: UUID
    let title: String
    let challenge: AlarmChallenge
    let destination: StopDestination?
    /// After this moment the chain has stopped ringing and the screen can be closed without finishing.
    let expiresAt: Date
    let showTasks: Bool
    let pageID: UUID?
}

enum AchievementsSegment: String, CaseIterable {
    case achievements, rewards, shop
}

/// Where the user is in the app, plus celebrations waiting to be shown.
/// Deep links (`habits://...`) will drive this later.
@MainActor
@Observable
final class AppRouter {
    var selectedTab: AppTab = .home
    var showSettings = false
    var showDayComplete = false
    /// The list of what "gradual start" opens.
    var showGradual = false
    /// A short message at the top of whatever is on screen.
    private(set) var toastTask: Task<Void, Never>?
    var toast: ToastInfo?
    var levelUp: LevelUpInfo?
    var unlock: UnlockInfo?
    /// Kept in the router so it survives a theme change rebuilding the views.
    var achievementsSegment: AchievementsSegment = .achievements
    /// A custom page to open on the "صفحاتي" tab (set by alarms, tasks and links).
    var openPageID: UUID?
    /// Set when an alarm's stop button opened the app (`OpenHabitsIntent`); the app then checks whether that ring
    /// has a challenge or a destination waiting.
    var alarmStoppedAt: Date?
    /// The challenge on screen right now, if any.
    var activeChallenge: ActiveChallenge?
    private var pendingLevelUp: LevelUpInfo?
    /// "هل تريد تفعيل البدء بالتدريج؟", asked when the tour ends.
    var askGradual = false
    /// During the tour celebrations wait, so they don't cover it.
    var holdsCelebrations = false
    private var heldAchievements: [AchievementDef] = []
    private var heldLevel: ProgressSummary?
    private var heldDayComplete = false

    func celebrate(_ outcome: CompletionOutcome) {
        // One sound per completion, the biggest moment wins: day complete > achievement / level up > task done.
        if outcome.completedDay {
            SoundEffects.shared.play(.dayComplete)
        } else if !outcome.newAchievements.isEmpty || outcome.newLevel != nil {
            SoundEffects.shared.play(.achievement)
        } else if outcome.didComplete {
            SoundEffects.shared.play(.taskDone)
        }
        if outcome.didComplete { AppEnvironment.shared.tour.report(.taskCompleted) }
        if outcome.completedDay {
            if holdsCelebrations { heldDayComplete = true } else { celebrateDay() }
        }
        show(achievements: outcome.newAchievements, newLevel: outcome.newLevel)
    }

    private func celebrateDay() {
        showDayComplete = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.showDayComplete = false
        }
    }

    /// The tour is over (finished or skipped): offer gradual start, then show what was held back.
    func tourEnded() {
        let access = GradualStore.load()
        let level = GradualLevel.current(context: AppEnvironment.shared.container.mainContext)
        if !access.isOn, level < GradualAccess.finalLevel {
            askGradual = true
        } else {
            releaseCelebrations()
        }
    }

    func answerGradual(_ yes: Bool) {
        if yes {
            var access = GradualStore.load()
            access.start(level: GradualLevel.current(context: AppEnvironment.shared.container.mainContext))
            GradualStore.save(access)
        }
        releaseCelebrations()
    }

    private func releaseCelebrations() {
        holdsCelebrations = false
        let achievements = heldAchievements, level = heldLevel, day = heldDayComplete
        (heldAchievements, heldLevel, heldDayComplete) = ([], nil, false)
        Task { [weak self] in
            // Lets the question finish closing.
            try? await Task.sleep(for: .milliseconds(600))
            if day { self?.celebrateDay() }
            self?.show(achievements: achievements, newLevel: level)
        }
    }

    /// Achievements first; a level-up that came with them waits until that sheet is closed.
    func present(achievements: [AchievementDef], newLevel: ProgressSummary?) {
        if !achievements.isEmpty || newLevel != nil { SoundEffects.shared.play(.achievement) }
        show(achievements: achievements, newLevel: newLevel)
    }

    private func show(achievements: [AchievementDef], newLevel: ProgressSummary?) {
        if holdsCelebrations {
            heldAchievements += achievements
            heldLevel = newLevel ?? heldLevel
            return
        }
        let info = newLevel.map { summary -> LevelUpInfo in
            let change = GradualStore.reach(level: summary.level)
            return LevelUpInfo(
                level: summary.level, title: summary.title, opened: change.opened, endedGradual: change.finished
            )
        }
        if !achievements.isEmpty {
            pendingLevelUp = info
            unlock = UnlockInfo(achievements: achievements)
        } else if let info {
            levelUp = info
        }
    }

    func showToast(_ text: String, symbol: String) {
        let info = ToastInfo(text: text, symbol: symbol)
        toast = info
        AccessibilityNotification.Announcement(text).post()
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled, self?.toast?.id == info.id { self?.toast = nil }
        }
    }

    /// Tapping something "gradual start" hasn't opened yet.
    func showLocked(_ feature: AppFeature) {
        let digits = DigitStyle(storedValue: UserDefaults.standard.string(forKey: SettingsKey.digitStyle) ?? "")
        showToast(LockedText.message(feature, digits: digits), symbol: "lock.fill")
    }

    func unlockSheetClosed() {
        if let info = pendingLevelUp {
            pendingLevelUp = nil
            levelUp = info
        }
    }
}
