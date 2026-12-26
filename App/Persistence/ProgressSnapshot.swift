import Foundation
import HabitCore
import SwiftData

extension Calendar {
    /// Gregorian, week starts on Sunday, device time zone.
    static var app: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        calendar.timeZone = TimeZone.current
        return calendar
    }
}

/// The saved things that change XP and points on top of the history:
/// unlocked achievements (bonus) and what was spent (shop purchases, claimed point rewards).
struct ProgressExtras {
    var unlockedIDs: Set<String> = []
    var spentPoints = 0
    var pagesCreated = 0
    var pageSessions = 0

    static let zero = ProgressExtras()

    init(unlockedIDs: Set<String> = [], spentPoints: Int = 0) {
        self.unlockedIDs = unlockedIDs
        self.spentPoints = spentPoints
    }

    init(
        unlocks: [AchievementUnlockRecord], purchases: [PurchaseRecord], rewards: [RewardRecord],
        pages: [PageRecord] = [], finishedSessions: Int = 0
    ) {
        unlockedIDs = Set(unlocks.map(\.achievementID))
        spentPoints = purchases.reduce(0) { $0 + $1.price } + rewards.reduce(0) { $0 + $1.claimedCost }
        pagesCreated = pages.filter { !$0.isTemplate }.count
        pageSessions = finishedSessions
    }

    @MainActor
    static func load(context: ModelContext) -> ProgressExtras {
        let unlocks = (try? context.fetch(FetchDescriptor<AchievementUnlockRecord>())) ?? []
        let purchases = (try? context.fetch(FetchDescriptor<PurchaseRecord>())) ?? []
        let rewards = (try? context.fetch(FetchDescriptor<RewardRecord>())) ?? []
        let pages = (try? context.fetch(FetchDescriptor<PageRecord>())) ?? []
        return ProgressExtras(
            unlocks: unlocks, purchases: purchases, rewards: rewards, pages: pages,
            finishedSessions: SessionCounter.count(context: context)
        )
    }
}

/// Everything the UI shows about progress, computed from stored tasks and completions
/// by the pure rules in HabitCore. Nothing here is saved, so it can never go stale.
struct ProgressSnapshot {
    let today: DayKey
    let todayMain: DayProgress
    let streak: StreakResult
    /// Level, XP and points including achievement bonuses and spending.
    let summary: ProgressSummary
    /// Level and XP from history only (what achievement rules look at).
    let baseSummary: ProgressSummary
    let history: HistoryStats
    let progressByDay: [DayKey: DayProgress]
    let completedTasks: Int
    let unlockedIDs: Set<String>
    let secondaryCompleted: Int
    let timing: AchievementTiming.Counts
    let pagesCreated: Int
    let pageSessions: Int

    var achievementStats: AchievementStats {
        AchievementStats(
            completedTasks: completedTasks,
            completeDays: streak.completeDays,
            currentStreak: streak.current,
            bestStreak: streak.best,
            longestCompleteRun: history.longestCompleteRun,
            comebacks: history.comebacks,
            baseLevel: baseSummary.level,
            secondaryTasks: secondaryCompleted,
            biggestCompleteDay: history.biggestCompleteDay,
            earlyBirdDays: timing.earlyBirdDays,
            nightFinisherDays: timing.nightFinisherDays,
            pagesCreated: pagesCreated,
            pageSessions: pageSessions
        )
    }

    var rewardContext: RewardContext {
        RewardContext(
            level: summary.level,
            bestStreak: streak.best,
            totalTasks: completedTasks,
            perfectDays: streak.completeDays,
            unlockedAchievements: unlockedIDs,
            pointsBalance: summary.points
        )
    }

    static func make(
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        now: Date,
        dayStartHour: Int,
        calendar: Calendar = .app,
        extras: ProgressExtras = .zero
    ) -> ProgressSnapshot {
        let today = DayKey(date: now, calendar: calendar, dayStartHour: dayStartHour)
        let core = ProgressCore.make(tasks: tasks, completions: completions, today: today, calendar: calendar)
        let bonus = AchievementEvaluator.bonus(unlocked: extras.unlockedIDs)
        return ProgressSnapshot(
            today: today,
            todayMain: core.todayMain,
            streak: core.streak,
            summary: ProgressCalculator.summary(
                totalXP: core.base.totalXP + bonus.xp,
                points: core.base.points + bonus.points - extras.spentPoints
            ),
            baseSummary: core.base,
            history: core.history,
            progressByDay: core.progressByDay,
            completedTasks: completions.count,
            unlockedIDs: extras.unlockedIDs,
            secondaryCompleted: core.secondaryCompleted,
            timing: core.timing,
            pagesCreated: extras.pagesCreated,
            pageSessions: extras.pageSessions
        )
    }
}

