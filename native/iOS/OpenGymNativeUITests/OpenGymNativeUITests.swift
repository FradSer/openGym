import XCTest

final class OpenGymNativeUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testOnboardingAndMainScreens() {
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        let skip = app.buttons["跳过入门"]
        if skip.waitForExistence(timeout: 3) {
            screenshot("01-onboarding")
            skip.tap()
        }

        let start = app.buttons["开始自由训练"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "Home did not load: \(app.debugDescription)")
        screenshot("02-home")

        let plans = app.tabBars.buttons["calendar"]
        XCTAssertTrue(plans.waitForExistence(timeout: 10), "Plans tab is missing: \(app.debugDescription)")
        plans.tap()
        XCTAssertTrue(app.buttons["新建例程"].waitForExistence(timeout: 10))
        screenshot("03-plans")

        let history = app.tabBars.buttons["clock.arrow.circlepath"]
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        history.tap()
        XCTAssertTrue(app.buttons["补录训练"].waitForExistence(timeout: 10))
        screenshot("04-history")

        let stats = app.tabBars.buttons["chart.bar"]
        XCTAssertTrue(stats.waitForExistence(timeout: 10))
        stats.tap()
        XCTAssertTrue(app.navigationBars["Stats"].waitForExistence(timeout: 10))
        screenshot("05-stats")
    }
}
