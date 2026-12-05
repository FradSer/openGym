import XCTest

/// Visual evidence for five real destinations and both Progress sections.
/// A capture pass does not establish full functional acceptance.
final class ScreenshotCaptureUITests: XCTestCase {
    /// Read-only detail review. Optional names refer to existing records only;
    /// this flow never creates a plan, starts training, or saves preferences.
    func testHealthVisualFlow() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if ProcessInfo.processInfo.environment["OPENGYM_REVIEW_AX5"] == "1" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        let skip = app.buttons["跳过入门"]
        if skip.waitForExistence(timeout: 5) { skip.tap() }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("opengym-health-review-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var report = ["scope=read-only Health visual review; optional existing records only"]
        func button(_ labels: [String]) -> XCUIElement {
            let query = app.buttons.matching(NSPredicate(format: "identifier IN %@ OR label IN %@", labels, labels))
            return query.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? query.firstMatch
        }
        func scroller() -> XCUIElement {
            let window = app.windows.firstMatch.frame
            let lists = app.collectionViews.allElementsBoundByIndex + app.tables.allElementsBoundByIndex + app.scrollViews.allElementsBoundByIndex
            return lists.last(where: { $0.exists && $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.intersects(window) }) ?? app.collectionViews.firstMatch
        }
        func reveal(_ element: XCUIElement, towardStart: Bool = false, readable: Bool = false) {
            var up = !towardStart
            for _ in 0..<20 {
                if element.exists {
                    let frame = element.frame
                    let chrome = app.navigationBars.allElementsBoundByIndex.map(\.frame)
                    if readable && frame.width > 0 && frame.height > 0 && app.windows.firstMatch.frame.contains(frame) &&
                        !chrome.contains(where: { $0.intersects(frame) }) { return }
                    if !readable && element.isHittable { return }
                }
                if element.exists && element.frame.width > 0 && element.frame.height > 0 { up = element.frame.midY >= app.windows.firstMatch.frame.midY }
                let list = scroller()
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.65 : 0.35))
                let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.35 : 0.65))
                start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            fail("Read-only review content is unreachable", app: app)
        }
        func findOptional(_ element: XCUIElement, description: String) throws {
            if element.waitForExistence(timeout: 2) { return }
            var previous: String?
            var unchanged = 0
            for _ in 0..<24 {
                if element.exists { return }
                let list = scroller()
                let visible = list.frame.intersection(app.windows.firstMatch.frame)
                let rows = list.staticTexts.allElementsBoundByIndex.compactMap { text -> String? in
                    let frame = text.frame
                    guard frame.width > 0 && frame.height > 0 && frame.intersects(visible) else { return nil }
                    return "\(frame.minY.rounded()):\(text.label)"
                }
                guard !rows.isEmpty else {
                    fail("Cannot establish list contents while looking for \(description)", app: app); return
                }
                let signature = rows.joined(separator: "\n")
                unchanged = signature == previous ? unchanged + 1 : 0
                if unchanged >= 2 {
                    let ax = XCTAttachment(string: app.debugDescription)
                    ax.name = "optional-record-not-found-AX"; ax.lifetime = .keepAlways; add(ax)
                    throw XCTSkip("\(description) not found after a bounded read-only scan reached an unchanged list end; no seed will be created")
                }
                previous = signature
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            // Reaching the scan limit is not evidence that the record is absent.
            fail("Read-only search budget exhausted before proving absence of \(description)", app: app)
        }
        func screen(_ name: String, anchor: XCUIElement) throws {
            reveal(anchor, readable: true)
            let viewport = scroller().frame
            let visible = viewport.intersection(app.windows.firstMatch.frame)
            XCTAssertGreaterThan(viewport.width, 0); XCTAssertGreaterThan(viewport.height, 0)
            XCTAssertTrue(!visible.isNull && visible.width > 0 && visible.height > 0)
            XCTAssertTrue(anchor.exists && anchor.frame.width > 0 && anchor.frame.height > 0 && anchor.frame.intersects(app.windows.firstMatch.frame),
                          "Review requires actual visible content, not a navigation title")
            let controls = scroller().buttons.allElementsBoundByIndex + scroller().textFields.allElementsBoundByIndex +
                scroller().switches.allElementsBoundByIndex + app.navigationBars.buttons.allElementsBoundByIndex +
                app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex
            XCTAssertTrue(controls.contains(where: { $0.isHittable }), "Review page has no reachable native control")
            try capture(name, app: app, output: output, report: &report)
        }
        func back(_ titles: [String]) {
            let query = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@", "BackButton", titles + ["Back", "返回"]))
            let control = query.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? app.buttons["BackButton"]
            XCTAssertTrue(control.exists && control.isHittable, "System back navigation is unavailable"); control.tap()
        }

        if let routine = ProcessInfo.processInfo.environment["OPENGYM_REVIEW_ROUTINE_NAME"], !routine.isEmpty {
            XCTAssertTrue(navigate(["Plans", "计划"], app: app))
            let name = app.staticTexts[routine].firstMatch
            try findOptional(name, description: "Requested existing review routine")
            reveal(name); name.tap()
            try screen("routine-detail", anchor: button(["plan.start", "plan.resume"]))
            let exercise = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@", "bench press", "杠铃卧推")).firstMatch
            try findOptional(exercise, description: "Existing bench-press target in the review routine")
            reveal(exercise); exercise.tap()
            try screen("routine-targets-read-only", anchor: app.textFields["plan.target.weight"])
            back([routine]) // Deliberately never taps Save.
        } else { report.append("SKIPPED optional routine detail: OPENGYM_REVIEW_ROUTINE_NAME was not supplied") }

        if let workout = ProcessInfo.processInfo.environment["OPENGYM_REVIEW_WORKOUT_NAME"], !workout.isEmpty {
            XCTAssertTrue(navigate(["Progress", "进展"], app: app))
            let history = app.segmentedControls["progress.sections"].buttons.matching(NSPredicate(format: "label IN %@", ["History", "历史"])).firstMatch
            XCTAssertTrue(history.waitForExistence(timeout: 5)); history.tap()
            let record = app.staticTexts[workout].firstMatch
            try findOptional(record, description: "Requested saved review workout")
            reveal(record); record.tap()
            let completed = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["完成组数", "Completed sets"])).firstMatch
            try screen("saved-workout-read-only", anchor: completed)
        } else { report.append("SKIPPED optional history detail: OPENGYM_REVIEW_WORKOUT_NAME was not supplied") }

        XCTAssertTrue(navigate(["Exercises", "动作"], app: app))
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) {
            // navigationBarDrawer search appears when the real list is pulled down.
            for _ in 0..<2 {
                let list = scroller()
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
                if search.waitForExistence(timeout: 2) { break }
            }
            if !search.exists {
                let searchAction = NSPredicate(format: "label IN %@ OR identifier IN %@", ["Search", "搜索"], ["Search", "搜索", "magnifyingglass"])
                let actions = app.navigationBars.buttons.matching(searchAction).allElementsBoundByIndex + app.toolbars.buttons.matching(searchAction).allElementsBoundByIndex
                let toolbarSearch = actions.first(where: { $0.isHittable }) ?? app.navigationBars.buttons.matching(searchAction).firstMatch
                guard toolbarSearch.exists && toolbarSearch.isHittable else {
                    fail("Exercise search drawer and toolbar search are unavailable after two real pull-downs", app: app); return
                }
                toolbarSearch.tap()
            }
        }
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("0025")
        let bench = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@", "bench press", "杠铃卧推")).firstMatch
        XCTAssertTrue(bench.waitForExistence(timeout: 10))
        try screen("exercise-search-0025", anchor: bench); bench.tap()
        let catalogueID = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["ID、0025", "ID, 0025", "0025"])).firstMatch
        try screen("exercise-detail", anchor: catalogueID)
        back(["动作库", "Exercise library", "Exercises", "动作"])
        let explore = button(["按肌群探索"])
        reveal(explore, towardStart: true); explore.tap()
        let body = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ["bodymap.male.front", "bodymap.female.front"])).firstMatch
        try screen("body-explorer", anchor: body)

        XCTAssertTrue(navigate(["Settings", "设置"], app: app))
        let appearance = button(["外观与首页", "Look & Home"])
        reveal(appearance); appearance.tap()
        let preference = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "身体图偏好")).firstMatch
        try screen("appearance-preferences-read-only", anchor: preference) // Never opens or changes a value.
        let text = report.joined(separator: "\n") + "\n"
        try text.write(to: output.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print("OPENGYM_HEALTH_REVIEW_OUTPUT \(output.path)")
    }

    func testCaptureTabScreenshots() throws {
        continueAfterFailure = true
        let base = ProcessInfo.processInfo.environment["OPENGYM_SCREENSHOT_OUTPUT_DIRECTORY"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        // A unique folder prevents overwriting any earlier capture.
        let output = base.appendingPathComponent("opengym-capture-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if ProcessInfo.processInfo.environment["OPENGYM_REVIEW_AX5"] == "1" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        let skip = app.buttons["跳过入门"]
        if skip.waitForExistence(timeout: 5) { skip.tap() }
        var report = ["output=\(output.path)", "actualWindow=\(app.windows.firstMatch.frame)",
                      "launchLocale=zh_CN; saved app language may override it",
                      "scope=visual capture; not full functional acceptance"]
        let destinations: [(String, [String])] = [
            ("today", ["Today", "今日"]), ("plans", ["Plans", "计划"]),
            ("progress", ["Progress", "进展"]), ("exercises", ["Exercises", "动作"]),
            ("settings", ["Settings", "设置"]),
        ]
        for (name, labels) in destinations {
            guard navigate(labels, app: app) else {
                fail("Missing real destination: \(name)", app: app)
                report.append("\(name): FAILED navigation")
                continue
            }
            if name == "progress" {
                for (section, titles) in [("history", ["History", "历史"]), ("statistics", ["Statistics", "统计"])] {
                    let control = app.segmentedControls["progress.sections"]
                    let button = control.buttons.matching(NSPredicate(format: "label IN %@", titles)).firstMatch
                    guard control.waitForExistence(timeout: 5), button.exists && button.isHittable else {
                        fail("Missing Progress section: \(section)", app: app)
                        report.append("progress-\(section): FAILED navigation")
                        continue
                    }
                    button.tap()
                    try capture("progress-" + section, app: app, output: output, report: &report)
                }
            } else {
                try capture(name, app: app, output: output, report: &report)
            }
        }
        let text = report.joined(separator: "\n") + "\n"
        try text.write(to: output.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let attachment = XCTAttachment(string: text)
        attachment.name = "capture-report"; attachment.lifetime = .keepAlways; add(attachment)
        print("OPENGYM_SCREENSHOT_OUTPUT \(output.path)")
    }

    private func navigate(_ labels: [String], app: XCUIApplication) -> Bool {
        let predicate = NSPredicate(format: "label IN %@", labels)
        let symbols: [String]
        switch labels.first {
        case "Today": symbols = ["house.fill", "house"]
        case "Plans": symbols = ["calendar"]
        case "Progress": symbols = ["chart.xyaxis.line"]
        case "Exercises": symbols = ["dumbbell.fill", "dumbbell"]
        case "Settings": symbols = ["gearshape.fill", "gearshape"]
        default: symbols = []
        }
        let realTab = app.buttons.matching(predicate).allElementsBoundByIndex.first { button in
            button.isHittable && symbols.contains { button.images.matching(identifier: $0).firstMatch.exists }
        } ?? app.tabBars.buttons.matching(predicate).allElementsBoundByIndex.first(where: { $0.isHittable })
        if let button = realTab {
            button.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in button.exists && button.isSelected }, object: nil)
            guard XCTWaiter.wait(for: [selected], timeout: 5) == .completed else {
                fail("System tab did not become selected: \(labels)", app: app); return false
            }
            return true
        }
        // Duo exposes the native toolbar outside XCUIElementType.tabBar.
        let more = app.buttons.matching(NSPredicate(format: "label IN %@ OR identifier IN %@",
            ["More", "更多"], ["More", "更多", "ellipsis"]))
        guard let overflow = more.allElementsBoundByIndex.first(where: { $0.isHittable }) else { return false }
        overflow.tap()
        if let button = app.buttons.matching(predicate).allElementsBoundByIndex.first(where: { $0.isHittable }) {
            button.tap(); return true
        }
        let text = app.staticTexts.matching(predicate).firstMatch
        guard text.waitForExistence(timeout: 3), text.isHittable else { return false }
        text.tap(); return true
    }

    private func fail(_ message: String, app: XCUIApplication) {
        let ax = XCTAttachment(string: app.debugDescription)
        ax.name = "capture-navigation-failure-AX"; ax.lifetime = .keepAlways; add(ax)
        XCTFail(message)
    }

    private func capture(_ name: String, app: XCUIApplication, output: URL, report: inout [String]) throws {
        Thread.sleep(forTimeInterval: 0.5)
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        let ax = XCTAttachment(string: app.debugDescription)
        ax.name = name + "-AX"; ax.lifetime = .keepAlways; add(ax)
        let path = output.appendingPathComponent(name + ".png")
        try screenshot.pngRepresentation.write(to: path)
        report.append("\(name): \(path.path); window=\(app.windows.firstMatch.frame)")
    }
}
