import Foundation

/// The parts of the app that "gradual start" opens one level at a time, from the core idea (tasks that ring at
/// their time) outwards. Things that must never be locked (backup, prayer location, permissions, deleting,
/// switching an alarm off...) are simply not listed.
public enum AppFeature: String, CaseIterable, Sendable {
    case secondaryTasks, routineEnd
    case categories, monthly
    case smallTasks, severalTimes, statistics
    case partsPerTime, rewards
    case shop
    case pages
    case quietHours, alarmSound
    case challenges
    case pageEditing
    case smallTaskOptions, stopDestination
    case savedTemplates, tabRotation
    case appBlock
    case ai

    /// The level that opens it.
    public var unlockLevel: Int {
        switch self {
        case .secondaryTasks, .routineEnd: return 2
        case .categories, .monthly: return 3
        case .smallTasks, .severalTimes, .statistics: return 4
        case .partsPerTime, .rewards: return 5
        case .shop: return 6
        case .pages: return 7
        case .quietHours, .alarmSound: return 8
        case .challenges: return 9
        case .pageEditing: return 10
        case .smallTaskOptions, .stopDestination: return 11
        case .savedTemplates, .tabRotation: return 12
        case .appBlock: return 13
        case .ai: return 14
        }
    }

    public var arabicName: String {
        switch self {
        case .secondaryTasks: return "المهمات الفرعية"
        case .routineEnd: return "نهاية الروتين"
        case .categories: return "التصنيفات والتصفية"
        case .monthly: return "التكرار الشهري"
        case .smallTasks: return "المهمات الصغيرة"
        case .severalTimes: return "أكثر من وقت أو صلاة للتنبيه"
        case .statistics: return "الإحصائيات"
        case .partsPerTime: return "كل وقت مهمة صغيرة"
        case .rewards: return "جوائزي"
        case .shop: return "المتجر"
        case .pages: return "صفحاتي والقوالب الجاهزة"
        case .quietHours: return "عدم الإزعاج"
        case .alarmSound: return "صوت المنبه الخاص"
        case .challenges: return "تحديات إيقاف المنبه"
        case .pageEditing: return "صفحة فارغة وتعديل القطع"
        case .smallTaskOptions: return "تخصيص المهمات الصغيرة"
        case .stopDestination: return "زر الإيقاف يفتح موقع أو تطبيق"
        case .savedTemplates: return "حفظ القوالب"
        case .tabRotation: return "تدوير التبويبات"
        case .appBlock: return "قفل التطبيقات"
        case .ai: return "الذكاء الاصطناعي"
        }
    }
}

/// Which features are open. `highestLevel` never goes down: un-ticking a task lowers the real level, but a
/// feature that opened must not lock again.
public struct GradualAccess: Equatable, Sendable {
    /// The level that opens everything and ends the mode.
    public static let finalLevel = 15

    public private(set) var isOn: Bool
    public private(set) var highestLevel: Int

    public init(isOn: Bool = false, highestLevel: Int = 1) {
        self.isOn = isOn
        self.highestLevel = max(highestLevel, 1)
    }

    public func isOpen(_ feature: AppFeature) -> Bool { !isOn || highestLevel >= feature.unlockLevel }

    /// Turns the mode on at the owner's level. Does nothing when he is already past the last one.
    public mutating func start(level: Int) {
        guard level < Self.finalLevel else { return }
        isOn = true
        highestLevel = max(level, 1)
    }

    public mutating func stop() { isOn = false }

    public struct Change: Equatable, Sendable {
        public var opened: [AppFeature] = []
        /// The last level was reached, so the mode ended by itself.
        public var finished = false

        public init(opened: [AppFeature] = [], finished: Bool = false) {
            self.opened = opened
            self.finished = finished
        }
    }

    /// Takes the owner's current level; says what it opened.
    public mutating func reach(level: Int) -> Change {
        guard isOn, level > highestLevel else { return Change() }
        let opened = AppFeature.allCases.filter { $0.unlockLevel > highestLevel && $0.unlockLevel <= level }
        highestLevel = level
        let finished = level >= Self.finalLevel
        if finished { isOn = false }
        return Change(opened: opened, finished: finished)
    }
}
