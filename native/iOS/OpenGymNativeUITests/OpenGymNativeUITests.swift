import XCTest

final class OpenGymNativeUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    func testScheduledRoutineStartsWithPlannedSets() {
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Pull Day"].waitForExistence(timeout: 20), "Demo routine missing")
        let start = app.buttons["home.startPlannedWorkout"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.navigationBars["Pull Day"].waitForExistence(timeout: 15), "Active workout did not open")
        XCTAssertTrue(app.staticTexts["第 1 组"].waitForExistence(timeout: 10), "Planned sets missing")
        XCTAssertTrue(app.staticTexts["第 3 组"].exists, "Three planned sets missing")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "scheduled-workout-demo"
        attachment.lifetime = .keepAlways
        add(attachment)

        let complete = app.buttons["完成"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 10), "Set completion is unavailable")
        complete.tap()
        XCTAssertTrue(app.buttons["撤销完成"].firstMatch.waitForExistence(timeout: 10), "Completed set was not recorded")
        let list = app.collectionViews.firstMatch
        let finish = app.buttons["结束并保存训练"]
        for _ in 0..<8 where !finish.exists { list.swipeUp() }
        XCTAssertTrue(finish.waitForExistence(timeout: 10), "Finish action is missing")
        finish.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "结束并保存", "Finish and save")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["训练已保存"].waitForExistence(timeout: 10), "Completion screen is missing")
        let completionAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        completionAttachment.name = "workout-completed-demo"
        completionAttachment.lifetime = .keepAlways
        add(completionAttachment)
        let doneBtn = app.buttons["完成"].firstMatch
        if doneBtn.exists { doneBtn.tap() }
    }

    func testHomeAndStartChooser() {
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        let skip = app.buttons["跳过入门"]
        if skip.waitForExistence(timeout: 5) { skip.tap() }

        let home = app.staticTexts["openGym"]
        XCTAssertTrue(home.waitForExistence(timeout: 20), "Home did not load")
        let chooser = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Choose a different workout", "选择其他训练")).firstMatch
        XCTAssertTrue(chooser.waitForExistence(timeout: 10), "Workout chooser is missing")
        chooser.tap()
        let freestyle = app.buttons["自由训练，随时添加动作"]
        XCTAssertTrue(freestyle.waitForExistence(timeout: 10), "Freestyle option is missing")
        freestyle.tap()
        XCTAssertTrue(app.textFields["训练名称"].waitForExistence(timeout: 10), "Freestyle form did not open")
    }
}
