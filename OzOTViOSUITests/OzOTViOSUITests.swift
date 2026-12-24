import XCTest

@MainActor
final class OzOTViOSUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-UITestMode"]
        app.launch()
    }

    override func tearDown() async throws {
        app = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func testColdLaunchAndTabNavigation() {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 20), "Tab bar should appear after launch")
        XCTAssertTrue(element("ios.home.screen").waitForExistence(timeout: 20), "Home screen marker should exist")
        attachScreenshot(named: "iOS-Home")

        selectTab(.live)
        XCTAssertTrue(categoryCard("uitest-live-cat-01").waitForExistence(timeout: 10), "Live should list categories")
        attachScreenshot(named: "iOS-Live")

        selectTab(.movies)
        XCTAssertTrue(categoryCard("uitest-movie-cat-01").waitForExistence(timeout: 10), "Movies should list categories")
        attachScreenshot(named: "iOS-Movies")

        selectTab(.series)
        XCTAssertTrue(categoryCard("uitest-series-cat-01").waitForExistence(timeout: 10), "Series should list categories")
        attachScreenshot(named: "iOS-Series")

        selectTab(.settings)
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10), "Settings should render a navigation bar")
        attachScreenshot(named: "iOS-Settings")

        selectTab(.home)
        XCTAssertTrue(element("ios.home.screen").waitForExistence(timeout: 10), "Home screen should be restored")
        XCTAssertTrue(tabBar.exists)
    }

    func testLivePlayerSingleTapHUDAndVerticalSwipeGestures() {
        openLiveChannel("uitest-live-ch-01-01")

        let surface = element("ios.player.surface")
        XCTAssertTrue(surface.waitForExistence(timeout: 15), "Player surface should appear")
        waitForValue("inline", on: surface)

        // Single tap must toggle the Live HUD immediately (no double-tap disambiguation).
        let playPauseButton = app.buttons["ios.player.playPause"]
        XCTAssertTrue(playPauseButton.waitForExistence(timeout: 5), "HUD should start visible")
        tapSurfaceSide(surface)
        XCTAssertTrue(playPauseButton.waitForNonExistence(timeout: 3), "Single tap should hide the HUD")
        tapSurfaceSide(surface)
        XCTAssertTrue(playPauseButton.waitForExistence(timeout: 3), "Single tap should reveal the HUD")

        // Vertical swipes: inline -> fullscreen -> inline -> dismissed.
        swipeVertically(on: surface, up: true, startY: 0.5, distance: 85)
        waitForValue("fullscreen", on: surface)

        swipeVertically(on: surface, up: false, startY: 0.5, distance: 110)
        waitForValue("inline", on: surface)

        swipeVertically(on: surface, up: false, startY: 0.4, distance: 110)
        XCTAssertTrue(surface.waitForNonExistence(timeout: 10), "Swiping down from inline should dismiss the player")
    }

    func testFinishedSeriesReturnsToUpNextUntilRemoved() {
        app.terminate()
        app.launchArguments = ["-UITestMode", "-UITestFinishedSeriesGainsEpisode"]
        app.launch()

        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'NEW' AND label CONTAINS 'Cat 02 Series 01'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "A finished series with a new episode should return to Up Next")
        XCTAssertTrue(card.label.contains("EP 3"), "The card should name the new episode, got: \(card.label)")
        attachScreenshot(named: "iOS-NewEpisode-Home")

        scrollUntilHittable(card)
        card.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "Tapping the card should open the series page")
        XCTAssertTrue(app.staticTexts["Episode 03"].waitForExistence(timeout: 10), "The series page should list the new episode")
        attachScreenshot(named: "iOS-NewEpisode-Series")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Opening the series page alone must not clear the new episode")

        card.press(forDuration: 1.2)
        let remove = app.buttons["Remove from Continue Watching"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "The card should offer a remove action")
        remove.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "Removing should clear the card")
        attachScreenshot(named: "iOS-NewEpisode-Removed")
    }

    func testMoviePlayerOpenAndCloseButtonDismissal() {
        selectTab(.movies)
        let category = categoryCard("uitest-movie-cat-01")
        XCTAssertTrue(category.waitForExistence(timeout: 10))
        category.tap()

        let card = app.buttons["ios.movie.card.uitest-movie-01-01"]
        scrollUntilHittable(card)
        card.tap()

        // The card opens the detail screen by default; fall back to direct playback otherwise.
        let surface = element("ios.player.surface")
        if !surface.waitForExistence(timeout: 3) {
            let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume'")).firstMatch
            XCTAssertTrue(play.waitForExistence(timeout: 10), "Movie detail should offer a Play/Resume button")
            scrollUntilHittable(play)
            play.tap()
        }
        XCTAssertTrue(surface.waitForExistence(timeout: 15), "Player surface should appear")

        let closeButton = app.buttons["ios.player.closeButton"]
        if !closeButton.waitForExistence(timeout: 3) {
            tapSurfaceSide(surface)
        }
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5), "HUD close button should be visible")
        closeButton.tap()

        XCTAssertTrue(surface.waitForNonExistence(timeout: 10), "Close button should dismiss the player")
    }

    // MARK: - Helpers

    private enum Tab {
        case home, live, movies, series, settings

        var titles: [String] {
            switch self {
            case .home: ["Home"]
            case .live: ["Live"]
            case .movies: ["Movies"]
            case .series: ["Series"]
            case .settings: ["Settings"]
            }
        }

        var index: Int {
            switch self {
            case .home: 0
            case .live: 1
            case .movies: 2
            case .series: 3
            case .settings: 4
            }
        }
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func categoryCard(_ categoryID: String) -> XCUIElement {
        app.buttons["ios.category.card.\(categoryID)"]
    }

    private func selectTab(_ tab: Tab) {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar should exist")
        let button = tab.titles
            .map { tabBar.buttons[$0] }
            .first { $0.exists } ?? tabBar.buttons.element(boundBy: tab.index)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Tab \(tab.titles[0]) should exist")
        button.tap()
    }

    // Live TV lists categories first, so drill into the seeded category before tapping the channel.
    private func openLiveChannel(_ itemID: String) {
        selectTab(.live)
        let category = categoryCard("uitest-live-cat-01")
        XCTAssertTrue(category.waitForExistence(timeout: 10), "Live category should exist")
        category.tap()

        let card = app.buttons["ios.live.card.\(itemID)"]
        scrollUntilHittable(card)
        card.tap()
    }

    private func scrollUntilHittable(_ target: XCUIElement, maxSwipes: Int = 8) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), "\(target) should exist")
        var swipes = 0
        while !target.isHittable && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(target.isHittable, "\(target) should be hittable")
    }

    // Taps away from the centered transport controls so a visible HUD is not triggered.
    private func tapSurfaceSide(_ surface: XCUIElement) {
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.45)).tap()
    }

    // Starts inside the middle band of the surface, which stays swipeable even while the HUD is visible.
    private func swipeVertically(on surface: XCUIElement, up: Bool, startY: CGFloat, distance: CGFloat) {
        let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
        let end = start.withOffset(CGVector(dx: 0, dy: up ? -distance : distance))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    private func waitForValue(_ expected: String, on surface: XCUIElement, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "value == %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: surface)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(result, .completed, "Player surface should be \(expected) but was \(String(describing: surface.value))", file: file, line: line)
    }
}
