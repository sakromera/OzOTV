import XCTest

/// Critical tvOS flows driven exclusively through the Siri Remote.
///
/// Relies on the launch-argument contract in `OzOTV/UITestSupport.swift`
/// and the accessibility identifiers wired into the tvOS navigation, Live TV,
/// storefront, player, Discover, Settings and My Stuff views.
@MainActor
final class OzOTVUITests: XCTestCase {
    private enum ID {
        enum Nav {
            static let search = "nav.tab.search"
            static let home = "nav.tab.home"
            static let liveTV = "nav.tab.liveTV"
            static let movies = "nav.tab.movies"
            static let series = "nav.tab.series"
            static let discover = "nav.tab.discover"
            static let myStuff = "nav.tab.myStuff"
            static let profiles = "nav.tab.profiles"
            static let providers = "nav.tab.providers"
            static let settings = "nav.tab.settings"
        }

        static let homeQuickStart = "home.quickStart.button"

        static let livePillCategories = "live.pill.categories"
        static let liveCategoryPrefix = "live.category."
        static let liveChannelPrefix = "live.channel."

        static let movieCategoryPrefix = "storefront.movies.category."
        static let movieItemPrefix = "storefront.movies.item."

        static let playerRoot = "tv.player.root"
        static let discoverLoading = "discover.loading"
        static let discoverContent = "discover.content"
        static let discoverTasteStudio = "discover.tasteStudio"
        static let settingsRoot = "tv.settings.root"
        static let myStuffRoot = "tv.mystuff.root"

        static func liveCategory(_ index: Int) -> String { liveCategoryPrefix + "uitest-live-cat-\(twoDigits(index))" }
        static func liveChannel(category: Int, item: Int) -> String {
            liveChannelPrefix + "uitest-live-ch-\(twoDigits(category))-\(twoDigits(item))"
        }
        static func movieCategory(_ index: Int) -> String { movieCategoryPrefix + "uitest-movie-cat-\(twoDigits(index))" }
        static func movieItem(category: Int, item: Int) -> String {
            movieItemPrefix + "uitest-movie-\(twoDigits(category))-\(twoDigits(item))"
        }

        private static func twoDigits(_ value: Int) -> String { String(format: "%02d", value) }
    }

    private enum Launch {
        static let uiTestMode = "-UITestMode"
        static let enableDiscover = "-UITestEnableDiscover"
        static let withSplash = "-UITestWithSplash"
        static let slowDiscover = "-UITestSlowDiscover"
    }

