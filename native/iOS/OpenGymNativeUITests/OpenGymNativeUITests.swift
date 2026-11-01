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

    func testEndToEndTrainingPlanDesignAndExecution() {
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        // 1. Onboarding
        let skip = app.buttons["跳过入门"]
        if skip.waitForExistence(timeout: 3) {
            screenshot("01-onboarding")
            skip.tap()
        }
        XCTAssertTrue(app.buttons["开始自由训练"].waitForExistence(timeout: 20), "Home did not load")
        screenshot("02-home")

        // 2. Plans & Starter Template (Plan Design E2E)
        app.tabBars.buttons["calendar"].tap()
        XCTAssertTrue(app.buttons["新建例程"].waitForExistence(timeout: 10))
        screenshot("03-plans")

        // Load Push/Pull/Legs starter plan
        let starter = app.buttons["推 / 拉 / 腿（3 天）"]
        if starter.waitForExistence(timeout: 5) {
            starter.tap()
            sleep(1)
            screenshot("10-starter-plan-loaded")
        }

        // Tap into first routine ("Push Day")
        let pushRoutine = app.staticTexts["Push Day"]
        if pushRoutine.waitForExistence(timeout: 5) {
            pushRoutine.tap()
            _ = app.navigationBars.firstMatch.waitForExistence(timeout: 5)
            sleep(1)
            screenshot("11-routine-detail")
            // Go back
            app.navigationBars.buttons.firstMatch.tap()
        }

        // Check Schedule view
        let scheduleSegment = app.buttons["Schedule"]
        if scheduleSegment.waitForExistence(timeout: 5) {
            scheduleSegment.tap()
            sleep(1)
            screenshot("12-schedule-view")
            let routinesSegment = app.buttons["例程"]
            if routinesSegment.waitForExistence(timeout: 5) { routinesSegment.tap() }
        }

        // 3. Start Workout & Log Sets (Execution E2E)
        app.tabBars.buttons["house"].tap()
        let start = app.buttons["开始自由训练"]
        if start.waitForExistence(timeout: 5) {
            start.tap()
            // Wait for sheet to appear
            let sheet = app.sheets.firstMatch
            if sheet.waitForExistence(timeout: 5) {
                screenshot("13-start-workout-sheet")
                let nameField = app.textFields["训练名称"]
                if nameField.waitForExistence(timeout: 3) {
                    nameField.tap()
                    nameField.typeText("Hypertrophy E2E")
                }
                // Add exercise ID
                let exerciseField = app.textFields["动作 ID，每行一个"]
                if exerciseField.waitForExistence(timeout: 3) {
                    exerciseField.tap()
                    exerciseField.typeText("0025")
                }
                let startBtn = app.buttons["开始"]
                if startBtn.waitForExistence(timeout: 3) {
                    startBtn.tap()
                }
            }
        }

        // Active workout screen
        let finishWorkout = app.buttons["结束并保存训练"]
        if finishWorkout.waitForExistence(timeout: 10) {
            screenshot("14-active-workout")
            // Tap add set or complete set if present
            let completeBtn = app.buttons["完成"].firstMatch
            if completeBtn.exists {
                completeBtn.tap()
                sleep(1)
                screenshot("15-set-completed")
            }
            finishWorkout.tap()
            sleep(1)
            let confirmFinish = app.buttons["结束并保存"]
            if confirmFinish.waitForExistence(timeout: 5) {
                confirmFinish.tap()
                sleep(1)
                screenshot("16-workout-completion-summary")
                let doneBtn = app.buttons["完成"]
                if doneBtn.exists { doneBtn.tap() }
            }
        }

        // 4. Inspect Library & Settings
        let more = app.tabBars.buttons["更多"]
        if more.waitForExistence(timeout: 5) {
            more.tap()
            sleep(1)
            let library = app.cells.matching(NSPredicate(format: "label CONTAINS[c] 'Exercis' OR label CONTAINS[c] '动作' OR label CONTAINS[c] 'dumbbell'")).firstMatch
            if library.waitForExistence(timeout: 5) {
                library.tap()
                _ = app.navigationBars.firstMatch.waitForExistence(timeout: 5)
                screenshot("17-exercise-library")
                app.navigationBars.buttons.firstMatch.tap()
            }
            let settings = app.cells.matching(NSPredicate(format: "label CONTAINS[c] 'Setting' OR label CONTAINS[c] '设置' OR label CONTAINS[c] 'gearshape'")).firstMatch
            if settings.waitForExistence(timeout: 5) {
                settings.tap()
                _ = app.navigationBars.firstMatch.waitForExistence(timeout: 5)
                screenshot("18-settings")
                app.navigationBars.buttons.firstMatch.tap()
            }
        }
    }
}
