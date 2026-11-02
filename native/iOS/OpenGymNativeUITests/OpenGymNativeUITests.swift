import XCTest

final class OpenGymNativeUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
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