    /// Category grids in Live TV and the Movies storefront are 3 columns wide.
    private static let categoryGridColumns = 3

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
        try await super.tearDown()
    }

    // MARK: - 1. Cold launch

    func testColdLaunchDefaultFocusOnHomeWithSplash() {
        launch([Launch.uiTestMode, Launch.withSplash])

        let homeTab = button(ID.Nav.home)
        XCTAssertTrue(homeTab.waitForExistence(timeout: 15), "Home tab never appeared after the launch splash.")
        assertFocus(homeTab, timeout: 10, "Home tab should own focus once the splash has faded out.")

        let quickStart = button(ID.homeQuickStart)
        XCTAssertTrue(quickStart.waitForExistence(timeout: 5), "Home quick start button should be rendered.")
        attachScreenshot(named: "tvOS-Home")

        // The splash fade and Home content loading must not steal focus afterwards.
        XCTAssertFalse(
            waitUntil(timeout: 1.0) { quickStart.hasFocus || !homeTab.hasFocus },
            "Focus drifted away from the Home tab after launch. Focused: \(focusedIdentifier() ?? "nil")"
        )
        XCTAssertTrue(homeTab.hasFocus)
        XCTAssertFalse(quickStart.hasFocus, "Home quick start must not steal the initial focus.")
    }

    // MARK: - 2. Top bar order + click-to-select

    func testTopNavBarOrderDiscoverBeforeMyStuffAndClickToSelect() {
        launch([Launch.uiTestMode, Launch.enableDiscover])

        let orderedTabs = [
            ID.Nav.search, ID.Nav.home, ID.Nav.liveTV, ID.Nav.movies,
            ID.Nav.series, ID.Nav.discover, ID.Nav.myStuff,
        ]
        for identifier in orderedTabs {
            XCTAssertTrue(button(identifier).waitForExistence(timeout: 10), "Missing top bar tab \(identifier).")
        }

        let minXs = orderedTabs.map { button($0).frame.minX }
        for (index, pair) in zip(minXs, minXs.dropFirst()).enumerated() {
            XCTAssertLessThan(
                pair.0, pair.1,
                "Top bar order broken: \(orderedTabs[index]) (minX \(pair.0)) should be left of \(orderedTabs[index + 1]) (minX \(pair.1))."
            )
        }

        assertFocus(button(ID.Nav.home), timeout: 10, "Home tab should be focused on launch.")

        // Hover across tabs without ever pressing Select.
        for identifier in [ID.Nav.liveTV, ID.Nav.movies, ID.Nav.series, ID.Nav.discover, ID.Nav.myStuff] {
            moveFocus(direction: .right, untilFocused: button(identifier), maxPresses: 2)
        }

        // Dwell on My Stuff: nothing may switch without an explicit click.
        let myStuffRoot = container(ID.myStuffRoot)
        XCTAssertFalse(myStuffRoot.waitForExistence(timeout: 0.5), "Hovering My Stuff must not open it.")
        XCTAssertTrue(button(ID.Nav.myStuff).hasFocus, "Focus should still rest on the My Stuff tab.")
        XCTAssertTrue(button(ID.homeQuickStart).exists, "Home content should still be shown while hovering tabs.")
        XCTAssertFalse(myStuffRoot.exists, "My Stuff opened on hover; auto-switching should be gone.")
        XCTAssertFalse(button(ID.liveCategory(1)).exists, "Live TV opened on hover; auto-switching should be gone.")

        moveFocus(direction: .left, untilFocused: button(ID.Nav.liveTV), maxPresses: 6)

        // Hovering Live TV itself must not open it either; only Select does.
        let liveCategory1 = button(ID.liveCategory(1))
        XCTAssertFalse(liveCategory1.waitForExistence(timeout: 0.5), "Hovering Live TV must not open it.")
        XCTAssertTrue(button(ID.homeQuickStart).exists, "Home content should remain until Live TV is selected.")
        XCTAssertTrue(button(ID.Nav.liveTV).hasFocus, "Focus should rest on the Live TV tab before Select.")

        remote.press(.select)

        XCTAssertTrue(
            liveCategory1.waitForExistence(timeout: 10),
            "Selecting the Live TV tab should open Live TV categories."
        )
        attachScreenshot(named: "tvOS-Live")
        let screen = app.windows.firstMatch.frame
        for identifier in [ID.Nav.providers, ID.Nav.profiles] {
            let tab = button(identifier)
            XCTAssertTrue(tab.waitForExistence(timeout: 3), "\(identifier) should remain in the top bar on Live TV.")
            let frame = tab.frame
            XCTAssertFalse(frame.isEmpty, "\(identifier) should be laid out on Live TV.")
            XCTAssertTrue(
                screen.contains(CGPoint(x: frame.midX, y: frame.midY)),
                "\(identifier) should be on screen on Live TV (frame \(frame), screen \(screen))."
            )
        }
    }

    // MARK: - 3. Settings gear

    func testSettingsGearOpensSettingsDirectlyAndBackReturns() {
        launch([Launch.uiTestMode])

        let homeTab = button(ID.Nav.home)
        assertFocus(homeTab, timeout: 15, "Home tab should be focused on launch.")

        moveFocus(direction: .right, untilFocused: button(ID.Nav.myStuff), maxPresses: 8)
        moveFocus(direction: .right, untilFocused: button(ID.Nav.settings), maxPresses: 6)

        remote.press(.select)

        XCTAssertTrue(
            container(ID.settingsRoot).waitForExistence(timeout: 5),
            "Selecting the Settings gear should open Settings directly."
        )
        XCTAssertFalse(container(ID.myStuffRoot).exists, "Settings gear must not route through My Stuff.")

        remote.press(.menu)

        XCTAssertTrue(
            container(ID.settingsRoot).waitForNonExistence(timeout: 5),
            "Menu should dismiss Settings."
        )
        assertFocus(homeTab, timeout: 5, "Home tab should regain focus after leaving Settings.")
    }

    // MARK: - 4. Live TV deep scroll + fullscreen round trip

    func testLiveTVCategoriesDeepScrollFullscreenBackFocusRoundTrip() {
        launch([Launch.uiTestMode])
        openTopLevelTab(ID.Nav.liveTV, expecting: button(ID.liveCategory(1)))

        // Into the categories grid (possibly via the pill row), then down to row 4, col 1.
        focusGridItem(prefix: ID.liveCategoryPrefix, targetIndex: 10, idFor: ID.liveCategory)
        let category10 = button(ID.liveCategory(10))
        XCTAssertTrue(category10.hasFocus)

        remote.press(.select)

        let channel1 = button(ID.liveChannel(category: 10, item: 1))
        XCTAssertTrue(channel1.waitForExistence(timeout: 10), "Category 10 channel list did not open.")
        XCTAssertTrue(
            waitForFocusedIdentifier(withPrefix: ID.liveChannelPrefix, timeout: 5) != nil,
            "A channel should receive focus after entering the category. Focused: \(focusedIdentifier() ?? "nil")"
        )

        let channel3 = button(ID.liveChannel(category: 10, item: 3))
        moveFocus(direction: .down, untilFocused: channel3, maxPresses: 4)

        remote.press(.select)

        let player = container(ID.playerRoot)
        XCTAssertTrue(player.waitForExistence(timeout: 10), "Selecting a channel should launch the fullscreen player.")

        dismissPlayer(player)
        assertFocus(channel3, timeout: 5, "Leaving the player should restore focus to the channel that launched it.")

        remote.press(.menu)
        assertFocus(category10, timeout: 5, "Leaving the channel list should restore focus to the opened category.")
        XCTAssertFalse(button(ID.livePillCategories).hasFocus, "Focus must not jump to the Categories pill.")
    }

    // MARK: - 5. Movies storefront deep scroll + folder round trip

    func testMoviesStorefrontDeepScrollFolderBackFocusRoundTrip() {
        launch([Launch.uiTestMode])
        openTopLevelTab(ID.Nav.movies, expecting: button(ID.movieCategory(1)))

        focusGridItem(prefix: ID.movieCategoryPrefix, targetIndex: 10, idFor: ID.movieCategory)
        let category10 = button(ID.movieCategory(10))
        XCTAssertTrue(category10.hasFocus)

        remote.press(.select)

        let firstMovie = button(ID.movieItem(category: 10, item: 1))
        XCTAssertTrue(firstMovie.waitForExistence(timeout: 10), "Movies category 10 folder did not open.")

        remote.press(.menu)

        XCTAssertTrue(firstMovie.waitForNonExistence(timeout: 5), "Menu should close the category folder.")
        assertFocus(category10, timeout: 5, "Closing the folder should restore focus to the opened category.")
    }

    // MARK: - 6. Discover loading -> content

    func testDiscoverSlowLoadingShowsCleanLoadingCardThenContent() throws {
        launch([Launch.uiTestMode, Launch.enableDiscover, Launch.slowDiscover])

        assertFocus(button(ID.Nav.home), timeout: 15, "Home tab should be focused on launch.")
        moveFocus(direction: .right, untilFocused: button(ID.Nav.discover), maxPresses: 8)
        remote.press(.select)

        // Sample atomic snapshots so loading/content states are never compared across a transition.
        let watched: Set<String> = [ID.discoverLoading, ID.discoverTasteStudio]
        var sawLoading = false
        var sawOverlap = false
        let finished = waitUntil(timeout: 15, pollInterval: 0.05) {
            guard let present = try? self.presentIdentifiers(in: watched) else { return false }
            let loading = present.contains(ID.discoverLoading)
            let tasteStudio = present.contains(ID.discoverTasteStudio)
            sawLoading = sawLoading || loading
            sawOverlap = sawOverlap || (loading && tasteStudio)
            return tasteStudio && !loading
        }

        XCTAssertTrue(sawLoading, "Discover loading card should be shown while slow curation is in progress.")
        XCTAssertFalse(sawOverlap, "Taste Studio must never be visible while the Discover loading card is showing.")
        XCTAssertTrue(finished, "Discover never finished curating (stuck on loading card?).")

        XCTAssertTrue(button(ID.discoverTasteStudio).waitForExistence(timeout: 2), "Taste Studio button should be shown.")
        XCTAssertTrue(container(ID.discoverContent).waitForExistence(timeout: 2), "Populated Discover content should be shown.")
        XCTAssertFalse(container(ID.discoverLoading).exists, "Loading card should be gone once Discover is populated.")
    }

    // MARK: - 7. Back from a top-level section

    func testBackFromTopLevelSectionReturnsFocusToHome() {
        launch([Launch.uiTestMode])
        openTopLevelTab(ID.Nav.liveTV, expecting: button(ID.liveCategory(1)))

        remote.press(.menu)

        let quickStart = button(ID.homeQuickStart)
        XCTAssertTrue(quickStart.waitForExistence(timeout: 5), "Menu from Live TV should return to Home.")
        let homeTab = button(ID.Nav.home)
        assertFocus(homeTab, timeout: 5, "Home tab should own focus after backing out of a section.")
        XCTAssertFalse(quickStart.hasFocus, "Home quick start must not steal focus when returning to Home.")
    }

    // MARK: - Remote navigation helpers

    /// Waits until `element` exists and reports `hasFocus == true`.
    @discardableResult
    func waitForFocus(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "exists == true AND hasFocus == true")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        if XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed { return true }
        // Final synchronous check covers the predicate expectation's coarse polling interval.
        return element.exists && element.hasFocus
    }

    /// Presses `direction` one step at a time, waiting for focus to settle after every press,
    /// until `element` is focused. Fails the test if the target is not reached.
    @discardableResult
    func moveFocus(
        direction: XCUIRemote.Button,
        untilFocused element: XCUIElement,
        maxPresses: Int = 10,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        if element.exists && element.hasFocus { return true }

        for _ in 0..<maxPresses {
            let previous = focusedIdentifier()
            remote.press(direction)
            _ = waitUntil(timeout: 1.0) {
                (element.exists && element.hasFocus) || self.focusedIdentifier() != previous
            }
            if waitForFocus(element, timeout: 0.3) { return true }
        }

        XCTFail(
            "Could not focus '\(element.identifier)' pressing \(direction) \(maxPresses)x. Focused: \(focusedIdentifier() ?? "nil")",
            file: file,
            line: line
        )
        return false
    }

    /// Presses a remote button `times` times, pausing `delay` seconds between presses.
    func press(_ button: XCUIRemote.Button, times: Int = 1, delay: TimeInterval = 0.25) {
        for index in 0..<times {
            remote.press(button)
            if index < times - 1 {
                RunLoop.current.run(until: Date().addingTimeInterval(delay))
            }
        }
    }

    // MARK: - Flow helpers

    private func launch(_ arguments: [String]) {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        self.app = app
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func button(_ identifier: String) -> XCUIElement {
        app.buttons[identifier]
    }

    private func container(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func assertFocus(
        _ element: XCUIElement,
        timeout: TimeInterval,
        _ message: @autoclosure () -> String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            waitForFocus(element, timeout: timeout),
            "\(message()) Focused: \(focusedIdentifier() ?? "nil")",
            file: file,
            line: line
        )
    }

    /// From launch, moves along the top bar to `tabIdentifier`, selects it and waits for `marker`.
    private func openTopLevelTab(
        _ tabIdentifier: String,
        expecting marker: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertFocus(button(ID.Nav.home), timeout: 15, "Home tab should be focused on launch.", file: file, line: line)
        moveFocus(direction: .right, untilFocused: button(tabIdentifier), maxPresses: 8, file: file, line: line)
        remote.press(.select)
        XCTAssertTrue(
            marker.waitForExistence(timeout: 10),
            "Selecting \(tabIdentifier) did not show '\(marker.identifier)'.",
            file: file,
            line: line
        )
    }

    /// Moves focus into a 3-column grid of `<prefix>…-NN` buttons and walks it to `targetIndex` (1-based).
    private func focusGridItem(
        prefix: String,
        targetIndex: Int,
        idFor: (Int) -> String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let target = button(idFor(targetIndex))
        let columns = Self.categoryGridColumns

        // Step down from the top bar (and any pill row) until a grid cell has focus.
        var entered = waitForFocusedIdentifier(withPrefix: prefix, timeout: 0.3) != nil
        for _ in 0..<4 where !entered {
            let previous = focusedIdentifier()
            remote.press(.down)
            _ = waitUntil(timeout: 1.0) { self.focusedIdentifier() != previous }
            entered = waitForFocusedIdentifier(withPrefix: prefix, timeout: 0.5) != nil
        }
        guard entered else {
            XCTFail("Focus never entered grid '\(prefix)'. Focused: \(focusedIdentifier() ?? "nil")", file: file, line: line)
            return
        }

        let maxSteps = 20
        for _ in 0..<maxSteps {
            if waitForFocus(target, timeout: 0.2) { return }
            guard
                let focused = focusedIdentifier(),
                focused.hasPrefix(prefix),
                let current = trailingIndex(of: focused)
            else {
                XCTFail("Lost focus while walking grid '\(prefix)'. Focused: \(focusedIdentifier() ?? "nil")", file: file, line: line)
                return
            }

            let rowDelta = (targetIndex - 1) / columns - (current - 1) / columns
            let columnDelta = (targetIndex - 1) % columns - (current - 1) % columns
            let direction: XCUIRemote.Button
            if rowDelta != 0 {
                direction = rowDelta > 0 ? .down : .up
            } else {
                direction = columnDelta > 0 ? .right : .left
            }

            remote.press(direction)
            _ = waitUntil(timeout: 1.0) { self.focusedIdentifier() != focused }
        }

        XCTAssertTrue(
            waitForFocus(target, timeout: 1),
            "Could not reach '\(target.identifier)' in grid. Focused: \(focusedIdentifier() ?? "nil")",
            file: file,
            line: line
        )
    }

    /// Exits the fullscreen player with a single Menu press (a retry could mask a regression
    /// or overshoot out of the channel list if dismissal is merely slow).
    private func dismissPlayer(_ player: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        remote.press(.menu)
        XCTAssertTrue(player.waitForNonExistence(timeout: 6), "A single Menu press should dismiss the player.", file: file, line: line)
    }

    // MARK: - Focus & polling primitives

    private func focusedElement() -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "hasFocus == true AND identifier != ''"))
            .firstMatch
    }

    private func focusedIdentifier() -> String? {
        let element = focusedElement()
        guard element.exists else { return nil }
        let identifier = element.identifier
        return identifier.isEmpty ? nil : identifier
    }

    private func waitForFocusedIdentifier(withPrefix prefix: String, timeout: TimeInterval) -> String? {
        var match: String?
        _ = waitUntil(timeout: timeout) {
            if let identifier = self.focusedIdentifier(), identifier.hasPrefix(prefix) {
                match = identifier
                return true
            }
            return false
        }
        return match
    }

    private func trailingIndex(of identifier: String) -> Int? {
        identifier.split(separator: "-").last.flatMap { Int($0) }
    }

    /// Returns which of `identifiers` are present in a single, atomic accessibility snapshot.
    private func presentIdentifiers(in identifiers: Set<String>) throws -> Set<String> {
        var found = Set<String>()
        var stack: [XCUIElementSnapshot] = [try app.snapshot()]
        while let node = stack.popLast() {
            if identifiers.contains(node.identifier) { found.insert(node.identifier) }
            stack.append(contentsOf: node.children)
        }
        return found
    }

    @discardableResult
    private func waitUntil(
        timeout: TimeInterval,
        pollInterval: TimeInterval = 0.1,
        _ condition: () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(pollInterval))
        } while Date() < deadline
        return condition()
    }
}
