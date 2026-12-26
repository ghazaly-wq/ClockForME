import XCTest

final class WalkTests: XCTestCase {
    var n = 0
    let app = XCUIApplication()

    override func setUp() { continueAfterFailure = true }

    func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 1.1)
        n += 1
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = String(format: "%@-%02d-%@", String(self.name.split(separator: " ").last!.dropLast()), n, name)
        a.lifetime = .keepAlways
        add(a)
    }

    func hit(_ el: XCUIElement, _ x: CGFloat = 0.5) {
        guard el.waitForExistence(timeout: 6) else { XCTFail("missing \(el)"); return }
        el.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
    }
    func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    func testATour() {
        app.launch()
        snap("hello"); hit(app.buttons["tour.next"])
        snap("tasksTab"); hit(button("المهمات"))
        snap("plus"); hit(button("إضافة"))
        snap("name"); hit(button("أقرأ 10 صفحات"))
        snap("weekly"); hit(button("أسبوعي"))
        snap("save"); hit(button("حفظ"))
        snap("check"); hit(button("إكمال المهمة"))
        snap("progress"); hit(app.buttons["tour.next"])
        snap("plus2"); hit(button("إضافة"))
        snap("name2")
        let field = app.textFields.firstMatch
        hit(field); field.typeText("Gym"); snap("typing"); hit(app.buttons["tour.next"])
        snap("alarm"); hit(app.switches["إنشاء تنبيه لهذه المهمة"].firstMatch, 0.08)
        snap("prayer"); hit(button("الصلاة"))
        snap("save2"); hit(button("حفظ"))
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        snap("permission")
        let allow = board.alerts.buttons.element(boundBy: 1)
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        snap("alarmsTab"); hit(button("التنبيهات"))
        snap("achTab"); hit(button("الإنجازات"))
        snap("pagesTab"); hit(button("صفحاتي"))
        snap("settings"); hit(app.buttons["tour.next"])
        snap("question"); hit(button("نعم"))
        snap("celebrations")
        for _ in 0..<3 where button("تم").waitForExistence(timeout: 3) { hit(button("تم")); snap("after") }
        hit(button("المهمات")); snap("gradual")
        hit(button("إضافة")); snap("gradualEditor"); hit(button("إلغاء"))
        Thread.sleep(forTimeInterval: 1)
        hit(button("الإنجازات")); snap("gradualAch")
        hit(button("وضع التدريج: مفعّل")); snap("gradualList"); hit(button("تم"))
        Thread.sleep(forTimeInterval: 1)
        hit(button("الإعدادات")); snap("settingsSheet"); app.swipeUp(); snap("settings2")
    }

    func testSmallTasks() {
        app.launchArguments = ["-tourSeen", "YES"]
        app.launch()
        hit(button("التنبيهات")); hit(button("إضافة")); Thread.sleep(forTimeInterval: 1)
        hit(button("الصلاة")); hit(button("العصر")); hit(button("المغرب")); hit(button("العشاء"))
        snap("prayers")
        app.swipeUp(); app.swipeUp(); app.swipeUp(); snap("bottom")
        hit(app.switches["هل هذا التنبيه لمهمة رئيسية؟"].firstMatch, 0.08)
        app.swipeUp(); snap("main")
        hit(app.switches["كل وقت مهمة صغيرة"].firstMatch, 0.08)
        app.swipeUp(); snap("parts")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "المغرب")).element(boundBy: app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "المغرب")).count - 1)
        hit(row); snap("options")
        hit(button("إشعار فقط")); snap("optionsNote")
        hit(app.navigationBars.buttons.firstMatch, 0.5); snap("back")
        hit(button("حفظ")); snap("saved")
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<2 { let allow = board.alerts.buttons.element(boundBy: 1); if allow.waitForExistence(timeout: 4) { allow.tap() } }
        snap("alarmsList"); app.swipeUp(); snap("alarmsList2")
        hit(button("المهمات")); app.swipeUp(); snap("tasksList")
        hit(button("تصفية")); snap("filterSheet"); print("FRAME", button("تصنيف جديد").frame, app.buttons.matching(identifier: "تصنيف جديد").count)
        hit(button("تصنيف جديد")); snap("afterTap")
        if !button("دراسية").exists { button("تصنيف جديد").tap(); snap("afterTap2") }
        if !button("دراسية").exists { app.swipeUp(); snap("large"); button("تصنيف جديد").tap(); snap("afterTap3") }
        hit(button("دراسية")); snap("newCategory"); hit(button("حفظ")); snap("filterSheet2")
        let cat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "دراسية")).firstMatch
        hit(cat); snap("filtered")
        if button("تم").exists { hit(button("تم")); Thread.sleep(forTimeInterval: 1) }
        hit(button("الإعدادات")); Thread.sleep(forTimeInterval: 1); snap("quiet0"); app.swipeUp(); snap("quiet")
        hit(app.switches["عدم الإزعاج"].firstMatch, 0.08); snap("quietOn")
        hit(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "أوقات تلقائية")).firstMatch); hit(button("أضف وقت")); snap("window")
    }
}