/// The expensive part of a snapshot: a walk over every day since the first task. Several screens, the widgets and
/// every tick ask for it with the same data, so the latest results are kept in memory (never on disk) and reused
/// while nothing they depend on has changed.
private struct ProgressCore {
    let todayMain: DayProgress
    let streak: StreakResult
    let base: ProgressSummary
    let history: HistoryStats
    let progressByDay: [DayKey: DayProgress]
    let secondaryCompleted: Int
    let timing: AchievementTiming.Counts

    private struct Location: Hashable {
        let latitude: Double
        let longitude: Double

        static func saved() -> Location? {
            PrayerLocation.load().map { Location(latitude: $0.latitude, longitude: $0.longitude) }
        }
    }

    private static let lock = NSLock()
    private static var recent: [(key: Int, core: ProgressCore)] = []

    static func make(tasks: [TaskRecord], completions: [CompletionRecord], today: DayKey, calendar: Calendar) -> ProgressCore {
        let location = Location.saved()
        let key = inputKey(tasks: tasks, completions: completions, today: today, calendar: calendar, location: location)
        lock.lock()
        let found = recent.first { $0.key == key }?.core
        lock.unlock()
        if let found { return found }
        let core = compute(tasks: tasks, completions: completions, today: today, calendar: calendar, location: location)
        lock.lock()
        recent.insert((key, core), at: 0)
        if recent.count > 3 { recent.removeLast() }
        lock.unlock()
        return core
    }

    /// Every input `compute` reads. A field added to `TaskRecord.spec` must be added here too.
    private static func inputKey(
        tasks: [TaskRecord], completions: [CompletionRecord], today: DayKey, calendar: Calendar, location: Location?
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(today)
        hasher.combine(calendar.timeZone)
        hasher.combine(location)
        hasher.combine(tasks.count)
        for task in tasks {
            hasher.combine(task.id)
            hasher.combine(task.kindRaw)
            hasher.combine(task.repetitionData)
            hasher.combine(task.startDayISO)
            hasher.combine(task.endDayISO)
            hasher.combine(task.routineEndISO)
            hasher.combine(task.parentID)
        }
        for completion in completions {
            hasher.combine(completion.taskID)
            hasher.combine(completion.dayISO)
            hasher.combine(completion.completedAt)
        }
        return hasher.finalize()
    }

    private static func compute(
        tasks: [TaskRecord], completions: [CompletionRecord], today: DayKey, calendar: Calendar, location: Location?
    ) -> ProgressCore {
        let specs = tasks.specs

        var completedByDay: [DayKey: Set<UUID>] = [:]
        for completion in completions {
            completedByDay[completion.day, default: []].insert(completion.taskID)
        }

        var progressByDay: [DayKey: DayProgress] = [:]
        if let first = specs.map(\.startDay).min(), first <= today {
            var day = first
            while day <= today {
                let progress = DayProgress.compute(
                    day: day, specs: specs, completedIDs: completedByDay[day] ?? [], calendar: calendar
                )
                if progress.total > 0 { progressByDay[day] = progress }
                guard let next = day.adding(days: 1, calendar: calendar) else { break }
                day = next
            }
        }

        let streak = StreakEngine.compute(progressByDay: progressByDay, today: today, calendar: calendar)
        let history = HistoryStats.compute(progressByDay: progressByDay, today: today, calendar: calendar)
        let completedCompounds = CompoundRules.completedCount(
            specs: specs, completedByDay: completedByDay, through: today, calendar: calendar
        )
        let base = ProgressCalculator.summary(
            completedTasks: completions.count,
            completeDays: streak.completeDays,
            bestStreak: streak.best,
            completedCompounds: completedCompounds
        )
        let todayMain = progressByDay[today]
            ?? DayProgress.compute(day: today, specs: specs, completedIDs: completedByDay[today] ?? [], calendar: calendar)

        // Small tasks of a main big task are main too (they follow its kind).
        let mainIDs = Set(specs.filter { $0.kind == .main }.map(\.id))
        let secondaryCompleted = completions.filter { !mainIDs.contains($0.taskID) }.count
        var finishedAt: [DayKey: Date] = [:]
        for completion in completions where mainIDs.contains(completion.taskID) {
            guard progressByDay[completion.day]?.state == .complete else { continue }
            finishedAt[completion.day] = max(finishedAt[completion.day] ?? .distantPast, completion.completedAt)
        }
        let provider = location.map { AdhanPrayerTimes(latitude: $0.latitude, longitude: $0.longitude) }
        let timing = AchievementTiming.counts(finishedAt: finishedAt, provider: provider, calendar: calendar)

        return ProgressCore(
            todayMain: todayMain,
            streak: streak,
            base: base,
            history: history,
            progressByDay: progressByDay,
            secondaryCompleted: secondaryCompleted,
            timing: timing
        )
    }
}
