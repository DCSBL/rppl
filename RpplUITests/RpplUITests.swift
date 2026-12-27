import XCTest

/// Key iPhone flows against the seeded logbook (`UITestFixtures`: 1 tracked + 3 manual sessions,
/// clock frozen at Sat 15 Aug 2026 12:30). Queries use English labels.
final class RpplUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        launch()
    }

    /// `sessions`: generated logbook size (`-rpplUITestSessions`); nil = the default seeded logbook.
    private func launch(sessions: Int? = nil, textSize: String? = nil, parkScene: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = ["-rpplUITest", "-AppleLanguages", "(en)", "-AppleLocale", "en_NL"]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        if let sessions { app.launchArguments += ["-rpplUITestSessions", String(sessions)] }
        if parkScene { app.launchArguments += ["-rppl.debugParkScene", "YES"] }
        app.launch()
    }

    private func chart(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func card(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    @MainActor
    func testTabsSwitch() {
        XCTAssertTrue(app.staticTexts["Logbook"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Parks"].tap()
        XCTAssertTrue(app.staticTexts["Parks"].waitForExistence(timeout: 15))
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Rppl"].waitForExistence(timeout: 15))
        app.navigationBars["Rppl"].buttons["Close"].tap()
        app.tabBars.buttons["Logbook"].tap()
        XCTAssertTrue(app.scrollToElement(card("Project 7 Cablepark, Wakeboard")))
    }

    @MainActor
    func testLogbookListsSeededSessions() {
        XCTAssertTrue(app.waitForSessionCount(4))
        XCTAssertTrue(app.scrollToElement(card("Project 7 Cablepark, Wakeboard")))
        // Lazy list: on a small screen the lower cards are not built until scrolled into view.
        let zwolle = card("Lakeside Zwolle, Wakeboard")
        XCTAssertTrue(app.scrollToElement(zwolle))
        let groningen = card("Wakepark Groningen, Wakeboard")
        XCTAssertTrue(app.scrollToElement(groningen))
    }

    @MainActor
    func testOpenSessionDetailAndBack() {
        let zwolle = card("Lakeside Zwolle, Wakeboard")
        XCTAssertTrue(app.scrollToElement(zwolle))
        zwolle.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Zwolle'")).firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(zwolle.waitForExistence(timeout: 15))
    }

    /// The immersive map header: the title block starts below the navigation bar and clear of its buttons,
    /// and stays inside the window. Also runs at the largest text size (`ui-tests-text`).
    @MainActor
    func testSessionDetailTitleClearOfBarButtons() {
        assertSessionDetailTitleClearOfBarButtons()
    }

    /// The same session behind the debug toggle: the card and the detail on their park.
    @MainActor
    func testParkSceneCardOpensDetail() {
        app.terminate()
        launch(parkScene: true)
        assertSessionDetailTitleClearOfBarButtons(tapsName: true)
        XCTAssertTrue(app.descendants(matching: .any)["Session map"].firstMatch.exists)
        attachScreenshot(named: "park-scene-detail", of: app)
        XCTAssertTrue(waitForPark(), "no park behind the first session")
        // The next session finds everything still in memory, which once left it on a plain colour.
        app.navigationBars.buttons.firstMatch.tap()
        assertSessionDetailTitleClearOfBarButtons(tapsName: true)
        XCTAssertTrue(waitForPark(), "no park behind the second session")
        app.swipeUp()
        attachScreenshot(named: "park-scene-tiles", of: app)
    }

    // TEMP: removed before merge.
    @MainActor
    func testDumpMainScreens() {
        continueAfterFailure = true
        XCTAssertTrue(app.waitForSessionCount(4))
        dump(1)
        app.terminate()
        launch(sessions: 18, parkScene: true)
        XCTAssertTrue(app.waitForSessionCount(18))
        sleep(4)
        dump(2)
        app.swipeUp()
        sleep(3)
        dump(3)
        app.swipeDown()
        app.swipeDown()
        sleep(1)
        app.tabBars.buttons["Statistics"].tap()
        sleep(2)
        dump(4)
        app.tabBars.buttons["Parks"].tap()
        sleep(3)
        dump(5)
        app.tabBars.buttons["Logbook"].tap()
        assertSessionDetailTitleClearOfBarButtons(tapsName: true)
        sleep(3)
        dump(6)
        let open = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
        open.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45)))
        dump(7)
        app.swipeUp()
        sleep(1)
        dump(8)
    }

    @MainActor
    private func dump(_ index: Int) {
        let shot = app.screenshot().image
        let size = CGSize(width: 480, height: 480 * shot.size.height / shot.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.6) { _ in
            shot.draw(in: CGRect(origin: .zero, size: size))
        }
        let text = Array(small.base64EncodedString())
        for (part, start) in stride(from: 0, to: text.count, by: 3000).enumerated() {
            XCTFail("PARKDUMP \(index) \(part) \(String(text[start..<min(text.count, start + 3000)]))")
        }
    }

    /// Whether the open part above the first tile shows a photo: many colours instead of one.
    @MainActor
    private func waitForPark() -> Bool {
        // At the largest text sizes there is hardly any park to see.
        guard UIApplication.shared.preferredContentSizeCategory < .accessibilityMedium else { return true }
        for _ in 0..<10 {
            if Self.colorCount(app.screenshot().image, from: 0.42, to: 0.48) > 24 { return true }
            sleep(1)
        }
        return false
    }

    /// Different colours (16 steps a channel) in a band of the picture, given as shares of its height.
    private static func colorCount(_ image: UIImage, from top: CGFloat, to bottom: CGFloat) -> Int {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ), let picture = image.cgImage else { return }
            let band = CGRect(
                x: 0, y: CGFloat(picture.height) * top, width: CGFloat(picture.width), height: CGFloat(picture.height) * (bottom - top)
            )
            guard let part = picture.cropping(to: band) else { return }
            context.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let colors = stride(from: 0, to: pixels.count, by: 4).map { index -> [UInt8] in
            pixels[index..<index + 3].map { $0 / 16 }
        }
        return Set(colors).count
    }

    @MainActor
    private func assertSessionDetailTitleClearOfBarButtons(tapsName: Bool = false) {
        let project7 = card("Project 7 Cablepark, Wakeboard")
        XCTAssertTrue(app.scrollToElement(project7))
        if tapsName {
            // On a park the badges, which explain themselves when tapped, end up anywhere below the name.
            let name = project7.staticTexts["Project 7 Cablepark"].firstMatch
            if name.frame.minY < app.navigationBars.firstMatch.frame.maxY {
                let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 150)))
            }
            name.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            // Low on the card's right: the middle may hold a link (as in RpplSplitNavigationTests).
            project7.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.8)).tap()
        }
        let title = app.descendants(matching: .any)["session-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        let bar = app.navigationBars.firstMatch
        XCTAssertTrue(bar.exists)
        XCTAssertGreaterThanOrEqual(title.frame.minY, bar.frame.maxY - 1, "title under the navigation bar")
        for button in bar.buttons.allElementsBoundByIndex {
            XCTAssertFalse(button.frame.intersects(title.frame), "\(button.label) overlaps the title")
        }
        XCTAssertLessThanOrEqual(title.frame.maxX, app.windows.firstMatch.frame.maxX + 1)
        XCTAssertGreaterThanOrEqual(title.frame.minX, -1)
    }

    @MainActor
    func testDeleteSessionBySwipe() {
        let groningen = card("Lakeside Zwolle, Wakeboard")
        XCTAssertTrue(app.scrollToElement(groningen))
        groningen.swipeLeft()
        app.buttons["Delete"].tap()
        app.alerts.buttons["Delete from Rppl"].tap()
        XCTAssertTrue(groningen.waitForNonExistence(timeout: 15))
        // Back up to the totals.
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(app.waitForSessionCount(3))
    }

    @MainActor
    func testAddManualSession() {
        XCTAssertTrue(app.buttons["Add session"].waitForExistence(timeout: 30))
        app.buttons["Add session"].tap()
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        save.tap()
        // The totals tile is one combined button; its label reads "5 sessions".
        let sessions = total("logbook-total-sessions")
        XCTAssertTrue(sessions.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "label BEGINSWITH '5'"), evaluatedWith: sessions)
        waitForExpectations(timeout: 15)
    }

    /// Landscape iPhones are wide enough for two panes but still collapse the split view into one stack,
    /// so the map must stay reachable through the "View on map" segment.
    @MainActor
    func testParksMapOptionAvailableInLandscape() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "iPhone only")
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        app.tabBars.buttons["Parks"].tap()
        app.chooseParksSort("View on map")
        XCTAssertTrue(app.parksSortOptionExists("Nearby"))
    }

    @MainActor
    func testParksSearchOpensDetail() {
        app.tabBars.buttons["Parks"].tap()
        app.buttons["Search parks"].tap()
        let field = app.textFields["Search parks"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.typeText("Zwolle")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Zwolle'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        result.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 15))
    }

    @MainActor
    func testSeasonChartsHiddenUnderFiveSessions() {
        app.terminate()
        launch(sessions: 3)
        XCTAssertTrue(app.waitForSessionCount(3))
        app.tabBars.buttons["Statistics"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["statistics-empty"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(chart("season-distance-chart").exists)
        XCTAssertFalse(chart("season-temperature-chart").exists)
    }

    @MainActor
    func testSeasonChartsShownWithEighteenSessions() {
        app.terminate()
        launch(sessions: 18)
        XCTAssertTrue(app.tabBars.buttons["Statistics"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Statistics"].tap()
        let distance = chart("season-distance-chart")
        XCTAssertTrue(app.scrollToElement(distance))
        XCTAssertEqual(distance.value as? String, "18") // one bar per session
        XCTAssertGreaterThan(distance.frame.height, 50)

        // Accessibility text sizes swap the segments for a menu: open it, then pick the entry.
        let metricMenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Distance & duration")).firstMatch
        if metricMenu.exists {
            metricMenu.tap()
        }
        app.buttons["Duration"].tap()
        XCTAssertEqual(chart("season-duration-chart").value as? String, "18")

        let temperature = chart("season-temperature-chart")
        app.scrollTo(temperature)
        XCTAssertTrue(temperature.exists)
        XCTAssertGreaterThan(temperature.frame.height, 100)
    }

    private func total(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// Swapping max <-> average speed (tap) must not resize the totals text: the tile keeps its
    /// height, so the label neither wraps nor shrinks.
    private func assertSpeedSwapKeepsTextSize() {
        let speed = total("logbook-total-speed")
        XCTAssertTrue(speed.waitForExistence(timeout: 30))
        app.scrollTo(speed) // big text stacks the tiles; a tap on an off-screen tile lands elsewhere
        XCTAssertTrue(speed.label.contains("speed"))
        let before = speed.frame.height
        let labelBefore = speed.label
        speed.tap()
        XCTAssertNotEqual(speed.label, labelBefore, "tap should swap max/average")
        XCTAssertEqual(speed.frame.height, before, accuracy: 0.5)
        speed.tap()
        XCTAssertEqual(speed.frame.height, before, accuracy: 0.5)
    }

    @MainActor
    func testTotalsSpeedSwapKeepsTextSize() {
        assertSpeedSwapKeepsTextSize()
        let sessions = total("logbook-total-sessions")
        let speed = total("logbook-total-speed")
        // Big text stacks the tiles, where each one is as tall as its own content.
        if abs(speed.frame.minY - sessions.frame.minY) < 1 {
            XCTAssertEqual(speed.frame.height, sessions.frame.height, accuracy: 0.5)
        }
    }

    @MainActor
    func testTotalsSpeedSwapKeepsTextSizeAtLargeTextSize() {
        app.terminate()
        launch(textSize: "UICTContentSizeCategoryAccessibilityL")
        assertSpeedSwapKeepsTextSize()
    }

    @MainActor
    func testTotalsSessionsTapCyclesSetsAndLaps() {
        let sessions = total("logbook-total-sessions")
        XCTAssertTrue(sessions.waitForExistence(timeout: 30))
        app.scrollTo(sessions)
        XCTAssertTrue(sessions.label.contains("sessions"), sessions.label)
        sessions.tap()
        XCTAssertTrue(sessions.label.contains("sets"), sessions.label)
        sessions.tap()
        XCTAssertTrue(sessions.label.contains("laps"), sessions.label)
        sessions.tap()
        XCTAssertTrue(sessions.label.contains("sessions"), sessions.label)
    }

    @MainActor
    func testTotalsShowOneDecimal() {
        let distance = total("logbook-total-distance")
        XCTAssertTrue(distance.waitForExistence(timeout: 30))
        app.scrollTo(distance)
        let oneDecimal = NSPredicate(format: "label MATCHES %@", ".*[0-9][.,][0-9].*")
        XCTAssertTrue(oneDecimal.evaluate(with: distance), distance.label)
        distance.tap() // total time
        XCTAssertTrue(oneDecimal.evaluate(with: distance), distance.label)
        distance.tap() // riding time
        XCTAssertTrue(oneDecimal.evaluate(with: distance), distance.label)
    }
}
