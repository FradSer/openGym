import XCTest

final class OpenGymNativeUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    private func navigate(_ title: String) {
        let labels: [String]
        switch title {
        case "Home", "Start": labels = ["Today", "今日"]
        case "Plan": labels = ["Plans", "计划"]
        case "Stats", "History": labels = ["Progress", "进展"]
        case "Exercises": labels = ["Exercises", "动作"]
        default: labels = [title, "设置"]
        }
        func candidate(_ values: [String]) -> XCUIElement {
            let query = app.buttons.matching(NSPredicate(format: "identifier IN %@ OR label IN %@", values, values))
            return query.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? query.firstMatch
        }
        var target = candidate(labels)
        if !target.exists || !target.isHittable {
            candidate(["More", "更多", "ellipsis"]).tap()
            target = candidate(labels)
            if !target.exists {
                let text = app.staticTexts.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
                XCTAssertTrue(text.waitForExistence(timeout: 5)); text.tap()
            } else { target.tap() }
        } else { target.tap() }
        if title == "Stats" || title == "History" {
            let segments = app.segmentedControls["progress.sections"]
            XCTAssertTrue(segments.waitForExistence(timeout: 10))
            let values = title == "Stats" ? ["Statistics", "统计"] : ["History", "历史"]
            let segment = segments.buttons.matching(NSPredicate(format: "label IN %@", values)).firstMatch
            XCTAssertTrue(segment.waitForExistence(timeout: 5)); segment.tap()
        } else if title == "Start" {
            let start = candidate(["home.resumeWorkout", "home.startWorkout", "home.startPlannedWorkout"])
            XCTAssertTrue(start.waitForExistence(timeout: 10) && start.isHittable)
            start.tap()
        }
    }

    /// Full local UI roundtrip on a backed-up QA simulator. Leaves its
    /// uniquely named plan and workout for review; no JSON seeding or cleanup.
    func testScheduledRoutineStartsWithPlannedSets() throws {
        let routineName = ProcessInfo.processInfo.environment["OPENGYM_FULL_FLOW_NAME"] ??
            "Duo QA full flow " + String(UUID().uuidString.prefix(8))
        if routineName.hasPrefix("i18n QA EN ") {
            guard ProcessInfo.processInfo.environment["SIMULATOR_UDID"] == "E8F02659-5D5C-4193-8864-71AF6612DA71" else {
                throw XCTSkip("English i18n fixture is restricted to the independent i18n QA simulator")
            }
        }
        // Exact catalog renderings of the fixed 20 kg × 10-rep prescription.
        let prescriptions = ["20 kg × 10 次", "20 kg × 10 reps"]
        func ordinal(_ number: Int) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label IN %@", ["第 \(number) 组", "Set \(number)"])).firstMatch
        }
        func attach(_ phase: String) {
            let ax = XCTAttachment(string: app.debugDescription)
            ax.name = "full-flow-\(phase)-AX"; ax.lifetime = .keepAlways; self.add(ax)
            let screen = XCTAttachment(screenshot: app.screenshot())
            screen.name = "full-flow-\(phase)"; screen.lifetime = .keepAlways; self.add(screen)
        }
        func require(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
            if !condition { attach("failure") }
            XCTAssertTrue(condition, message, file: file, line: line)
        }
        func checkpoint(_ phase: String) throws {
            attach(phase)
            print("OPENGYM_FULL_FLOW_PHASE \(phase) \(routineName)")
            guard ProcessInfo.processInfo.environment["OPENGYM_FULL_FLOW_OBSERVER"] == "1" else { return }
            let token = UUID().uuidString
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opengym-full-flow-" + token, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let ready = folder.appendingPathComponent("ready.json")
            let continuation = folder.appendingPathComponent("continue.json")
            try JSONSerialization.data(withJSONObject: ["token": token, "phase": phase, "routineName": routineName], options: [.sortedKeys]).write(to: ready, options: .atomic)
            print("OPENGYM_FULL_FLOW_READY \(ready.path)")
            let response = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard let data = try? Data(contentsOf: continuation),
                      let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
                return payload["token"] as? String == token
            }, object: nil)
            let result = XCTWaiter.wait(for: [response], timeout: 45)
            require(result == .completed, "Observer timed out at \(phase)")
            guard result == .completed else { return }
            let payload = try JSONSerialization.jsonObject(with: Data(contentsOf: continuation)) as? [String: Any]
            if payload?["error"] != nil { attach("observer-failure-" + phase) }
            XCTAssertNil(payload?["error"], "Observer rejected \(phase): \(String(describing: payload?["error"]))")
        }
        func button(_ labels: [String]) -> XCUIElement {
            let matches = app.buttons.matching(NSPredicate(format: "identifier IN %@ OR label IN %@", labels, labels))
            return matches.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? matches.firstMatch
        }
        func scroller() -> XCUIElement {
            let home = app.scrollViews["home.dashboardScrollView"]
            if home.exists && home.isHittable { return home }
            let lists = app.collectionViews.allElementsBoundByIndex + app.tables.allElementsBoundByIndex
            let window = app.windows.firstMatch.frame
            return lists.last(where: { $0.isHittable }) ??
                app.scrollViews.allElementsBoundByIndex.last(where: { $0.isHittable }) ??
                lists.last(where: { $0.exists && $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.intersects(window) }) ?? app.collectionViews.firstMatch
        }
        func reveal(_ element: XCUIElement, towardStart: Bool = false, readable: Bool = false) {
            func scroll(up: Bool) {
                let list = scroller()
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.65 : 0.35))
                let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.35 : 0.65))
                start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            var up = !towardStart
            for _ in 0..<24 {
                if element.exists {
                    let frame = element.frame
                    if readable {
                        let viewport = scroller().frame.intersection(app.windows.firstMatch.frame)
                        let chrome = (app.navigationBars.allElementsBoundByIndex + app.tabBars.allElementsBoundByIndex)
                            .map(\.frame).filter { $0.width > 0 && $0.height > 0 }
                        if frame.width > 0, frame.height > 0, viewport.contains(frame),
                           !chrome.contains(where: { $0.intersects(frame) }) { return }
                    } else if element.isHittable { return }
                    if frame.height > 0 {
                        up = frame.midY >= app.windows.firstMatch.frame.midY
                    }
                }
                scroll(up: up)
            }
            if readable && element.exists {
                let frame = element.frame
                let viewport = scroller().frame.intersection(app.windows.firstMatch.frame)
                let chrome = (app.navigationBars.allElementsBoundByIndex + app.tabBars.allElementsBoundByIndex)
                    .map(\.frame).filter { $0.width > 0 && $0.height > 0 }
                require(frame.width > 0 && frame.height > 0 && viewport.contains(frame) && !chrome.contains(where: { $0.intersects(frame) }),
                        "Required content is not fully exposed")
            } else { require(element.exists && element.isHittable, "Required control is unreachable") }
        }
        func tab(_ title: String) {
            let labels: [String], symbol: String
            switch title {
            case "Home", "Start": labels = ["Today", "今日"]; symbol = "house.fill"
            case "Plan": labels = ["Plans", "计划"]; symbol = "calendar"
            case "Stats", "History": labels = ["Progress", "进展"]; symbol = "chart.xyaxis.line"
            case "Exercises": labels = ["Exercises", "动作"]; symbol = "dumbbell.fill"
            default: labels = ["Settings", "设置"]; symbol = "gearshape.fill"
            }
            // SDK exposure varies: the current Duo AX tree puts the exact symbol
            // identifier on the tab's Image child, while its Home shortcut has none.
            let native = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label IN %@", symbol, labels))
            let labelled = app.buttons.matching(NSPredicate(format: "label IN %@", labels))
            let withSymbol = labelled.allElementsBoundByIndex.last {
                $0.isHittable && $0.images.matching(identifier: symbol).firstMatch.exists
            }
            let standard = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", labels))
            let target = native.allElementsBoundByIndex.last(where: { $0.isHittable }) ?? withSymbol ??
                standard.allElementsBoundByIndex.last(where: { $0.isHittable }) ?? native.firstMatch
            require(target.exists && target.isHittable, "Actual system tab is unavailable: \(title)")
            target.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                // Re-query after navigation: removing Home shortcuts changes matching indexes.
                let fresh = self.app.buttons.matching(NSPredicate(format: "label IN %@", labels)).allElementsBoundByIndex
                return fresh.contains { button in
                    button.exists && button.isSelected && (button.identifier == symbol || button.images.matching(identifier: symbol).firstMatch.exists)
                } || self.app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", labels)).allElementsBoundByIndex.contains {
                    $0.exists && $0.isSelected
                }
            }, object: nil)
            require(XCTWaiter.wait(for: [selected], timeout: 5) == .completed, "System tab did not become selected: \(title)")
            if title == "Stats" || title == "History" {
                let segments = app.segmentedControls["progress.sections"]
                require(segments.waitForExistence(timeout: 10), "Progress sections did not appear")
                let values = title == "Stats" ? ["Statistics", "统计"] : ["History", "历史"]
                let segment = segments.buttons.matching(NSPredicate(format: "label IN %@", values)).firstMatch
                require(segment.exists && segment.isHittable, "Required Progress section is unavailable")
                segment.tap()
            }
        }
        func value(_ title: String, equals expected: String) {
            let list = scroller()
            let metricIDs = ["完成组": "workout.summary.sets", "普通工作组容量": "workout.summary.volume",
                             "时长": "workout.summary.duration", "训练次数": "progress.metric.workouts", "完成组数": "progress.metric.sets"]
            let metric = app.descendants(matching: .any).matching(identifier: metricIDs[title] ?? "unused.metric").firstMatch
            func verifyMetric() {
                reveal(metric, readable: true)
                let parts = expected.split(separator: " ", maxSplits: 1).map(String.init)
                require(metric.staticTexts[parts[0]].exists, "\(title) must show exact value \(parts[0])")
                if parts.count == 2 {
                    let units = parts[1] == "kg·次" ? ["kg·次", "kg·reps"] : [parts[1]]
                    require(metric.staticTexts.matching(NSPredicate(format: "label IN %@", units)).firstMatch.exists,
                            "\(title) must retain exact kg·reps unit (localized as kg·次 in Chinese)")
                }
            }
            if metric.exists { verifyMetric(); return }
            let english = ["训练次数": "Workouts", "完成组数": "Completed sets", "完成组": "Completed sets", "普通工作组容量": "Working-set volume"]
            let titles = [title, english[title] ?? title]
            let label = list.staticTexts.matching(NSPredicate(format: "label IN %@", titles)).firstMatch
            reveal(label, readable: true)
            if metric.exists { verifyMetric(); return }
            let actualTitle = label.label
            let candidates = list.cells.containing(.staticText, identifier: actualTitle).allElementsBoundByIndex
                .filter { $0.frame.width > 0 && $0.frame.height > 0 }
            guard let cell = candidates.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
                require(false, "\(title) has no metric row"); return
            }
            let expectedValues = expected == "600.0 kg·次" ? ["600.0 kg·次", "600.0 kg·reps"] : [expected]
            let combined = expectedValues.flatMap { ["\(actualTitle), \($0)", "\(actualTitle)、\($0)"] }
            require(cell.staticTexts.matching(NSPredicate(format: "label IN %@", combined + expectedValues)).firstMatch.exists,
                    "\(title) must show \(expected) or its exact English unit rendering")
        }
        func exercise() -> XCUIElement {
            let matches = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@", "bench press", "杠铃卧推"))
            return matches.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? matches.firstMatch
        }
        func planTargets() {
            let weight = app.textFields["plan.target.weight"]
            require(weight.waitForExistence(timeout: 10), "Plan weight field is missing")
            require(Double((weight.value as? String ?? "").replacingOccurrences(of: ",", with: ".")) == 20, "Plan weight changed")
            let sets = app.steppers["plan.target.sets"]
            let reps = app.steppers["plan.target.reps"]
            require(sets.exists && (sets.label.range(of: "(^|[^0-9])3([^0-9]|$)", options: .regularExpression) != nil || (sets.value as? String) == "3"), "Plan must retain three sets")
            require(reps.exists && (reps.label.range(of: "(^|[^0-9])10([^0-9]|$)", options: .regularExpression) != nil || (reps.value as? String) == "10"), "Plan must retain ten reps")
        }
        func progressionControl() -> XCUIElement {
            let picker = button(["plan.progression"])
            if !picker.exists {
                let options = button(["例程选项", "Routine options"])
                reveal(options); options.tap()
            }
            reveal(picker)
            return picker
        }
        func requireProgressionOff() {
            let picker = progressionControl()
            let value = picker.value as? String ?? ""
            let label = picker.label
            require(value == "Off" || value == "不进阶" ||
                    label.range(of: "(^|[,、 ]+)Off$", options: .regularExpression) != nil || label.hasSuffix("不进阶"),
                    "QA routine must retain progression Off")
        }
        func activeRow(_ number: Int) -> XCUIElement {
            let title = ordinal(number)
            reveal(title, towardStart: number == 1)
            let row = scroller().cells.containing(.staticText, identifier: title.label).firstMatch
            let summary = row.staticTexts.matching(NSPredicate(format: "label IN %@", prescriptions)).firstMatch
            reveal(summary, towardStart: number == 1)
            require(summary.exists && summary.isHittable, "Planned set \(number) must show 20kg × 10 reps")
            return row
        }
        func setButton(_ number: Int, _ labels: [String]) -> XCUIElement {
            let candidates = labels.contains("Complete") ? labels + ["双侧完成", "Complete both sides"] : labels
            let control = activeRow(number).buttons.matching(NSPredicate(format: "identifier IN %@ OR label IN %@", candidates, candidates)).firstMatch
            reveal(control, towardStart: number == 1)
            return control
        }
        func openHistoryRecord() {
            tab("History")
            let record = scroller().cells.containing(.staticText, identifier: routineName)
            require(record.firstMatch.waitForExistence(timeout: 10), "Saved QA workout is missing from History")
            require(record.count == 1, "QA workout must appear exactly once in History")
            record.firstMatch.tap()
            require(app.navigationBars[routineName].waitForExistence(timeout: 10), "History details did not open")
            value("完成组数", equals: "3")
            // History rows have explicit ordinal Texts. Scope each ordinal
            // together with its prescription, avoiding unrelated numeric cells.
            for number in 1...3 {
                let row = scroller().cells.containing(.staticText, identifier: String(number))
                    .containing(NSPredicate(format: "label IN %@", prescriptions)).firstMatch
                reveal(row, readable: true)
                require(row.staticTexts[String(number)].exists, "History set \(number) is missing")
                require(row.staticTexts.matching(NSPredicate(format: "label IN %@", prescriptions)).firstMatch.exists,
                        "History set \(number) lost its exact 20kg × 10-rep prescription")
            }
        }

        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let skip = button(["跳过入门", "Skip introduction"])
        if skip.waitForExistence(timeout: 5) { skip.tap() }
        tab("Plan")
        let create = button(["新建例程", "New routine"])
        require(create.waitForExistence(timeout: 10), "Plan creation is unavailable")
        create.tap()
        let nameField = app.textFields["plan.new.name"]
        let name = nameField.waitForExistence(timeout: 2) ? nameField : app.textViews["plan.new.name"]
        require(name.waitForExistence(timeout: 5), "Routine-name form did not open")
        name.tap(); name.typeText(routineName)
        require(name.value as? String == routineName, "Routine-name form must retain the exact QA name")
        let createConfirmation = app.buttons["plan.new.create"]
        require(createConfirmation.isEnabled, "Create confirmation must be enabled after entering the routine name")
        createConfirmation.tap()
        require(name.waitForNonExistence(timeout: 10), "Successful create did not dismiss its form")
        let routine = app.staticTexts[routineName].firstMatch
        reveal(routine)
        require(routine.exists && routine.isHittable, "Created routine did not appear")
        routine.tap()
        let add = button(["plan.exercise.add", "添加动作", "Add exercise"])
        reveal(add); add.tap()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 3) {
            let expandSearch = button(["搜索", "Search"])
            require(expandSearch.exists && expandSearch.isHittable, "Exercise search action is unavailable")
            expandSearch.tap()
        }
        require(search.waitForExistence(timeout: 5), "Exercise search field is missing")
        search.tap(); search.typeText("0025\n")
        let picked = exercise()
        require(picked.waitForExistence(timeout: 10), "Catalogue exercise 0025 did not appear")
        picked.tap()
        require(app.navigationBars[routineName].waitForExistence(timeout: 10), "Exercise picker did not return to plan")
        let target = exercise()
        reveal(target); target.tap()
        let weight = app.textFields["plan.target.weight"]
        require(weight.waitForExistence(timeout: 10), "Routine target editor did not open")
        let current = weight.value as? String ?? ""
        weight.tap(); weight.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "20")
        planTargets()
        let save = button(["保存", "Save"])
        reveal(save); save.tap()
        require(app.navigationBars[routineName].waitForExistence(timeout: 10), "Target editor did not save")
        let progression = progressionControl()
        progression.tap()
        let off = button(["Off", "不进阶"])
        require(off.waitForExistence(timeout: 5) && off.isHittable, "Progression Off option is unavailable")
        off.tap()
        requireProgressionOff()
        try checkpoint("plan-saved")

        let start = button(["plan.start"])
        reveal(start, towardStart: true, readable: true)
        require(start.isEnabled && start.isHittable, "Plan start must be enabled and fully reachable")
        start.tap()
        let skipWeight = button(["不称重，直接开始", "Start without weighing in"])
        if skipWeight.waitForExistence(timeout: 3) { skipWeight.tap() }
        let firstSet = ordinal(1)
        require(firstSet.waitForExistence(timeout: 15), "Planned workout did not open")
        for number in 1...3 { _ = activeRow(number) }
        setButton(1, ["完成", "Complete"]).tap()
        require(setButton(1, ["撤销完成", "Undo completion"]).exists, "Completed first set was not recorded")
        setButton(1, ["撤销完成", "Undo completion"]).tap()
        require(setButton(1, ["完成", "Complete"]).exists, "Undo did not restore the first set")
        setButton(1, ["完成", "Complete"]).tap()
        require(setButton(1, ["撤销完成", "Undo completion"]).exists, "First-set re-completion did not persist")
        try checkpoint("active-one-set")

        if ProcessInfo.processInfo.environment["OPENGYM_FULL_FLOW_OBSERVER"] == "1" {
            require(app.wait(for: .notRunning, timeout: 10), "Observer did not stop the App before restart")
        } else { app.terminate() }
        app.launch()
        tab("Plan")
        let resumeRoutine = app.staticTexts[routineName].firstMatch
        reveal(resumeRoutine); resumeRoutine.tap()
        let resume = button(["plan.resume"])
        require(resume.waitForExistence(timeout: 15), "Active workout disappeared after relaunch")
        reveal(resume); resume.tap()
        require(app.navigationBars[routineName].waitForExistence(timeout: 10), "Active workout could not resume")
        require(setButton(1, ["撤销完成", "Undo completion"]).isHittable, "Completed first set disappeared after relaunch")
        try checkpoint("active-resumed")
        for number in 2...3 { setButton(number, ["完成", "Complete"]).tap() }
        let finish = button(["结束并保存训练", "Finish workout", "Finish and save workout"])
        reveal(finish); finish.tap()
        let confirm = button(["结束并保存", "Finish and save"])
        require(confirm.waitForExistence(timeout: 5), "Finish confirmation did not open")
        confirm.tap()
        require(app.staticTexts.matching(NSPredicate(format: "label IN %@", ["训练已保存", "Workout saved"])).firstMatch.waitForExistence(timeout: 10), "Completion summary did not open")
        value("完成组", equals: "3")
        value("普通工作组容量", equals: "600.0 kg·次")
        try checkpoint("training-saved")
        let done = app.buttons["workout.summary.done"]
        require(done.isHittable, "Summary cannot be closed")
        done.tap()
        openHistoryRecord()
        try checkpoint("history-review")
        tab("Stats")
        value("训练次数", equals: ProcessInfo.processInfo.environment["OPENGYM_FULL_FLOW_EXPECTED_WORKOUTS"] ?? "1")
        value("完成组数", equals: ProcessInfo.processInfo.environment["OPENGYM_FULL_FLOW_EXPECTED_SETS"] ?? "3")
        try checkpoint("stats-review")
        tab("Home")
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = Calendar(identifier: .gregorian)
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let day = app.buttons["activity.day." + dayFormatter.string(from: Date())]
        reveal(day)
        let expectedToday = ProcessInfo.processInfo.environment["OPENGYM_FULL_FLOW_EXPECTED_TODAY"] ?? "1"
        require(day.label.hasSuffix("Workouts: \(expectedToday)") || day.label.hasSuffix("训练 \(expectedToday) 次"),
                "Today's calendar must retain the exact expected saved-workout count in the current catalog format")
        try checkpoint("home-review")

        if ProcessInfo.processInfo.environment["OPENGYM_FULL_FLOW_OBSERVER"] == "1" {
            require(app.wait(for: .notRunning, timeout: 10), "Observer did not stop the App before final restart")
        } else { app.terminate() }
        app.launch()
        openHistoryRecord()
        tab("Plan")
        let persistedRoutine = app.staticTexts[routineName].firstMatch
        reveal(persistedRoutine, readable: true)
        require(persistedRoutine.exists && persistedRoutine.isHittable, "Plan disappeared after relaunch")
        persistedRoutine.tap()
        requireProgressionOff()
        let persistedExercise = exercise()
        reveal(persistedExercise, towardStart: true); persistedExercise.tap()
        planTargets()
        try checkpoint("final-persisted")
    }

    func testHomeAndStartChooser() {
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        let skip = app.buttons["跳过入门"]
        if skip.waitForExistence(timeout: 5) { skip.tap() }

        let home = app.scrollViews["home.dashboardScrollView"]
        XCTAssertTrue(home.waitForExistence(timeout: 20), "Home did not load")
        let chooser = app.buttons["home.startWorkout"]
        XCTAssertTrue(chooser.waitForExistence(timeout: 10), "Workout chooser is missing")
        chooser.tap()
        let freestyle = app.buttons["自由训练，随时添加动作"]
        XCTAssertTrue(freestyle.waitForExistence(timeout: 10), "Freestyle option is missing")
        freestyle.tap()
        XCTAssertTrue(app.textFields["训练名称"].waitForExistence(timeout: 10), "Freestyle form did not open")
    }

    /// Creates one clearly synthetic record through the UI. Run only on the
    /// backed-up QA simulator; leave the uniquely named record for inspection.
    func testFreestyleWorkoutPersistsAcrossRelaunchAndSavesToHistory() throws {
        let workoutName = "Duo QA roundtrip " + String(UUID().uuidString.prefix(8))
        func button(_ labels: [String]) -> XCUIElement {
            let matches = app.buttons.matching(NSPredicate(format: "identifier IN %@ OR label IN %@", labels, labels))
            return matches.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? matches.firstMatch
        }
        func visibleList() -> XCUIElement {
            app.collectionViews.allElementsBoundByIndex.last(where: { $0.isHittable }) ?? app.collectionViews.firstMatch
        }
        func reveal(_ element: XCUIElement) {
            for _ in 0..<10 {
                if element.exists && element.isHittable { return }
                visibleList().swipeUp()
            }
            XCTAssertTrue(element.exists && element.isHittable, "Required workout control is unreachable")
        }
        func attach(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let skip = app.buttons["跳过入门"]
        if skip.waitForExistence(timeout: 5) { skip.tap() }
        // Refuse to alter a pre-existing active workout. An empty-store chooser
        // must be visible before this test writes any workout state.
        navigate("Start")
        let freestyle = button(["自由训练，随时添加动作"])
        XCTAssertTrue(freestyle.waitForExistence(timeout: 10), "An empty QA store with no active workout is required")
        freestyle.tap()
        let name = app.textFields["训练名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText(workoutName)
        let enterIDs = button(["输入动作 ID", "Enter exercise IDs"])
        reveal(enterIDs); enterIDs.tap()
        let idField = app.textFields["动作 ID，每行一个"]
        let idTextView = app.textViews["动作 ID，每行一个"]
        let exerciseIDs = idField.waitForExistence(timeout: 2) ? idField : idTextView
        XCTAssertTrue(exerciseIDs.waitForExistence(timeout: 5))
        exerciseIDs.tap()
        exerciseIDs.typeText("0025") // Existing catalogue entry: barbell bench press.
        let start = app.navigationBars.buttons.matching(NSPredicate(format: "label IN %@", ["开始", "Start"])).firstMatch
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let skipWeight = button(["不称重，直接开始"])
        if skipWeight.waitForExistence(timeout: 3) { skipWeight.tap() }
        XCTAssertTrue(app.navigationBars[workoutName].waitForExistence(timeout: 15), "Freestyle workout did not start")

        let complete = button(["完成", "Complete", "双侧完成", "Complete both sides"])
        if !complete.exists {
            let addSet = button(["添加组", "Add set"])
            reveal(addSet)
            addSet.tap()
            let reps = app.textFields["总次数（休息暂停含各段次数）"]
            XCTAssertTrue(reps.waitForExistence(timeout: 5))
            XCTAssertEqual(Double(reps.value as? String ?? ""), 8, "New set must contain eight reps")
            let save = button(["保存", "Save"])
            reveal(save)
            save.tap()
            XCTAssertTrue(app.navigationBars[workoutName].waitForExistence(timeout: 10))
            if !complete.isHittable { visibleList().swipeDown() }
        }
        reveal(complete)
        complete.tap()
        let undo = button(["撤销完成", "Undo completion"])
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "Set completion did not persist in the UI")
        undo.tap()
        XCTAssertTrue(complete.waitForExistence(timeout: 5), "Undo did not restore the incomplete set")
        complete.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        attach("duo-qa-set-complete-undo-recomplete")

        app.terminate()
        app.launch()
        navigate("Start")
        XCTAssertTrue(app.navigationBars[workoutName].waitForExistence(timeout: 10), "Persisted workout could not be resumed")
        reveal(undo)
        XCTAssertTrue(undo.isHittable, "Completed set was lost on relaunch")

        // Opt in only when an operator is driving actual DeviceHub hinge poses.
        // A unique token prevents an old continue file from releasing this run.
        if ProcessInfo.processInfo.environment["OPENGYM_DUO_QA_CHECKPOINT"] == "1" {
            let id = UUID().uuidString
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opengym-duo-qa-" + id, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let ready = folder.appendingPathComponent("ready.json")
            let continuation = folder.appendingPathComponent("continue.json")
            let data = try JSONSerialization.data(withJSONObject: ["id": id, "name": workoutName], options: [.sortedKeys])
            try data.write(to: ready, options: .atomic)
            print("OPENGYM_DUO_QA_CHECKPOINT_READY \(ready.path)")
            let resumed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard let data = try? Data(contentsOf: continuation),
                      let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else { return false }
                return payload["id"] == id
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 180), .completed,
                           "Operator did not release this run's hinge checkpoint within 180 seconds")
            XCTAssertTrue(app.navigationBars[workoutName].waitForExistence(timeout: 10),
                          "Active workout changed during the operator's real posture transitions")
            reveal(undo)
            XCTAssertTrue(undo.isHittable, "Completed set changed during the operator's real posture transitions")
            attach("duo-qa-after-operator-hinge-checkpoint")
        }
        let finish = button(["结束并保存训练", "Finish and save workout"])
        reveal(finish)
        finish.tap()
        let confirm = button(["结束并保存", "Finish and save"])
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label IN %@", ["训练已保存", "Workout saved"])).firstMatch.waitForExistence(timeout: 10), "Completion summary did not open")
        XCTAssertTrue(app.staticTexts[workoutName].firstMatch.exists)
        attach("duo-qa-workout-saved-summary")
        let done = app.buttons["workout.summary.done"]
        XCTAssertTrue(done.isHittable)
        done.tap()

        navigate("History")
        let record = app.collectionViews.cells.containing(.staticText, identifier: workoutName).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 10), "Saved QA workout is missing from History")
        record.tap()
        XCTAssertTrue(app.navigationBars[workoutName].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label IN %@", ["完成组数", "Completed sets"])).firstMatch.exists, "History record details did not load")
        attach("duo-qa-history-roundtrip")
    }

}
