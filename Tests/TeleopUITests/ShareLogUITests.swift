import XCTest

/// Settings → About → Share log: where the row sits, that it opens the system share sheet, that it is grey while the arm
/// is connected, and that the form's last screenful shows the row and all of its footer on the smallest phone (667 pt)
/// as well as the tallest.
final class ShareLogUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func openSettings(_ extra: [String] = [], language: String = "en") -> XCUIApplication {
        let app = XCUIApplication.teleop(["-startRoute", "p4_standby"] + extra, language: language)
        app.launch()
        expect(app, "operating.gear")
        app.element("operating.gear").tap()
        expect(app, "settings.done")
        return app
    }

    /// Scrolls the form up 100 points at a time, with no fling, down the left margin beside the rows, until `done`.
    private func scroll(_ app: XCUIApplication, until done: () -> Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.6))
        let to = from.withOffset(CGVector(dx: 0, dy: -100))
        for _ in 0..<25 where !done() {
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement) {
        scroll(app) { element.exists && element.isHittable }
    }

    private func closeShareSheet(_ app: XCUIApplication) {
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "the share sheet did not come")
        // The sheet is a floating card with no close button and no dimmed backdrop: a swipe down on its top edge
        // sends it away.
        let from = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        from.press(
            forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 500)), withVelocity: .fast,
            thenHoldForDuration: 0)
        let gone = XCTWaiter().wait(
            for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)],
            timeout: 10)
        XCTAssertEqual(gone, .completed, "the share sheet stayed")
    }

    // MARK: - 1 and 2

    func testShareLogSitsUnderTheVersionAndOpensTheShareSheet() {
        for (language, name, help) in [
            (
                "en", "Share log",
                "The log has the times of your actions, where you touched and the words speech recognition heard. It has no audio and no server address."
            ),
            ("zh-Hant", "分享紀錄", "紀錄有操作時間、觸控位置和聽到的語音文字，沒有聲音和伺服器位址。"),
        ] {
            let app = openSettings(language: language)
            let row = app.element("settings.share_log")
            // To the footer, which is the form's last element: the row above it is on the screen then too.
            scrollTo(app, app.element("settings.share_log_help"))
            XCTAssertTrue(row.isHittable, "\(language): the row can be pressed")
            XCTAssertEqual(row.label, name)
            let version = app.element("settings.version")
            XCTAssertGreaterThanOrEqual(
                row.frame.minY, version.frame.maxY - 0.5, "\(language): the row is right under the version")
            XCTAssertEqual(app.element("settings.share_log_help").label, help)
            XCTAssertFalse(app.element("settings.share_log_while_connected").exists, "practice: no hint")
            row.tap()
            XCTAssertTrue(
                app.otherElements["ActivityListView"].waitForExistence(timeout: 15), "\(language): no share sheet")
            attachScreenshot("settings-share-sheet-\(language)")
            closeShareSheet(app)
            expect(app, "settings.done")
            XCTAssertTrue(app.element("stop").isHittable, "\(language): the STOP band is back")
            app.terminate()
        }
    }

    func testTheShareRowDoesNotCountAsATapOnTheVersion() {
        let app = openSettings()
        let row = app.element("settings.share_log")
        scrollTo(app, row)
        row.tap()
        closeShareSheet(app)
        expect(app, "settings.version")
        let version = app.element("settings.version")
        for _ in 0..<4 { version.tap() }
        XCTAssertFalse(app.element("settings.clear_log").exists)
        version.tap()
        app.swipeUp()
        expect(app, "settings.clear_log")
    }

    // MARK: - 3

    func testShareLogIsGreyedWhileTheArmIsConnected() {
        for language in ["en", "zh-Hant"] {
            let app = openSettings(["-operatingFixture", "ready"], language: language)
            let row = app.element("settings.share_log")
            let hint = app.element("settings.share_log_while_connected")
            scrollTo(app, hint)
            XCTAssertTrue(row.exists, "\(language): the row is there")
            XCTAssertFalse(row.isEnabled, "\(language): the row is grey")
            XCTAssertEqual(
                hint.label,
                language == "en"
                    ? "Disconnect or tap Start practice first: the log cannot be shared while the arm is connected."
                    : "先中斷連線或按「開始練習」：連著手臂時不能分享紀錄。")
            attachScreenshot("settings-share-log-disabled-\(language)-874")
            row.tap()
            XCTAssertFalse(
                app.otherElements["ActivityListView"].waitForExistence(timeout: 2), "\(language): a sheet came")
            app.terminate()
        }
    }

    // MARK: - 4: the last screenful

    private enum Case: String, CaseIterable {
        case practice, connected, stopped
    }

    private func launch(_ state: Case, language: String, height: String) -> XCUIApplication {
        var extra = height == "667" ? ["-screenFrame", "375x667x20x0"] : []
        switch state {
        case .practice: break
        case .connected: extra += ["-operatingFixture", "ready"]
        case .stopped: extra += ["-operatingFixture", "stopped"]
        }
        let app = XCUIApplication.teleop(["-startRoute", "p4_standby"] + extra, language: language)
        app.launch()
        expect(app, "operating.gear")
        if state == .stopped {
            // A real stop, so the form is the one a stop leaves behind: the fixture alone sets no stop in the session.
            app.element("operating.stop").tap()
            expectLabel(app.element("operating.state"), language == "en" ? "STOPPED" : "已急停")
        }
        app.element("operating.gear").tap()
        expect(app, "settings.done")
        if state == .stopped {
            expect(app, "settings.stopped")
            // The practice section's reason is a row of the form below the first screenful, so it is not in the
            // accessibility tree until the form has been scrolled to it.
            let reason = app.element("settings.practice_stopped")
            scrollTo(app, reason)
            XCTAssertTrue(reason.exists, "a stop says why practice is not offered")
        }
        return app
    }

    /// Scrolled to its end, the form shows the share row and all of its footer whole, on the screen, under the title
    /// bar and above the STOP band, and the row can be pressed. While the arm is connected the row is grey and the
    /// footer says what to do. Recording's heading is not part of this: on a small phone the form scrolls, and its
    /// last screenful does not promise to hold Recording.
    func testTheLastScreenfulHoldsTheShareRowAndItsFooterAt667InEnglish() { measureLastScreenful("667", "en") }
    func testTheLastScreenfulHoldsTheShareRowAndItsFooterAt667InChinese() { measureLastScreenful("667", "zh-Hant") }
    func testTheLastScreenfulHoldsTheShareRowAndItsFooterAt874InEnglish() { measureLastScreenful("874", "en") }
    func testTheLastScreenfulHoldsTheShareRowAndItsFooterAt874InChinese() { measureLastScreenful("874", "zh-Hant") }

    /// One screen height and one language, the three states a run of the form can be in.
    private func measureLastScreenful(_ height: String, _ language: String) {
        continueAfterFailure = true
        var table: [String] = []
        let screen = CGRect(x: 0, y: 0, width: height == "667" ? 375 : 402, height: height == "667" ? 667 : 874)
        for state in Case.allCases {
            let name = "\(state.rawValue)-\(language)-\(height)"
            let app = launch(state, language: language, height: height)
            let help = app.element("settings.share_log_help")
            scroll(app) { help.exists && help.isHittable }
            // Two more drags make sure the form is at its end.
            scrollOnce(app)
            scrollOnce(app)
            let row = app.element("settings.share_log")
            let hint = app.element("settings.share_log_while_connected")
            let stop = app.element("stop")
            // The form's own frame is not read: under a clipped screen frame it can come back as zero. The
            // title bar's Done button is the reference for the top; nothing of the form lies above it.
            let top = app.element("settings.done").frame.maxY
            let seen = [("row", row), ("hint", hint), ("help", help)].filter { $0.1.exists }
            let line =
                "\(name): top \(top), STOP top \(stop.frame.minY), "
                + seen.map { "\($0.0) \($0.1.frame.minY)-\($0.1.frame.maxY)" }.joined(separator: ", ")
            print("SHARELOG-MEASURE \(line)")
            table.append(line)
            attachScreenshot("settings-bottom-\(state.rawValue)-\(language)-\(height)")
            XCTAssertTrue(row.exists, "\(name): the share row is not in the form")
            XCTAssertTrue(help.exists, "\(name): the footer is not in the form")
            XCTAssertEqual(
                hint.exists, state == .connected, "\(name): the hint shows only while the arm is connected")
            XCTAssertEqual(row.isEnabled, state != .connected, "\(name): the row is grey only while connected")
            XCTAssertTrue(row.isHittable, "\(name): the row cannot be pressed")
            XCTAssertEqual(
                app.element("settings.replay_tutorial").exists, state == .practice || state == .connected,
                "\(name): the tutorial row")
            for (what, element) in seen {
                XCTAssertGreaterThanOrEqual(
                    element.frame.minY, top - 0.5, "\(name): the \(what) is scrolled under the title bar")
                XCTAssertLessThanOrEqual(
                    element.frame.maxY, stop.frame.minY + 0.5, "\(name): the \(what) reaches the STOP band")
                XCTAssertTrue(
                    screen.insetBy(dx: -0.5, dy: -0.5).contains(element.frame),
                    "\(name): the \(what) \(element.frame) leaves the screen")
            }
            XCTAssertTrue(stop.isHittable, "\(name): STOP")
            checkLayout(app, screen: screen, name: name)
            app.terminate()
        }
        let attachment = XCTAttachment(string: table.joined(separator: "\n"))
        attachment.name = "last-screenful-measures"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func scrollOnce(_ app: XCUIApplication) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.6))
        from.press(
            forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -100)), withVelocity: .slow,
            thenHoldForDuration: 0.3)
    }

    // MARK: - Layout

    private struct Seen {
        var label: String
        var frame: CGRect
        var type: XCUIElement.ElementType
        var path: [Int]
        var isStop: Bool
        var isDone: Bool
    }

    private func flatten(_ snapshot: XCUIElementSnapshot, path: [Int] = [0]) -> [Seen] {
        let seen = Seen(
            label: snapshot.label, frame: snapshot.frame, type: snapshot.elementType, path: path,
            isStop: snapshot.identifier == "stop" && snapshot.elementType == .button,
            isDone: snapshot.identifier == "settings.done")
        return [seen] + snapshot.children.enumerated().flatMap { flatten($1, path: path + [$0]) }
    }

    /// The texts and buttons of the form, from the title bar to the STOP band, lie in the screen, run into no other, and stay
    /// above the band.
    private func checkLayout(_ app: XCUIApplication, screen: CGRect, name: String) {
        guard let snapshot = try? app.snapshot() else { return XCTFail("\(name): no snapshot") }
        let all = flatten(snapshot)
        guard let band = all.first(where: \.isStop) else { return XCTFail("\(name): no STOP band") }
        // The form's own frame can read as zero under a clipped screen frame; the Done button is the title bar's foot.
        guard let done = all.first(where: \.isDone) else { return XCTFail("\(name): no Done button") }
        let kinds: [XCUIElement.ElementType] = [.staticText, .button, .switch]
        // Rows partly under the form's top edge are scrolled out; only what lies wholly inside the form counts.
        let shown = all.filter {
            kinds.contains($0.type) && !$0.frame.isEmpty && !$0.path.starts(with: band.path)
                && $0.frame.minY >= done.frame.maxY - 0.5
        }
        for seen in shown {
            let what = "\(name): \(seen.type.rawValue) \"\(seen.label)\" \(seen.frame)"
            XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(seen.frame), "\(what) leaves the screen")
            XCTAssertLessThanOrEqual(seen.frame.maxY, band.frame.minY + 0.5, "\(what) reaches the STOP band")
        }
        // A button that wraps its own words (a picker row, "Language, English" around "Language") is one control, not a
        // text running into another: a text lying wholly inside a button whose label holds it is not counted.
        func wraps(_ outer: Seen, _ inner: Seen) -> Bool {
            outer.type == .button && inner.type == .staticText && outer.label.contains(inner.label)
                && outer.frame.insetBy(dx: -0.5, dy: -0.5).contains(inner.frame)
        }
        for (index, a) in shown.enumerated() {
            for b in shown.dropFirst(index + 1)
            where !a.path.starts(with: b.path) && !b.path.starts(with: a.path) && !wraps(a, b) && !wraps(b, a) {
                let overlap = a.frame.intersection(b.frame)
                XCTAssertFalse(
                    !overlap.isNull && overlap.width > 1 && overlap.height > 1,
                    "\(name): \"\(a.label)\" \(a.frame) runs into \"\(b.label)\" \(b.frame)")
            }
        }
    }
}
