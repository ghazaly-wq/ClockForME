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
        snap("question"); hit(button("لا"))
        for _ in 0..<3 where button("تم").waitForExistence(timeout: 3) { hit(button("تم")) }
        snap("done")
    }

    func testCategories() {
        app.launchArguments = ["-tourSeen", "YES"]
        app.launch()
        hit(button("المهمات")); hit(button("تصفية")); snap("filterSheet")
        hit(button("تصنيف جديد")); snap("afterTap")
        if !button("دراسية").exists { app.swipeUp(); snap("large"); if button("تصنيف جديد").exists { button("تصنيف جديد").tap() }; snap("afterTap2") }
        hit(button("دراسية")); snap("newCategory"); hit(button("حفظ")); snap("filterSheet2")
    }
}
