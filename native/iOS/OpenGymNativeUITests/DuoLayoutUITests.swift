import XCTest
import UIKit // UIDeviceOrientation drives the simulator, not application UI.

/// Exercises the actual simulator state selected by the operator. Device
/// rotations below use XCUIDevice; hinge postures must be set in DeviceHub.
/// Launch arguments and screenshot names never stand in for a physical pose.
final class DuoLayoutUITests: XCTestCase {
    /// Writes only this independent QA device's language preference.
    func testEnglishChineseLanguageSwitch() throws {
        guard ProcessInfo.processInfo.environment["SIMULATOR_UDID"] == "E8F02659-5D5C-4193-8864-71AF6612DA71" else {
            throw XCTSkip("Language switching is restricted to the independent i18n QA simulator")
        }
        continueAfterFailure = false
        let app = launch() // Host/system arguments remain Chinese for both in-app languages.
        skipOnboarding(app)
        func viewport() -> (XCUIElement, CGRect) {
            let window = app.windows.firstMatch.frame
            // Bind to a fresh query, not an indexed array from the previous
            // navigation snapshot (two transitioning Lists can become one).
            let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch :
                (app.tables.firstMatch.exists ? app.tables.firstMatch : app.scrollViews.firstMatch)
            XCTAssertTrue(list.waitForExistence(timeout: 5), "Expected an actual scrolling container")
            var rect = list.frame.intersection(window)
            for bar in app.navigationBars.allElementsBoundByIndex where bar.frame.intersects(rect) {
                let bottom = rect.maxY; rect.origin.y = max(rect.minY, bar.frame.maxY); rect.size.height = max(0, bottom - rect.minY)
            }
            for bar in app.tabBars.allElementsBoundByIndex + app.keyboards.allElementsBoundByIndex where bar.frame.intersects(rect) {
                rect.size.height = max(0, min(rect.maxY, bar.frame.minY) - rect.minY)
            }
            return (list, rect)
        }
        func reveal(_ element: XCUIElement, tappable: Bool = true) {
            for _ in 0..<30 {
                let (_, rect) = viewport(); let frame = element.exists ? element.frame : .zero
                if frame.width > 0 && frame.height > 0 && rect.contains(frame) && (!tappable || element.isHittable) { return }
                XCTAssertGreaterThan(rect.height, 24)
                let up = frame.height <= 0 || frame.midY >= rect.midY
                let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
                let start = origin.withOffset(CGVector(dx: rect.midX, dy: rect.minY + rect.height * (up ? 0.75 : 0.25)))
                let end = origin.withOffset(CGVector(dx: rect.midX, dy: rect.minY + rect.height * (up ? 0.25 : 0.75)))
                start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            attachNote(app.debugDescription, named: "i18n-unreachable")
            XCTFail("Required content must be fully visible before interaction")
        }
        func checkpoint(_ name: String, english: Bool) {
            let window = app.windows.firstMatch.frame
            // One coherent AX snapshot avoids hundreds of indexed remote reads
            // and keeps the screenshot and checked labels from the same state.
            let snapshot = app.debugDescription
            attachScreenshot(named: "i18n-" + name)
            attachNote(snapshot, named: "i18n-" + name + "-AX")
            let pattern = #"^\s*(StaticText|Button),.*?\{\{([-0-9.]+), ([-0-9.]+)\}, \{([-0-9.]+), ([-0-9.]+)\}\}.*?label: '(.*)'"#
            let parser = try! NSRegularExpression(pattern: pattern)
            var checked = 0
            for line in snapshot.components(separatedBy: .newlines) {
                let ns = line as NSString
                guard let match = parser.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                      let x = Double(ns.substring(with: match.range(at: 2))), let y = Double(ns.substring(with: match.range(at: 3))),
                      let width = Double(ns.substring(with: match.range(at: 4))), let height = Double(ns.substring(with: match.range(at: 5))),
                      width > 0, height > 0, window.contains(CGRect(x: x, y: y, width: width, height: height)) else { continue }
                let label = ns.substring(with: match.range(at: 6))
                checked += 1
                XCTAssertNil(label.range(of: #"\b(?:app|home|plan|workout|progress|settings|exercises|activity|bodymap|loadTools|duration|effort|report|measurement|error|set|goal|rest)\.[A-Za-z][A-Za-z0-9_.]+"#, options: .regularExpression), "Leaked localization key: \(label)")
                // These action suffixes belong to the system-language stepper.
                let systemStepper = line.contains("identifier: 'Increment'") || line.contains("identifier: 'Decrement'")
                if english && !systemStepper {
                    XCTAssertFalse(label.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) }, "Mixed Chinese in English UI: \(label)")
                }
            }
            XCTAssertGreaterThan(checked, 0, "AX capture must contain visible text/control labels")
        }
        func rootOfCurrentTab() {
            for _ in 0..<5 {
                let back = app.buttons["BackButton"]
                if !back.exists || !back.isHittable { return }; back.tap()
            }
            XCTFail("Navigation stack did not return to its root")
        }
        func tab(_ title: String) {
            let symbols = ["Today":"house.fill", "Plans":"calendar", "Progress":"chart.xyaxis.line", "Exercises":"dumbbell.fill", "Settings":"gearshape.fill"]
            let predicate = NSPredicate(format: "label IN %@", tabAliases(title))
            let matches = app.buttons.matching(predicate).allElementsBoundByIndex
            guard let target = matches.last(where: { $0.isHittable && ($0.identifier == symbols[title] || $0.images.matching(identifier: symbols[title] ?? "").firstMatch.exists) }) else {
                attachNote(app.debugDescription, named: "i18n-missing-real-tab")
                XCTFail("Missing actual system tab: \(title)"); return
            }
            target.tap()
            // Re-query after selection: the previous tab's shortcut can vanish,
            // changing the index of otherwise identical label matches.
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                app.buttons.matching(predicate).allElementsBoundByIndex.contains {
                    $0.isSelected && ($0.identifier == symbols[title] || $0.images.matching(identifier: symbols[title] ?? "").firstMatch.exists)
                }
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, "The actual tab must become selected")
        }
        func switchLanguage(_ code: String) {
            tab("Settings"); rootOfCurrentTab()
            let units = app.buttons["settings.page.units"]; reveal(units); units.tap()
            let language = app.buttons["settings.preference.lang"]
            XCTAssertTrue(language.waitForExistence(timeout: 10))
            reveal(language); language.tap()
            let option = app.descendants(matching: .any).matching(identifier: "settings.language.option." + code).firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5) && option.isHittable); option.tap()
            checkpoint(code + "-language-selected", english: code == "en")
        }
        func reviewTabs(_ english: Bool) {
            let names = english ? ["Today", "Plans", "Progress", "Exercises", "Settings"] : ["今日", "计划", "进展", "动作", "设置"]
            for (index, destination) in tabLabels.enumerated() {
                tab(destination)
                XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", names[index])).allElementsBoundByIndex.contains { $0.isHittable && $0.isSelected }, "Missing selected localized tab: \(names[index])")
                if destination == "Progress" {
                    let sections = app.segmentedControls["progress.sections"]
                    for title in english ? ["History", "Statistics"] : ["历史", "统计"] {
                        let button = sections.buttons[title]
                        XCTAssertTrue(button.waitForExistence(timeout: 5) && button.isHittable); button.tap()
                        checkpoint((english ? "en-" : "zh-") + title, english: english)
                    }
                } else { checkpoint((english ? "en-" : "zh-") + destination.lowercased(), english: english) }
            }
            rootOfCurrentTab()
            let search = app.searchFields.firstMatch
            if !search.exists {
                let (list, _) = viewport(); list.swipeDown()
                if !search.exists {
                    let predicate = NSPredicate(format: "label IN %@ OR identifier IN %@", ["Search", "搜索"], ["Search", "搜索", "magnifyingglass"])
                    let button = (app.navigationBars.buttons.matching(predicate).allElementsBoundByIndex + app.toolbars.buttons.matching(predicate).allElementsBoundByIndex).first { $0.isHittable }
                    if let button { button.tap() }
                }
            }
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            XCTAssertEqual(search.placeholderValue, english ? "Search settings" : "搜索设置")
            checkpoint(english ? "en-settings-search" : "zh-settings-search", english: english)
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
            if cancel.exists && cancel.isHittable { cancel.tap() }
        }
        func reviewExercise(_ english: Bool) {
            tab("Exercises"); rootOfCurrentTab()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            let previous = search.value as? String ?? ""
            search.tap()
            if previous != search.placeholderValue && !previous.isEmpty {
                search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
            }
            search.typeText("0025\n")
            let bench = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@", "bench press", "杠铃卧推")).firstMatch
            XCTAssertTrue(bench.waitForExistence(timeout: 10))
            reveal(bench); bench.tap()
            XCTAssertTrue(app.navigationBars[english ? "Exercise details" : "动作详情"].waitForExistence(timeout: 10))
            let muscle = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", english ? "Pectorals" : "胸肌")).firstMatch
            reveal(muscle, tappable: false)
            checkpoint(english ? "en-exercise-details" : "zh-exercise-details", english: english)
            if !english {
                let original = app.staticTexts["The classic flat bench press. Lower the bar to your chest and press it up to build the chest, shoulders and triceps."]
                let disclosure = app.buttons["英文原文"]
                reveal(disclosure)
                XCTAssertFalse(original.exists, "Original English must be collapsed by default")
                disclosure.tap(); reveal(original, tappable: false)
                checkpoint("zh-original-English-opt-in", english: false)
                reveal(disclosure); disclosure.tap()
                XCTAssertFalse(original.exists, "Closing the disclosure must hide the English original")
            }
            let tools = app.buttons["exercise.loadTools"]; reveal(tools); tools.tap()
            XCTAssertTrue(app.navigationBars[english ? "Load tools" : "负荷工具"].waitForExistence(timeout: 10))
            if english {
                let draft = app.textFields["loadTools.stack.draft"]; reveal(draft); draft.tap(); draft.typeText("0")
                let add = app.buttons["loadTools.stack.add"]; reveal(add); add.tap() // Invalid value must not write a stack.
                let error = app.alerts.staticTexts["Invalid increment weight"]
                XCTAssertTrue(error.waitForExistence(timeout: 5)); checkpoint("en-local-validation", english: true)
                let close = app.alerts.buttons.firstMatch; XCTAssertTrue(close.exists && close.isHittable); close.tap()
            }
            checkpoint(english ? "en-load-tools" : "zh-load-tools", english: english)
            // Duo replaces its tab buttons with the native Back control while
            // a detail is pushed. Return through that real navigation stack.
            rootOfCurrentTab()
        }
        switchLanguage("zh") // Establish the opposite app language even after an interrupted attempt.
        switchLanguage("en"); reviewTabs(true); reviewExercise(true)
        switchLanguage("zh"); reviewTabs(false); reviewExercise(false)
        app.terminate(); XCTAssertEqual(app.state, .notRunning); app.launch()
        tab("Today"); XCTAssertTrue(app.buttons["今日"].exists); checkpoint("zh-cold-restart", english: false)
        switchLanguage("en")
        app.terminate(); XCTAssertEqual(app.state, .notRunning); app.launch()
        tab("Today"); XCTAssertTrue(app.buttons["Today"].exists); checkpoint("en-cold-restart", english: true)
    }

    /// Writes only one 10 kg stack fixture on the independent QA simulator.
    func testLoadButtonsAndReplacementCancel() throws {
        guard ProcessInfo.processInfo.environment["SIMULATOR_UDID"] == "F7D48930-B977-4CBC-9CFF-9AFCB5FF1087" else {
            throw XCTSkip("This fixture is restricted to the independent button-audit QA simulator")
        }
        continueAfterFailure = false
        let app = launch()
        skipOnboarding(app)
        tapTab(app, "Exercises")
        func reveal(_ element: XCUIElement, tappable: Bool = true) {
            for _ in 0..<30 {
                let window = app.windows.firstMatch.frame
                let lists = app.collectionViews.allElementsBoundByIndex + app.tables.allElementsBoundByIndex
                guard let list = lists.filter({ $0.exists && $0.frame.intersects(window) })
                    .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
                    XCTFail("Expected the actual List scrolling container"); return
                }
                var viewport = list.frame.intersection(window)
                for bar in app.navigationBars.allElementsBoundByIndex where bar.frame.intersects(viewport) {
                    let bottom = viewport.maxY
                    viewport.origin.y = max(viewport.minY, bar.frame.maxY)
                    viewport.size.height = max(0, bottom - viewport.minY)
                }
                for bar in app.tabBars.allElementsBoundByIndex + app.keyboards.allElementsBoundByIndex where bar.frame.intersects(viewport) {
                    viewport.size.height = max(0, min(viewport.maxY, bar.frame.minY) - viewport.minY)
                }
                let frame = element.exists ? element.frame : .zero
                if frame.width > 0 && frame.height > 0 && viewport.contains(frame) && (!tappable || element.isHittable) { return }
                XCTAssertGreaterThan(viewport.height, 80)
                let up = frame.height <= 0 || frame.midY >= viewport.midY
                let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
                let start = origin.withOffset(CGVector(dx: viewport.midX - window.minX,
                                                       dy: viewport.minY + viewport.height * (up ? 0.75 : 0.25) - window.minY))
                let end = origin.withOffset(CGVector(dx: viewport.midX - window.minX,
                                                     dy: viewport.minY + viewport.height * (up ? 0.25 : 0.75) - window.minY))
                start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            attachNote(app.debugDescription, named: "load-tools-unreachable")
            XCTFail("Load-tools control must be fully visible before interaction")
        }
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("0025")
        let bench = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@", "bench press", "杠铃卧推")).firstMatch
        XCTAssertTrue(bench.waitForExistence(timeout: 10)); reveal(bench); bench.tap()
        XCTAssertTrue(app.navigationBars["动作详情"].waitForExistence(timeout: 10))
        let tools = app.buttons["重量工具、1RM 与器械档位"]
        reveal(tools)
        XCTAssertTrue(tools.exists && tools.isHittable); tools.tap()
        XCTAssertTrue(app.navigationBars["负荷工具"].waitForExistence(timeout: 10))
        let barField = app.textFields["loadTools.barWeight"]
        for (preset, expected, edge) in [("15.0", 15.0, 0.05), ("20.0", 20.0, 0.95)] {
            let button = app.buttons["loadTools.barPreset." + preset]
            reveal(button)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            button.coordinate(withNormalizedOffset: CGVector(dx: edge, dy: 0.5)).tap()
            reveal(barField)
            XCTAssertTrue(barField.exists)
            XCTAssertEqual(Double((barField.value as? String ?? "").replacingOccurrences(of: ",", with: ".")), expected)
        }
        let draft = app.textFields["loadTools.stack.draft"]
        reveal(draft)
        let ten = app.staticTexts["10.00 kg"]
        if ProcessInfo.processInfo.environment["OPENGYM_BUTTON_STACK_REUSE"] == "1" {
            // Host preflight must verify the exact fixture retained by this QA run.
            reveal(ten, tappable: false)
            XCTAssertEqual(app.buttons.matching(identifier: "移除").count, 1)
        } else {
            XCTAssertEqual(app.buttons.matching(identifier: "移除").count, 0, "QA stack must initially be empty")
            draft.tap(); draft.typeText("10")
            let add = app.buttons["loadTools.stack.add"]
            reveal(add); add.tap()
        }
        XCTAssertTrue(ten.waitForExistence(timeout: 5)); reveal(ten, tappable: false)
        XCTAssertEqual(app.staticTexts.matching(identifier: "10.00 kg").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "移除").count, 1)
        let generate = app.buttons["loadTools.stack.generate"]
        reveal(generate); generate.tap()
        let replacement = app.buttons["替换配重档位"]
        XCTAssertTrue(replacement.waitForExistence(timeout: 5))
        attachScreenshot(named: "load-tools-stack-replacement-confirmation")
        let cancel = app.buttons["取消"]
        if cancel.exists && cancel.isHittable { cancel.tap() }
        else {
            let dismiss = app.otherElements["PopoverDismissRegion"]
            XCTAssertTrue(dismiss.exists && dismiss.isHittable, "The native popover must expose its dismiss region")
            dismiss.tap()
        }
        XCTAssertFalse(replacement.waitForExistence(timeout: 1))
        reveal(ten, tappable: false)
        XCTAssertEqual(app.staticTexts.matching(identifier: "10.00 kg").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "移除").count, 1)
        attachScreenshot(named: "load-tools-stack-replacement-cancelled")
    }

    /// Read-only regression for custom label hit regions, distinct week actions,
    /// and the disabled native Save state. Does not create any measurements.
    func testCustomActionTargetsAndWeekEdges() {
        continueAfterFailure = false
        for ax5 in [false, true] {
            let app = launch(ax5: ax5)
            skipOnboarding(app)
            let home = app.scrollViews["home.dashboardScrollView"]
            XCTAssertTrue(home.waitForExistence(timeout: 10))
            func show(_ element: XCUIElement) {
                for _ in 0..<24 {
                    let frame = element.exists ? element.frame : .zero
                    let chrome = (app.navigationBars.allElementsBoundByIndex + app.tabBars.allElementsBoundByIndex).map(\.frame)
                    if frame.width > 0 && frame.height > 0 && app.windows.firstMatch.frame.contains(frame) &&
                        !chrome.contains(where: { $0.intersects(frame) }) && element.isHittable { return }
                    let up = frame.height <= 0 || frame.midY >= app.windows.firstMatch.frame.midY
                    home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.3))
                        .press(forDuration: 0.01, thenDragTo: home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.3 : 0.7)),
                               withVelocity: .slow, thenHoldForDuration: 0.1)
                }
                attachNote(app.debugDescription, named: "custom-action-unreachable")
                XCTFail("Custom action must be fully visible before checking its target")
            }
            func target(_ button: XCUIElement) {
                show(button)
                XCTAssertGreaterThanOrEqual(button.frame.width, 44)
                XCTAssertGreaterThanOrEqual(button.frame.height, 44)
                XCTAssertTrue(button.isEnabled && button.isHittable)
            }
            let previous = app.buttons["home.calendar.previousWeek"]
            let next = app.buttons["home.calendar.nextWeek"]
            target(previous); target(next)
            let weekLabel = app.staticTexts["home.calendar.weekLabel"]
            XCTAssertTrue(weekLabel.exists)
            let originalWeek = weekLabel.label
            XCTAssertFalse(originalWeek.isEmpty)
            previous.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
            XCTAssertNotEqual(weekLabel.label, originalWeek, "Left-edge tap must activate only Previous week")
            target(next)
            next.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            XCTAssertEqual(weekLabel.label, originalWeek, "Right-edge tap must restore the original week")
            attachNote(app.debugDescription, named: "custom-week-targets-AX5-\(ax5)")
            attachScreenshot(named: "button-week-AX5-\(ax5)")

            let log = app.buttons["home.weight.log"]
            target(log)
            log.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
            XCTAssertTrue(app.navigationBars["体重"].waitForExistence(timeout: 5))
            let record = app.buttons.matching(NSPredicate(format: "label IN %@", ["记录", "Log"])).firstMatch
            XCTAssertTrue(record.exists && record.isHittable); record.tap()
            let save = app.buttons["保存"]
            XCTAssertTrue(save.waitForExistence(timeout: 5))
            XCTAssertFalse(save.isEnabled, "Empty weight must keep the native Save button disabled")
            if ax5 {
                XCTAssertEqual(app.pickerWheels.count, 3, "Accessibility dates use three native columns")
                for wheel in app.pickerWheels.allElementsBoundByIndex {
                    XCTAssertTrue(app.windows.firstMatch.frame.contains(wheel.frame), "Each date column must fit the actual window")
                }
            }
            attachScreenshot(named: "button-weight-disabled-AX5-\(ax5)")
            app.buttons["取消"].tap()
        }
    }

    /// The five system destinations. The vertical toolbar exposes them as
    /// buttons (or static texts), not as an XCUIElementType.tabBar container.
    private let tabLabels = ["Today", "Plans", "Progress", "Exercises", "Settings"]

    private func tabAliases(_ title: String) -> [String] {
        switch title {
        case "Home", "Today", "Start": ["Today", "今日"]
        case "Plan", "Plans": ["Plans", "计划"]
        case "Stats", "History", "Progress": ["Progress", "进展"]
        case "Exercises": ["Exercises", "动作"]
        default: ["Settings", "设置"]
        }
    }

    private func launch(ax5: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if ax5 {
            // UICTContentSizeCategoryAccessibilityXXXL is AX5, the largest
            // Dynamic Type category (confirmed against the simulator dyld cache).
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",
                                    "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    private func skipOnboarding(_ app: XCUIApplication) {
        let skip = app.buttons["跳过入门"]
        if skip.waitForExistence(timeout: 5) { skip.tap() }
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIApplication().screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func moreButton(_ app: XCUIApplication) -> XCUIElement? {
        // Duo's vertical system toolbar is not exposed as XCUIElementType.tabBar.
        let matches = app.buttons.matching(NSPredicate(format:
            "identifier IN %@ OR label IN %@", ["更多", "More", "ellipsis"], ["更多", "More"]))
        if let button = matches.allElementsBoundByIndex.first(where: { $0.isHittable }) { return button }
        attachNote(app.debugDescription, named: "missing-system-more-AX")
        return nil
    }

    /// Compact layouts may put overflow destinations in the system More list.
    /// Inspect that list without starting or creating a workout.
    private func assertSystemTabBar(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        var overflow: [String] = []
        for label in tabLabels {
            let predicate = NSPredicate(format: "label IN %@", tabAliases(label))
            let button = app.buttons.matching(predicate).firstMatch
            let text = app.staticTexts.matching(predicate).firstMatch
            if !(button.exists && button.isHittable) && !(text.exists && text.isHittable) {
                overflow.append(label)
            }
        }
        if !overflow.isEmpty, let more = moreButton(app) {
            more.tap()
            for label in overflow {
                let predicate = NSPredicate(format: "label IN %@", tabAliases(label))
                let text = app.staticTexts.matching(predicate).firstMatch
                let button = app.buttons.matching(predicate).firstMatch
                XCTAssertTrue(text.waitForExistence(timeout: 3) || (button.exists && button.isHittable),
                              "Missing system overflow destination: \(label)", file: file, line: line)
            }
            tapTab(app, "Home")
        } else {
            XCTAssertTrue(overflow.isEmpty, "Missing system tabs: \(overflow)", file: file, line: line)
        }
    }

    private func assertHomeContent(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let home = app.scrollViews["home.dashboardScrollView"]
        XCTAssertTrue(home.waitForExistence(timeout: 20),
                      "Home did not load", file: file, line: line)
        assertContentViewport(app, anchors: ["home.dashboardScrollView"], file: file, line: line)
    }

    /// No custom 2x3 sidebar grid and no floating posture capsule may replace
    /// the system tab bar. A `.any` descendants query with
    /// `matching(identifier:).firstMatch` never throws on duplicate matches.
    private func assertNoCustomChrome(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for identifier in ["duo.posture", "duo.section.plans", "duo.section.home"] {
            let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            XCTAssertFalse(element.exists,
                           "Custom sidebar/posture chrome '\(identifier)' must not replace the system tab bar",
                           file: file, line: line)
        }
    }

    private func tapTab(_ app: XCUIApplication, _ label: String) {
        let predicate = NSPredicate(format: "label IN %@", tabAliases(label))
        let button = app.buttons.matching(predicate).firstMatch
        if button.waitForExistence(timeout: 3), button.isHittable { button.tap() }
        else if let more = moreButton(app) {
            more.tap()
            let text = app.staticTexts.matching(predicate).firstMatch
            let menuButton = app.buttons.matching(predicate).firstMatch
            if menuButton.exists && menuButton.isHittable { menuButton.tap() }
            else { XCTAssertTrue(text.waitForExistence(timeout: 3) && text.isHittable); text.tap() }
        } else {
            XCTFail("Destination '\(label)' is not tappable"); return
        }
        if label == "Stats" || label == "History" {
            let segments = app.segmentedControls["progress.sections"]
            XCTAssertTrue(segments.waitForExistence(timeout: 10))
            let labels = label == "Stats" ? ["Statistics", "统计"] : ["History", "历史"]
            let segment = segments.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
            XCTAssertTrue(segment.waitForExistence(timeout: 5)); segment.tap()
        } else if label == "Start" {
            let actions = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["home.resumeWorkout", "home.startWorkout", "home.startPlannedWorkout"]))
            let start = actions.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? actions.firstMatch
            XCTAssertTrue(start.waitForExistence(timeout: 10) && start.isHittable); start.tap()
        }
    }

    private let orientations: [(name: String, value: UIDeviceOrientation)] = [
        ("portrait", .portrait), ("landscape-left", .landscapeLeft),
        ("landscape-right", .landscapeRight), ("portrait-upside-down", .portraitUpsideDown),
    ]

    private func attachNote(_ text: String, named name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// XCUIDevice reports the requested sensor orientation, not the app's
    /// interface orientation. Require matching window aspect as additional
    /// evidence; a 180-degree change cannot be established from aspect alone.
    private func rotate(_ app: XCUIApplication, to target: (name: String, value: UIDeviceOrientation)) -> Bool {
        let before = app.windows.firstMatch.frame
        XCUIDevice.shared.orientation = target.value
        let landscape = target.value == .landscapeLeft || target.value == .landscapeRight
        for _ in 0..<20 {
            let frame = app.windows.firstMatch.frame
            if frame.width > 0 && frame.height > 0 && (frame.width > frame.height) == landscape { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        let frame = app.windows.firstMatch.frame
        let screenshot = XCUIScreen.main.screenshot()
        let sensor = XCUIDevice.shared.orientation
        let supported = frame.width > 0 && frame.height > 0 &&
            (frame.width > frame.height) == landscape && sensor == target.value
        let verified = supported && target.value != .portraitUpsideDown
        attachNote("requested=\(target.name) sensor=\(sensor.rawValue) beforeWindow=\(before) actualWindow=\(frame) screenshotPixels=\(screenshot.image.size) status=\(verified ? "verified sensor and window aspect" : "SKIPPED: unsupported or interface rotation not independently verifiable")",
                   named: "orientation-\(target.name)-geometry")
        attachScreenshot(named: "orientation-\(target.name)-actual-screen")
        return verified
    }

    /// Poll a short window for any of the candidate strings. Each candidate is
    /// checked with `.exists` (no per-candidate timeout), so a wrong guess costs
    /// milliseconds rather than one full wait per string.
    private func assertAny(_ app: XCUIApplication, _ candidates: [String],
                           _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<20 {
            for candidate in candidates {
                if app.staticTexts[candidate].exists || app.buttons[candidate].exists { return }
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTFail("\(message); looked for \(candidates)", file: file, line: line)
    }

    /// A healthy window can still contain a zero-sized page. Measure the
    /// innermost scrolling container that owns this page's visible content,
    /// and require a real control inside it to remain reachable.
    private func assertContentViewport(_ app: XCUIApplication, anchors: [String],
                                       file: StaticString = #filePath, line: UInt = #line) {
        let marker = NSPredicate(format: "label IN %@", anchors)
        let containers = app.scrollViews.allElementsBoundByIndex +
            app.collectionViews.allElementsBoundByIndex + app.tables.allElementsBoundByIndex
        let owners = containers.filter { container in
            anchors.contains(container.identifier) || container.staticTexts.matching(marker).firstMatch.exists ||
                container.buttons.matching(marker).firstMatch.exists ||
                container.switches.matching(marker).firstMatch.exists
        }
        guard let viewport = owners.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
            XCTFail("No content viewport found for \(anchors)", file: file, line: line)
            return
        }
        let frame = viewport.frame
        let window = app.windows.firstMatch.frame
        let visible = frame.intersection(window)
        attachNote("page=\(anchors) viewport=\(frame) window=\(window) intersection=\(visible)",
                   named: "content-viewport-\(anchors.first ?? "page")")
        XCTAssertGreaterThan(frame.width, 0, "Page content has no width", file: file, line: line)
        XCTAssertGreaterThan(frame.height, 0, "Page content has no height", file: file, line: line)
        XCTAssertTrue(!visible.isNull && visible.width > 0 && visible.height > 0,
                      "Page content is outside the app window", file: file, line: line)
        let controls = viewport.buttons.allElementsBoundByIndex + viewport.switches.allElementsBoundByIndex +
            viewport.segmentedControls.allElementsBoundByIndex + viewport.pickers.allElementsBoundByIndex +
            viewport.textFields.allElementsBoundByIndex
        XCTAssertTrue(controls.contains(where: { $0.isHittable }),
                      "No ordinary page control is reachable inside its content viewport", file: file, line: line)
    }

    // MARK: - Actual simulator state (operator controls hinge posture)

    func testCurrentSimulatorStateKeepsSystemNavigation() {
        let app = launch()
        skipOnboarding(app)
        assertHomeContent(app)
        assertSystemTabBar(app)
        assertNoCustomChrome(app)
        assertContentViewport(app, anchors: ["home.dashboardScrollView"])
        attachNote("Actual app window: \(app.windows.firstMatch.frame); device orientation: \(XCUIDevice.shared.orientation.rawValue). Hinge posture is operator-controlled and is not inferred by this test.", named: "current-simulator-state")
        attachScreenshot(named: "duo-current-state-system-navigation")
    }

    // MARK: - Five destinations and both Progress sections render real content

    /// Walks five destinations plus both Progress sections. Assertions use text
    /// rendered inside each screen's List/Form, not `navigationTitle` (which
    /// the vertical-toolbar layout may not expose as a queryable static text)
    /// and not `searchable` prompts (which are placeholders).
    func testEveryContentTabRendersItsScreen() {
        let app = launch()
        skipOnboarding(app)
        assertSystemTabBar(app)

        let screens: [(tab: String, strings: [String])] = [
            ("Plan",      ["新建例程"]),
            ("Stats",     ["训练次数", "Workouts", "完成组数", "Completed sets"]),
            ("Exercises", ["按肌群探索", "清除筛选", "只看收藏"]),
            ("History",   ["筛选", "Filters"]),
            ("Settings",  ["数据保存在本机", "Stored on this device", "训练偏好", "Training preferences"]),
            ("Home",      ["home.dashboardScrollView"]),
        ]
        let original = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = original }
        var supportedCount = 0
        for orientation in orientations {
            XCTContext.runActivity(named: "Actual rotation: \(orientation.name)") { _ in
                guard rotate(app, to: orientation) else { return }
                supportedCount += 1
                for screen in screens {
                    tapTab(app, screen.tab)
                    if screen.tab == "Home" { assertHomeContent(app) }
                    else { assertAny(app, screen.strings, "\(orientation.name): tapping \(screen.tab) did not show its screen") }
                    if screen.tab == "History" {
                        let empty = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["还没有训练记录", "No workouts yet"])).firstMatch
                        let record = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]{4}-[0-9]{2}-[0-9]{2} · .*" )).firstMatch
                        XCTAssertTrue(empty.waitForExistence(timeout: 2) || record.exists, "History must show its real empty state or a dated workout row")
                    }
                    assertContentViewport(app, anchors: screen.strings)
                    attachNote(app.debugDescription, named: "duo-\(orientation.name)-\(screen.tab)-AX")
                    attachScreenshot(named: "duo-\(orientation.name)-\(screen.tab)")
                }
            }
        }
        XCTAssertGreaterThan(supportedCount, 0, "No requested orientation could be verified")
    }

    /// No Start/save action is used: only unsaved input and nested-sheet cancel.
    /// Run without an active or scheduled workout; a scheduled workout may make
    /// the Start action open a different flow.
    func testDraftSurvivesRotationAndCancelReturnsToPlan() {
        let app = launch()
        skipOnboarding(app)
        tapTab(app, "Plan")
        assertAny(app, ["新建例程"], "Plan did not open")
        tapTab(app, "Start")
        let freestyle = app.buttons["自由训练，随时添加动作"]
        XCTAssertTrue(freestyle.waitForExistence(timeout: 10), "An empty-store Start chooser is required")
        freestyle.tap()
        let name = app.textFields["训练名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        let draft = "Duo QA \(UUID().uuidString.prefix(8))"
        name.typeText(draft)
        // The saved app language can override the launch locale. Failure AX
        // evidence exposed English Cancel in both nested navigation bars.
        func cancelControl() -> XCUIElement {
            let candidates = app.navigationBars.buttons.matching(
                NSPredicate(format: "label == %@ OR label == %@", "取消", "Cancel"))
            return candidates.allElementsBoundByIndex.last(where: { $0.isHittable }) ?? candidates.firstMatch
        }
        let original = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = original }
        var supportedCount = 0
        for orientation in orientations {
            XCTContext.runActivity(named: "Draft rotation: \(orientation.name)") { _ in
                guard rotate(app, to: orientation) else { return }
                supportedCount += 1
                XCTAssertTrue(name.waitForExistence(timeout: 5))
                XCTAssertEqual(name.value as? String, draft, "Draft input changed after \(orientation.name)")
                XCTAssertTrue(cancelControl().isHittable, "Cancel is hidden after rotation")
            }
        }
        XCTAssertGreaterThan(supportedCount, 0)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        attachNote("before: app=\(app.state.rawValue) springboard=\(springboard.state.rawValue)", named: "draft-background-before")
        springboard.activate()
        let background = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.state == .runningBackground || app.state == .runningBackgroundSuspended }, object: app)
        let backgroundResult = XCTWaiter.wait(for: [background], timeout: 10)
        attachNote("after SpringBoard activation: app=\(app.state.rawValue) springboard=\(springboard.state.rawValue) waiter=\(backgroundResult.rawValue)", named: "draft-background-observed")
        XCTAssertEqual(backgroundResult, .completed, "App background state was not observed")
        app.activate()
        let foreground = app.wait(for: .runningForeground, timeout: 10)
        attachNote("after app activation: app=\(app.state.rawValue) springboard=\(springboard.state.rawValue)", named: "draft-foreground-observed")
        XCTAssertTrue(foreground)
        XCTAssertEqual(name.value as? String, draft); XCTAssertTrue(cancelControl().isHittable)
        cancelControl().tap()
        XCTAssertTrue(freestyle.waitForExistence(timeout: 10), "Draft cancel did not return to chooser")
        cancelControl().tap()
        assertHomeContent(app)
        tapTab(app, "Plan")
        assertAny(app, ["新建例程"], "Plan became unreachable after cancelling the Home start action")
        XCTAssertFalse(name.exists, "Discarded draft is still presented")
        attachScreenshot(named: "duo-draft-cancel-restores-plan")
    }

    /// Settings remains an actual system destination in the five-tab shell.
    func testSettingsGearOpensSheet() {
        let app = launch()
        skipOnboarding(app)
        assertHomeContent(app)
        tapTab(app, "Settings")
        assertAny(app, ["数据保存在本机", "Stored on this device", "训练偏好", "Training preferences"], "Settings destination did not open")
        attachScreenshot(named: "duo-settings-sheet")
    }

    /// The Today start/resume action must open a real flow. Depending on saved
    /// state it presents weigh-in, the chooser, or the active workout.
    func testStartTabOpensAStartFlow() {
        let app = launch()
        skipOnboarding(app)
        assertSystemTabBar(app)
        tapTab(app, "Start")
        assertAny(app, ["开始前称重（可选）", "不称重，直接开始", "自由训练，随时添加动作", "第 1 组", "Set 1"],
                  "Today start/resume action did not present a start flow")
        attachScreenshot(named: "duo-start-flow")
    }

    /// Exercise both SwiftUI report generators and their page previews.
    func testStatsExportMenuStillPresent() {
        let app = launch()
        skipOnboarding(app)
        tapTab(app, "Stats")
        XCTAssertTrue(app.buttons["导出报告"].waitForExistence(timeout: 15),
                      "Stats export control missing after SwiftUI PDF refactor")
        app.buttons["导出报告"].tap()
        app.buttons["当前指标文字PDF"].tap()
        let previewDone = app.buttons["document.close"]
        XCTAssertTrue(previewDone.waitForExistence(timeout: 15), "Text PDF preview did not open")
        XCTAssertTrue(app.scrollViews["document.preview"].exists)
        XCTAssertTrue(app.staticTexts["openGym 原生训练报告"].exists, "Text report page is blank")
        attachScreenshot(named: "duo-text-report-swiftui")
        previewDone.tap()

        app.buttons["导出报告"].tap()
        app.buttons["图形报告与日期范围"].tap()
        let generate = app.buttons["生成并预览图形 PDF"]
        for _ in 0..<8 where !generate.isHittable { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(generate.isHittable, "Graphical PDF generator is unreachable")
        generate.tap()
        XCTAssertTrue(previewDone.waitForExistence(timeout: 15), "Graphical PDF preview did not open")
        XCTAssertTrue(app.staticTexts["openGym 训练报告"].firstMatch.exists, "Graphical report page is blank")
        attachScreenshot(named: "duo-graph-report-swiftui")
        previewDone.tap()
        app.buttons["report.close"].tap()
        XCTAssertTrue(app.buttons["导出报告"].waitForExistence(timeout: 10), "Report did not return to Stats")
    }

    /// Visual overview only; the separate census case verifies all 84 dates.
    func testActivityHeatmapVisualOverview() {
        let app = launch()
        skipOnboarding(app)
        tapTab(app, "Home")
        let home = app.scrollViews["home.dashboardScrollView"]
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        func scroll(up: Bool) {
            let start = home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.65 : 0.35))
            let end = home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.35 : 0.65))
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        func exposed(_ element: XCUIElement) -> Bool {
            guard element.exists else { return false }
            let frame = element.frame
            let window = app.windows.firstMatch.frame
            let chrome = (app.navigationBars.allElementsBoundByIndex + app.tabBars.allElementsBoundByIndex).map(\.frame)
            return frame.width > 0 && frame.height > 0 && window.contains(frame) &&
                !chrome.contains(where: { $0.width > 0 && $0.height > 0 && $0.intersects(frame) })
        }
        func show(_ element: XCUIElement) {
            for _ in 0..<20 {
                if exposed(element) { return }
                let frame = element.exists ? element.frame : .zero
                scroll(up: frame.width <= 0 || frame.height <= 0 || frame.midY >= app.windows.firstMatch.frame.midY)
            }
            attachNote(app.debugDescription, named: "activity-overview-unreachable-AX")
            XCTAssertTrue(exposed(element), "Overview content must actually be visible")
        }
        func receipt(_ phase: String) {
            attachNote("Visual overview only; no 84-date census or posture claim.\n" + app.debugDescription, named: "activity-overview-\(phase)-AX")
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "activity-overview-\(phase)"; attachment.lifetime = .keepAlways; add(attachment)
        }
        let heatmap = app.descendants(matching: .any).matching(identifier: "activity.heatmap").firstMatch
        let legend = app.descendants(matching: .any).matching(identifier: "activity.legend").firstMatch
        let guide = app.descendants(matching: .any).matching(identifier: "activity.guide").firstMatch
        show(guide)
        show(legend)
        XCTAssertTrue(heatmap.exists)
        let title = heatmap.staticTexts.matching(NSPredicate(format: "label IN %@", ["近 12 周训练频率", "Training frequency over the last 12 weeks"])).firstMatch
        show(title)
        XCTAssertTrue(exposed(title), "Heatmap title must be visible in the top overview")
        XCTAssertTrue(exposed(legend) && exposed(guide), "Legend and guide must be visible with the title")
        XCTAssertTrue(["每格一天。点选日期，查看当天的准确训练次数。", "Each mark is one day. Select a date to see the exact workout count."].contains(guide.label))
        receipt("top-guide-and-legend")

        let now = Date()
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let latest = app.buttons["activity.day." + formatter.string(from: now)]
        show(latest)
        XCTAssertTrue(latest.isHittable); latest.tap()
        XCTAssertTrue(["选中", "Selected"].contains(latest.value as? String ?? ""))
        let selection = app.descendants(matching: .any).matching(identifier: "activity.selection").firstMatch
        show(selection)
        let dates = ["zh_CN", "en_US", "en_GB"].map {
            now.formatted(.dateTime.year().month().day().locale(Locale(identifier: $0)))
        }
        XCTAssertTrue(dates.contains(where: { selection.label.contains($0) }) || selection.label.contains(latest.label),
                      "Selection details must name today's selected date")
        receipt("latest-selected-details")
    }

    /// Verifies adaptive date order, usable targets, and same-instance selection.
    /// Real hinge/resize phases are opt-in and controlled by the operator.
    func testActivityHeatmapAdaptsAndSelectsDays() throws {
        let checkpoints = ProcessInfo.processInfo.environment["OPENGYM_ACTIVITY_LAYOUT_CHECKPOINTS"] == "1"
        let skipPublicRotation = ProcessInfo.processInfo.environment["OPENGYM_ACTIVITY_SKIP_PUBLIC_ROTATION"] == "1"
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = calendar.startOfDay(for: Date())
        let expected = (-83...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .map { "activity.day." + formatter.string(from: $0) }
        let selectedID = expected[82]
        for ax5 in [false, true] {
            let app = launch(ax5: ax5)
            skipOnboarding(app)
            tapTab(app, "Home")
            let home = app.scrollViews["home.dashboardScrollView"]
            let grid = app.descendants(matching: .any).matching(identifier: "activity.grid").firstMatch
            let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "activity.day."))
            func chromeFrames(_ window: CGRect) -> [CGRect] {
                (app.navigationBars.allElementsBoundByIndex + app.tabBars.allElementsBoundByIndex)
                    .map(\.frame).filter { $0.width > 0 && $0.height > 0 && $0.intersects(window) }
            }
            func fullyExposed(_ frame: CGRect, window: CGRect, chrome: [CGRect]) -> Bool {
                window.insetBy(dx: -1, dy: -1).contains(frame) && !chrome.contains { $0.intersects(frame) }
            }
            func scroll(up: Bool) {
                // Short, overlapping drags avoid skipping a complete row in
                // short landscape viewports; the ending hold removes inertia.
                let start = home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.65 : 0.35))
                let end = home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.35 : 0.65))
                start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            func show(_ id: String) -> XCUIElement {
                let day = app.buttons[id]
                for _ in 0..<20 {
                    let window = app.windows.firstMatch.frame
                    let chrome = chromeFrames(window)
                    if day.exists {
                        let frame = day.frame
                        if frame.width > 0 && frame.height > 0 {
                            if fullyExposed(frame, window: window, chrome: chrome), day.isHittable { return day }
                            if frame.midY < window.midY { scroll(up: false); continue }
                        }
                    }
                    if id == expected[0], grid.exists, grid.frame.minY < window.minY { scroll(up: false) }
                    else { scroll(up: true) }
                }
                XCTFail("Date is not fully exposed and reachable: \(id)")
                return day
            }
            func census(_ phase: String) -> (width: CGFloat, columns: Int) {
                _ = show(expected[0]) // Begin with a fully exposed, reachable first date.
                var reached: Set<String> = []
                var columns = 0
                var width: CGFloat = 0
                for pass in 0..<20 {
                    let window = app.windows.firstMatch.frame
                    let chrome = chromeFrames(window)
                    // Read each live property only once per snapshot; all
                    // sorting, ordering and overlap work uses these values.
                    let visible = days.allElementsBoundByIndex.compactMap { day -> (id: String, frame: CGRect, element: XCUIElement)? in
                        let frame = day.frame
                        guard frame.width > 0, frame.height > 0, frame.intersects(window) else { return nil }
                        return (day.identifier, frame, day)
                    }
                    let ordered = visible.sorted {
                        abs($0.frame.minY - $1.frame.minY) > 1 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX
                    }
                    XCTAssertEqual(ordered.map(\.id), ordered.map(\.id).sorted(), "Dates must reflow in chronological row-major order")
                    var rowY: CGFloat?
                    var rowCount = 0
                    for day in ordered {
                        XCTAssertGreaterThanOrEqual(day.frame.width, 43, "Date touch target is narrower than 44pt plus AX rounding")
                        XCTAssertGreaterThanOrEqual(day.frame.height, 43, "Date touch target is shorter than 44pt plus AX rounding")
                        XCTAssertGreaterThanOrEqual(day.frame.minX, window.minX - 1)
                        XCTAssertLessThanOrEqual(day.frame.maxX, window.maxX + 1)
                        if let y = rowY, abs(day.frame.minY - y) <= 1 { rowCount += 1 }
                        else { columns = max(columns, rowCount); rowY = day.frame.minY; rowCount = 1 }
                        // Partially clipped cells and cells behind system
                        // chrome can have no legal XCTest activation point.
                        if !reached.contains(day.id), fullyExposed(day.frame, window: window, chrome: chrome),
                           day.element.isHittable { reached.insert(day.id) }
                    }
                    columns = max(columns, rowCount)
                    // Compare adjacent cells and row bands only: diagonals do
                    // not represent the calendar's horizontal/vertical spacing.
                    var previous: (minY: CGFloat, maxY: CGFloat, maxX: CGFloat)?
                    for day in ordered {
                        if let row = previous {
                            if abs(day.frame.minY - row.minY) <= 1 {
                                XCTAssertGreaterThanOrEqual(day.frame.minX - row.maxX, 7,
                                                            "Adjacent date targets need at least 8pt spacing plus AX rounding")
                                previous = (row.minY, max(row.maxY, day.frame.maxY), day.frame.maxX)
                                continue
                            }
                            XCTAssertGreaterThanOrEqual(day.frame.minY - row.maxY, 7,
                                                        "Adjacent calendar rows need at least 8pt spacing plus AX rounding")
                        }
                        previous = (day.frame.minY, day.frame.maxY, day.frame.maxX)
                    }
                    for (index, day) in ordered.enumerated() {
                        for other in ordered.dropFirst(index + 1) {
                            let overlap = day.frame.intersection(other.frame)
                            XCTAssertTrue(overlap.isNull || overlap.width <= 1 || overlap.height <= 1,
                                          "Date targets overlap: \(day.id), \(other.id)")
                        }
                    }
                    if grid.exists { width = max(width, grid.frame.width) }
                    if reached.count == 84 { break }
                    if pass < 19 { scroll(up: true) }
                }
                XCTAssertEqual(reached, Set(expected), "All 84 dates must be reachable by vertical scrolling")
                XCTAssertGreaterThan(width, 0)
                attachNote("phase=\(phase) ax5=\(ax5) width=\(width) fullRowColumns=\(columns) reached=\(reached.count) appState=\(app.state.rawValue)", named: "activity-layout-\(phase)")
                attachScreenshot(named: "activity-layout-\(phase)-\(ax5 ? "AX5" : "normal")")
                return (width, columns)
            }
            var receipts: [String: (width: CGFloat, columns: Int)] = [:]
            receipts["baseline"] = census("baseline")
            let oldest = show(expected[0]); oldest.tap()
            XCTAssertEqual(oldest.value as? String, "选中")
            let latest = show(expected[83]); latest.tap()
            XCTAssertEqual(latest.value as? String, "选中")
            let selected = show(selectedID)
            // Tap outside the 22pt marker, inside its independent 44pt target.
            selected.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
            XCTAssertEqual(selected.value as? String, "选中")
            if checkpoints {
                let phases = ax5 ? ["wide", "narrow"] : ["wide", "rotated", "partial", "narrow"]
                var previousWidth = receipts["baseline"]!.width
                for phase in phases {
                    let id = UUID().uuidString
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opengym-activity-layout-" + id, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let ready = folder.appendingPathComponent("ready.json")
                    let continuation = folder.appendingPathComponent("continue.json")
                    let data = try JSONSerialization.data(withJSONObject: ["id": id, "phase": phase, "ax5": ax5, "selectedID": selectedID, "beforeWidth": Double(previousWidth)], options: [.sortedKeys])
                    try data.write(to: ready, options: .atomic)
                    print("OPENGYM_ACTIVITY_LAYOUT_READY \(ready.path)")
                    let resumed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                        guard let data = try? Data(contentsOf: continuation),
                              let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
                        return payload["id"] as? String == id
                    }, object: nil)
                    guard XCTWaiter.wait(for: [resumed], timeout: 180) == .completed else {
                        XCTFail("Operator checkpoint timed out: \(phase), AX5=\(ax5)"); return
                    }
                    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
                    // No launch/terminate occurs between checkpoints. Dates and
                    // selection must survive actual operator-driven resizing.
                    receipts[phase] = census(phase)
                    let retained = show(selectedID)
                    XCTAssertEqual(retained.value as? String, "选中", "Selection changed after \(phase)")
                    XCTAssertTrue(retained.isHittable)
                    previousWidth = receipts[phase]!.width
                }
                if let wide = receipts["wide"], let narrow = receipts["narrow"] {
                    XCTAssertGreaterThan(wide.width, narrow.width, "No actual wide-to-narrow container change was observed")
                    XCTAssertGreaterThan(wide.columns, narrow.columns, "Wider containers must fit more date columns")
                }
            } else if skipPublicRotation {
                attachNote("SKIPPED by explicit OPENGYM_ACTIVITY_SKIP_PUBLIC_ROTATION=1 request: public rotation only. Current-state normal/AX5 census, 84-date reachability, geometry, spacing, target-edge taps and selection assertions still ran. No resize/fold acceptance is claimed.", named: "activity-public-rotation-requested-skip-AX5-\(ax5)")
            } else {
                // Public rotation is separate evidence from operator-driven
                // Duo folding. An accepted sensor request alone is insufficient.
                let turns: [(name: String, value: UIDeviceOrientation)] = [
                    ("landscape-left", .landscapeLeft), ("portrait", .portrait),
                ]
                for turn in turns {
                    let beforeWindow = app.windows.firstMatch.frame
                    let beforeGrid = grid.frame.width
                    let verified = rotate(app, to: turn)
                    let afterWindow = app.windows.firstMatch.frame
                    let afterGrid = grid.frame.width
                    guard verified && (abs(afterWindow.width - beforeWindow.width) > 1 || abs(afterGrid - beforeGrid) > 1) else {
                        attachNote("SKIPPED: no independently verified container resize. requested=\(turn.name) windowBefore=\(beforeWindow) windowAfter=\(afterWindow) gridBefore=\(beforeGrid) gridAfter=\(afterGrid)", named: "activity-rotation-\(turn.name)-skipped")
                        continue
                    }
                    receipts[turn.name] = census("public-rotation-" + turn.name)
                    let retained = show(selectedID)
                    XCTAssertEqual(retained.value as? String, "选中", "Selection changed after actual public rotation")
                    XCTAssertTrue(retained.isHittable)
                }
                let observed = receipts.values.sorted { $0.width < $1.width }
                if let narrow = observed.first, let wide = observed.last, wide.width - narrow.width > 1 {
                    XCTAssertGreaterThan(wide.columns, narrow.columns, "An actually wider grid must reflow into more columns")
                }
            }
            app.terminate() // Only the font-mode boundary starts a new instance.
        }
    }

    // MARK: - Dynamic Type

    /// Explorer selection is local state. The default run never writes body;
    /// the backed-up phone fixture can opt into a female/male preference roundtrip.
    func testUpstreamBodyMapSupportsBothViews() {
        let app = launch()
        skipOnboarding(app)
        tapTab(app, "Exercises")
        let explore = app.buttons["按肌群探索"]
        XCTAssertTrue(explore.waitForExistence(timeout: 10)); explore.tap()
        func scroll(up: Bool) {
            let candidates = app.collectionViews.allElementsBoundByIndex + app.tables.allElementsBoundByIndex + app.scrollViews.allElementsBoundByIndex
            let window = app.windows.firstMatch.frame
            let present = candidates.filter { $0.exists && $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.intersects(window) }
            // Duo's collection view exists and contains hittable children even
            // when the container itself reports isHittable=false.
            guard let list = present.first(where: { $0.isHittable }) ?? present.first else {
                attachNote(app.debugDescription, named: "bodymap-missing-scroll-container-AX")
                XCTFail("Body explorer has no real scrolling container"); return
            }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.65 : 0.35))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.35 : 0.65))
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        func reveal(_ element: XCUIElement, towardStart: Bool = false) {
            var up = !towardStart
            for _ in 0..<12 {
                if element.exists && element.isHittable { return }
                if element.exists, element.frame.height > 0, element.frame.width > 0 {
                    up = element.frame.midY >= app.windows.firstMatch.frame.midY
                }
                scroll(up: up)
            }
            attachNote(app.debugDescription, named: "bodymap-unreachable-control-AX")
            XCTAssertTrue(element.exists && element.isHittable, "Body explorer control is unreachable")
        }
        func receipt(_ phase: String) {
            attachNote(app.debugDescription, named: "bodymap-\(phase)-AX")
            let screen = XCTAttachment(screenshot: app.screenshot())
            screen.name = "bodymap-\(phase)"; screen.lifetime = .keepAlways; add(screen)
        }
        let front = app.descendants(matching: .any).matching(identifier: "bodymap.male.front").firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 10), "This fixture requires the existing male body preference")
        XCTAssertGreaterThan(front.frame.width, 0); XCTAssertGreaterThan(front.frame.height, 0)
        XCTAssertEqual(front.value as? String, "胸", "Explorer must initially select chest")
        receipt("male-front")
        let backControl = app.segmentedControls.buttons.matching(NSPredicate(format: "label IN %@", ["背面", "Back"])).firstMatch
        XCTAssertTrue(backControl.isHittable); backControl.tap()
        let back = app.descendants(matching: .any).matching(identifier: "bodymap.male.back").firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(back.frame.width, 0); XCTAssertGreaterThan(back.frame.height, 0)
        receipt("male-back")

        // These are real upstream catalogue names. Biceps is a secondary target
        // of alternate lateral pulldown, so the explorer must include it too.
        let chestExercise = app.staticTexts["above head chest stretch"]
        reveal(chestExercise)
        XCTAssertTrue(chestExercise.isHittable, "Initial chest exercise list is missing")
        let muscle = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "肌群")).firstMatch
        reveal(muscle, towardStart: true)
        XCTAssertTrue(muscle.exists && muscle.isHittable); muscle.tap()
        let biceps = app.buttons["肱二"]
        XCTAssertTrue(biceps.waitForExistence(timeout: 5)); biceps.tap()
        reveal(back, towardStart: true)
        XCTAssertEqual(back.value as? String, "肱二", "Selected muscle must update the rendered diagram")
        let related = app.staticTexts["alternate lateral pulldown"]
        reveal(related)
        XCTAssertTrue(related.isHittable, "Selecting biceps must show its related upstream exercise")
        XCTAssertFalse(chestExercise.exists, "Chest-only exercise must leave the biceps result list")
        receipt("biceps-related-exercises")

        if ProcessInfo.processInfo.environment["OPENGYM_BODY_MAP_VERIFY_GENDERS"] == "1" {
            func setBody(_ labels: [String]) {
                tapTab(app, "Settings")
                let preference = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "身体图偏好")).firstMatch
                let appearancePage = app.navigationBars.matching(NSPredicate(format: "identifier IN %@", ["外观与首页", "Look & Home"])).firstMatch
                if !preference.exists && !appearancePage.exists {
                    let appearance = app.buttons.matching(NSPredicate(format: "label IN %@", ["外观与首页", "Look & Home"])).firstMatch
                    reveal(appearance)
                    guard appearance.exists && appearance.isHittable else { receipt("missing-appearance"); return }
                    appearance.tap()
                }
                reveal(preference, towardStart: true)
                guard preference.exists && preference.isHittable else { receipt("missing-body-preference"); return }
                preference.tap()
                let choice = app.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
                guard choice.waitForExistence(timeout: 5) && choice.isHittable else {
                    receipt("missing-body-choice"); XCTFail("Body preference choice is unavailable"); return
                }
                choice.tap()
            }
            // The runner separately verifies the original key's exact presence
            // and value. This UI roundtrip restores male even if a later check fails.
            defer { setBody(["男性体型", "Male body"]) }
            setBody(["女性体型", "Female body"])
            tapTab(app, "Exercises") // Same explorer instance; no data-seeding launch.
            let frontControl = app.segmentedControls.buttons.matching(NSPredicate(format: "label IN %@", ["正面", "Front"])).firstMatch
            reveal(frontControl, towardStart: true)
            XCTAssertTrue(frontControl.exists && frontControl.isHittable); frontControl.tap()
            let femaleFront = app.descendants(matching: .any).matching(identifier: "bodymap.female.front").firstMatch
            XCTAssertTrue(femaleFront.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(femaleFront.frame.width, 0); XCTAssertGreaterThan(femaleFront.frame.height, 0)
            receipt("female-front")
            XCTAssertTrue(backControl.isHittable); backControl.tap()
            let femaleBack = app.descendants(matching: .any).matching(identifier: "bodymap.female.back").firstMatch
            XCTAssertTrue(femaleBack.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(femaleBack.frame.width, 0); XCTAssertGreaterThan(femaleBack.frame.height, 0)
            receipt("female-back")
        }
    }

    /// The largest accessibility content size must still show all system tab
    /// items. The system compresses the vertical toolbar on its own.
    func testSystemTabBarSurvivesAX5DynamicType() {
        let app = launch(ax5: true)
        skipOnboarding(app)
        assertSystemTabBar(app)
        assertNoCustomChrome(app)
        let home = app.scrollViews["home.dashboardScrollView"]
        XCTAssertTrue(home.waitForExistence(timeout: 10), "Home scroll view is missing at AX5")
        let weekdays = home.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.weekday."))
        var reached: Set<String> = []
        for _ in 0..<8 {
            let window = app.windows.firstMatch.frame
            let visible = weekdays.allElementsBoundByIndex.filter { $0.isHittable }
            for day in visible {
                let frame = day.frame
                XCTAssertGreaterThan(frame.width, 0, "Weekday button has no width")
                XCTAssertGreaterThan(frame.height, 0, "Weekday button has no height")
                let intersection = frame.intersection(window)
                XCTAssertTrue(!intersection.isNull && intersection.width > 0 && intersection.height > 0,
                              "Reachable weekday button is outside the app window")
                reached.insert(day.identifier)
            }
            for (index, day) in visible.enumerated() {
                for other in visible.dropFirst(index + 1) {
                    let overlap = day.frame.intersection(other.frame)
                    XCTAssertTrue(overlap.isNull || overlap.width <= 0 || overlap.height <= 0,
                                  "AX5 weekday targets overlap: \(day.identifier), \(other.identifier)")
                }
            }
            if reached.count == 7 { break }
            home.swipeUp()
        }
        XCTAssertEqual(reached.count, 7, "All seven distinct weekdays must be reachable by vertical scrolling at AX5")
        attachNote("Reached weekday IDs: \(reached.sorted())", named: "AX5-weekday-reachability")
        attachScreenshot(named: "duo-AX5-system-tabbar-and-calendar")
    }
}
