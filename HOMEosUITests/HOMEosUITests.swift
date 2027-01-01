import XCTest


private enum ShellUITestMetrics {
    static let minimumHitTarget: CGFloat = 44
}

final class HOMEosUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchSampleApp(
        orientation: UIDeviceOrientation = .landscapeLeft,
        additionalLaunchArguments: [String] = []
    ) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["--sample-ui"] + additionalLaunchArguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        return app
    }

    /// Taps a navigation affordance and waits for the destination section,
    /// retrying the tap once when the destination does not appear. CI runners
    /// can lose upwards of a minute to automation-session setup around app
    /// launch, and in that state a single short existence wait is not a
    /// meaningful measurement of anything. Sidebar navigation taps are
    /// idempotent: if the first tap did navigate but the wait expired anyway,
    /// tapping the already-selected item again is a harmless no-op.
    private func navigateByTapping(
        in app: XCUIApplication,
        tapIdentifier: String,
        destinationIdentifier: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let destination = element(in: app, identifier: destinationIdentifier)
        for _ in 1...2 {
            element(in: app, identifier: tapIdentifier).tap()
            if destination.waitForExistence(timeout: 10) {
                return
            }
        }
        XCTFail(
            "\(destinationIdentifier) must appear after tapping \(tapIdentifier)",
            file: file,
            line: line
        )
    }

    /// Budget for post-interaction existence waits. The value is deliberately
    /// generous: CI evidence shows shared runners losing upwards of a minute
    /// to automation-session setup and scheduler noise, while the green path
    /// returns as soon as the element appears, so generosity costs nothing
    /// when the product is healthy. These assertions test that UI *eventually*
    /// appears in response to interaction — there is no sub-second product
    /// SLA being measured here.
    private let interactionWait: TimeInterval = 15

    private func element(in app: XCUIApplication, identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Geometry is asynchronous while iPadOS rotates the scene, lays out the
    /// split columns and measures the Ask editor. XCTest evaluates `frame`
    /// immediately, so exact-layout assertions use a short stability window
    /// rather than accidentally measuring a rotation/layout transition.
    /// Non-asserting frame-stability probe: returns the settled frame, or nil
    /// when the geometry never stabilises inside the timeout. Scroll-acceptance
    /// loops need the nil outcome as a retry signal rather than a test failure.
    private func settledFrame(
        of element: XCUIElement,
        timeout: TimeInterval = 5,
        stabilityWindow: TimeInterval = 0.5,
        tolerance: CGFloat = 0.5
    ) -> CGRect? {
        let deadline = Date().addingTimeInterval(timeout)
        var measuredFrame = element.frame
        var stableSince = Date()
        repeat {
            let sample = element.frame
            let isStable = abs(sample.minX - measuredFrame.minX) <= tolerance
                && abs(sample.minY - measuredFrame.minY) <= tolerance
                && abs(sample.width - measuredFrame.width) <= tolerance
                && abs(sample.height - measuredFrame.height) <= tolerance
            if isStable {
                if Date().timeIntervalSince(stableSince) >= stabilityWindow {
                    return sample
                }
            } else {
                measuredFrame = sample
                stableSince = Date()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return nil
    }

    private func waitForSettledFrame(
        of element: XCUIElement,
        timeout: TimeInterval = 5,
        stabilityWindow: TimeInterval = 0.5,
        tolerance: CGFloat = 0.5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> CGRect {
        if let frame = settledFrame(of: element, timeout: timeout, stabilityWindow: stabilityWindow, tolerance: tolerance) {
            return frame
        }
        XCTFail("Geometry did not settle; last frame was \(element.frame)", file: file, line: line)
        return element.frame
    }

    private func waitForHittable(
        _ element: XCUIElement,
        timeout: TimeInterval = 5
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists && element.isHittable { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return element.exists && element.isHittable
    }

    private func scrollDashboardUntilHittable(
        in app: XCUIApplication,
        target: XCUIElement,
        maximumSwipes: Int = 12
    ) -> Bool {
        // The dashboard identifier deliberately remains on the whole measured
        // dashboard surface rather than adding test-only accessibility structure
        // inside SwiftUI's scroll implementation. A swipe in that visible region
        // still drives the underlying scroll view.
        let dashboard = element(in: app, identifier: "shell.dashboard")
        guard dashboard.waitForExistence(timeout: 5) else { return false }
        return scrollUntilHittable(dashboard, element: target, maximumSwipes: maximumSwipes)
    }

    private func scrollUntilHittable(
        _ scrollView: XCUIElement,
        element: XCUIElement,
        maximumSwipes: Int = 8
    ) -> Bool {
        if waitForHittable(element, timeout: 0.5) { return true }
        for _ in 0..<maximumSwipes {
            scrollView.swipeUp()
            if waitForHittable(element, timeout: 0.5) { return true }
        }
        return false
    }

    private func assertMinimumHitTarget(
        _ element: XCUIElement,
        _ description: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(element.exists, "\(description) must exist before measuring its hit target", file: file, line: line)
        guard element.exists else { return }
        let frame = waitForSettledFrame(of: element)
        XCTAssertGreaterThanOrEqual(
            frame.width,
            ShellUITestMetrics.minimumHitTarget,
            "\(description) width must satisfy the 44 pt minimum target (frame=\(frame))",
            file: file,
            line: line
        )
        XCTAssertGreaterThanOrEqual(
            frame.height,
            ShellUITestMetrics.minimumHitTarget,
            "\(description) height must satisfy the 44 pt minimum target (frame=\(frame))",
            file: file,
            line: line
        )
    }

    func testSampleShellDashboardLaunchesWithTruthfulTiles() throws {
        let app = launchSampleApp()

        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))
        XCTAssertTrue(element(in: app, identifier: "shell.sidebar").exists)
        XCTAssertTrue(element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp").waitForExistence(timeout: interactionWait))
        XCTAssertFalse(element(in: app, identifier: "askHome.commandBar").exists, "HOMEos ships no Ask HOMEos bar or external AI entry point")
    }


    func testLandscapeSidebarIsCompactAndDashboardKeepsFourColumnWidth() throws {
        let app = launchSampleApp()
        let dashboard = element(in: app, identifier: "shell.dashboard")
        XCTAssertTrue(dashboard.waitForExistence(timeout: 20))
        // iPadOS 15 backs SwiftUI List with UITableView while newer runtimes
        // use UICollectionView. The product must not depend on that private
        // backing choice, so the geometry assertion accepts either harness.
        let collectionSidebar = app.collectionViews["shell.sidebar"]
        let tableSidebar = app.tables["shell.sidebar"]
        let sidebar = collectionSidebar.exists ? collectionSidebar : tableSidebar
        XCTAssertTrue(sidebar.waitForExistence(timeout: interactionWait))

        let sidebarFrame = waitForSettledFrame(of: sidebar)
        let tile = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tile.waitForExistence(timeout: interactionWait))
        let tileFrame = waitForSettledFrame(of: tile)
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "The landscape-first geometry test must actually launch in landscape")
        // The dashboard and sidebar accessibility identifiers are deliberately
        // attached to SwiftUI surfaces whose private backing views can report
        // different widths on different iPadOS versions. In particular, an
        // iPadOS 18 collection backing may extend beyond the visible 260 pt
        // primary column. Measure the effective compact sidebar width from the
        // detail surface instead: tiles always start after the owner-required
        // 20 pt detail margin, so the detail leading edge is the visible
        // sidebar boundary. Width arithmetic still uses the real measured
        // layout rather than a device constant.
        let detailLeadingEdge = tileFrame.minX - 20
        XCTAssertGreaterThanOrEqual(
            detailLeadingEdge,
            260,
            "The effective compact sidebar width must not collapse below 260 pt (sidebar backing frame=\(sidebarFrame), tile=\(tileFrame))"
        )
        XCTAssertLessThanOrEqual(
            detailLeadingEdge,
            280,
            "The effective compact sidebar width must not consume more than 280 pt (sidebar backing frame=\(sidebarFrame), tile=\(tileFrame))"
        )
        let detailWidth = app.frame.width - detailLeadingEdge
        XCTAssertGreaterThanOrEqual(
            detailWidth,
            748,
            "Landscape detail width must preserve the owner's four-column minimum at 1024x768"
        )
        let contentWidth = detailWidth - 40
        let expectedFourColumnWidth = (contentWidth - 36) / 4
        XCTAssertEqual(
            tileFrame.width,
            expectedFourColumnWidth,
            accuracy: 2,
            "Landscape detail width \(detailWidth) must render four columns at the owner-required width (app=\(app.frame), sidebar=\(sidebarFrame), tile=\(tileFrame)), not fall back to the portrait cap"
        )
    }

    func testPortraitDashboardRemainsUsableWithPortraitColumnCap() throws {
        let app = launchSampleApp(orientation: .portrait)
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))
        XCTAssertLessThan(app.frame.width, app.frame.height, "The secondary portrait test must actually launch in portrait")

        let tile = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tile.waitForExistence(timeout: interactionWait))
        let tileFrame = waitForSettledFrame(of: tile)
        XCTAssertGreaterThanOrEqual(tileFrame.minX, 0)
        XCTAssertLessThanOrEqual(tileFrame.maxX, app.frame.width)

        // Portrait is capped at three columns even though 768 pt could fit
        // four minimum-width tiles. When the system keeps a compact portrait
        // sidebar visible, the narrower detail truthfully reduces to two or
        // one column by the same width arithmetic.
        let detailLeadingEdge = tileFrame.minX - 20
        let detailWidth = app.frame.width - detailLeadingEdge
        let expectedColumns: CGFloat = detailWidth >= 568 ? 3 : (detailWidth >= 388 ? 2 : 1)
        let expectedTileWidth = (detailWidth - 40 - ((expectedColumns - 1) * 12)) / expectedColumns
        XCTAssertEqual(
            tileFrame.width,
            expectedTileWidth,
            accuracy: 2,
            "Portrait width \(detailWidth) must use the portrait column cap without horizontal overflow (app=\(app.frame), tile=\(tileFrame))"
        )
    }

    func testAccessibilityTextSizeUsesOneColumnWithoutHorizontalOverflow() throws {
        let app = launchSampleApp(additionalLaunchArguments: [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "The accessibility-size test must remain in the primary landscape orientation")

        let summary = element(in: app, identifier: "shell.summary.climate")
        XCTAssertTrue(summary.waitForExistence(timeout: interactionWait))
        let summaryFrame = waitForSettledFrame(of: summary)
        XCTAssertGreaterThanOrEqual(summaryFrame.minX, 0)
        XCTAssertLessThanOrEqual(summaryFrame.maxX, app.frame.width)

        XCTAssertFalse(element(in: app, identifier: "askHome.commandBar").exists)

        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.favourites", destinationIdentifier: "shell.favourites")
        let tile = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tile.waitForExistence(timeout: interactionWait))
        let tileFrame = waitForSettledFrame(of: tile)
        XCTAssertGreaterThanOrEqual(tileFrame.minX, 0)
        XCTAssertLessThanOrEqual(tileFrame.maxX, app.frame.width)

        // Accessibility text sizes deliberately collapse every device grid to
        // one column. Deriving the detail width from the tile keeps this
        // exact without hard-coding a simulator or sidebar width.
        let detailLeadingEdge = tileFrame.minX - 20
        let detailWidth = app.frame.width - detailLeadingEdge
        XCTAssertEqual(
            tileFrame.width,
            detailWidth - 40,
            accuracy: 2,
            "Accessibility text size must use the single-column width without horizontal overflow (app=\(app.frame), tile=\(tileFrame))"
        )
    }

    func testLightTileBodyOpensDetailSheet() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))
        let tileBody = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tileBody.waitForExistence(timeout: interactionWait))
        tileBody.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: interactionWait))
        XCTAssertTrue(app.staticTexts["Kitchen Lamp"].exists)
    }

    func testSidebarFavouritesAndDeviceDetailOpenInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.favourites", destinationIdentifier: "shell.favourites")
        XCTAssertTrue(element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp").waitForExistence(timeout: interactionWait))

        let detailAffordance = element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp")
        XCTAssertTrue(detailAffordance.waitForExistence(timeout: interactionWait))
        assertMinimumHitTarget(detailAffordance, "Tile detail affordance")
        detailAffordance.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: interactionWait))
        XCTAssertTrue(app.staticTexts["Kitchen Lamp"].exists)
        XCTAssertTrue(app.staticTexts["Favourites are stored only in this app on this iPad. They do not sync to other devices."].exists)
        XCTAssertTrue(app.staticTexts["Sample device data is read-only in this shell build."].exists)

        let turnOff = app.buttons["Kitchen Lamp, turn off"]
        XCTAssertTrue(turnOff.waitForExistence(timeout: interactionWait))
        assertMinimumHitTarget(turnOff, "Device power control")
        turnOff.tap()
        XCTAssertTrue(app.staticTexts["Sample data is read-only"].waitForExistence(timeout: interactionWait))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No device command or favourite change was made")).firstMatch.exists)
        app.buttons["OK"].tap()
        let done = element(in: app, identifier: "shell.detail.done")
        XCTAssertTrue(done.waitForExistence(timeout: interactionWait))
        assertMinimumHitTarget(done, "Detail Done button")
        done.tap()
    }


    func testHiveHeatingScheduleOpensTruthfulReadOnlySampleWeek() throws {
        // Portrait is the narrower schedule layout, so this test doubles as
        // the no-horizontal-overflow owner check rather than relying only on
        // the roomier landscape canvas.
        let app = launchSampleApp(orientation: .portrait)
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))
        XCTAssertLessThan(app.frame.width, app.frame.height, "The heating schedule overflow test must actually run in portrait")

        // The schedule tests exercise the detail surface, not the tile's small
        // detail affordance (which the general shell test covers separately).
        // Use the large tile body so vertical dashboard scrolling cannot make
        // this feature test depend on the exact first-row/header overlap behaviour.
        let tileBody = element(in: app, identifier: "shell.tile.body.sample.hive:hall-thermostat")
        XCTAssertTrue(
            scrollDashboardUntilHittable(in: app, target: tileBody),
            "The Hall thermostat tile must remain vertically reachable on the dashboard"
        )
        tileBody.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))

        let openSchedule = element(in: app, identifier: "deviceDetail.hiveSchedule.open.heating")
        XCTAssertTrue(openSchedule.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(openSchedule), "The Hive weekly heating schedule entry must be reachable without scrolling")
        assertMinimumHitTarget(openSchedule, "Heating schedule entry")
        openSchedule.tap()

        let editor = element(in: app, identifier: "hiveSchedule.editor")
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let editorFrame = waitForSettledFrame(of: editor)
        XCTAssertGreaterThanOrEqual(editorFrame.minX, 0)
        XCTAssertLessThanOrEqual(editorFrame.maxX, app.frame.width)
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.readOnlyNotice").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.progression").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.week").exists)
        let monday = element(in: app, identifier: "hiveSchedule.day.monday")
        XCTAssertTrue(monday.exists)
        XCTAssertGreaterThanOrEqual(monday.frame.minX, 0)
        XCTAssertLessThanOrEqual(monday.frame.maxX, app.frame.width, "Schedule day content must not overflow horizontally")
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.day.sunday").exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "not following these slots")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "does not update continuously")).firstMatch.exists)
        XCTAssertFalse(element(in: app, identifier: "hiveSchedule.edit").exists, "Read-only sample schedules must not imitate editing or writes")
        XCTAssertFalse(element(in: app, identifier: "hiveSchedule.replace").exists, "Read-only sample schedules must not expose destructive replacement")

        let done = element(in: app, identifier: "hiveSchedule.done")
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        assertMinimumHitTarget(done, "Schedule Done button")
        done.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
    }

    func testHiveHotWaterScheduleOpensTruthfulReadOnlySampleWeek() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        let tileBody = element(in: app, identifier: "shell.tile.body.sample.hive:hall-hot-water")
        XCTAssertTrue(
            scrollDashboardUntilHittable(in: app, target: tileBody),
            "The Hall hot-water tile must remain vertically reachable on the dashboard"
        )
        tileBody.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))

        let openSchedule = element(in: app, identifier: "deviceDetail.hiveSchedule.open.hotWater")
        XCTAssertTrue(openSchedule.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(openSchedule), "The Hive weekly hot-water schedule entry must be reachable without scrolling")
        assertMinimumHitTarget(openSchedule, "Hot-water schedule entry")
        openSchedule.tap()

        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.editor").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.readOnlyNotice").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.progression").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.day.monday").exists)
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.day.sunday").exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Current mode is Schedule")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Sample fixture data is not live Hive state")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Hive cloud state is poll-derived")).firstMatch.exists)
        XCTAssertFalse(element(in: app, identifier: "hiveSchedule.edit").exists)
        XCTAssertFalse(element(in: app, identifier: "hiveSchedule.replace").exists)
    }

    func testPillSliderVerticalPanScrollsWhileHorizontalDragStillCommits() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        let tileBody = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tileBody.waitForExistence(timeout: 5))
        tileBody.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        let detailScroll = element(in: app, identifier: "deviceDetail.scroll")
        XCTAssertTrue(detailScroll.waitForExistence(timeout: 5))

        let slider = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Kitchen Lamp brightness"))
            .firstMatch
        XCTAssertTrue(
            scrollUntilHittable(detailScroll, element: slider),
            "The brightness pill must be reachable before testing direct manipulation"
        )

        // A horizontal drag is pill direct manipulation. In sample mode the
        // resulting proposal is deliberately blocked with truthful read-only
        // feedback, which gives this UI test a deterministic commit signal
        // without imitating a device write.
        let horizontalStart = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
        let horizontalEnd = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        horizontalStart.press(forDuration: 0.15, thenDragTo: horizontalEnd)
        XCTAssertTrue(
            app.staticTexts["Sample data is read-only"].waitForExistence(timeout: 3),
            "Horizontal pill manipulation must still produce a local commit"
        )
        app.buttons["OK"].tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))

        // Starting the same kind of drag vertically must remain the detail
        // surface's scroll gesture. It must neither emit an accidental value
        // commit nor leave the content immobilised behind the large pill.
        XCTAssertTrue(waitForHittable(slider, timeout: 2))
        let beforeVerticalPan = slider.frame
        let verticalStart = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let verticalEnd = verticalStart.withOffset(CGVector(dx: 0, dy: -180))
        verticalStart.press(forDuration: 0.15, thenDragTo: verticalEnd)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertFalse(
            app.staticTexts["Sample data is read-only"].exists,
            "A mostly vertical pan beginning on the pill must not commit an accidental brightness value"
        )
        XCTAssertLessThan(
            slider.frame.minY,
            beforeVerticalPan.minY - 20,
            "A vertical pan beginning on the pill must scroll the detail surface"
        )
    }

    func testHiveScheduleAccessibilityTextSizeRemainsUsableWithoutHorizontalOverflow() throws {
        let app = launchSampleApp(additionalLaunchArguments: [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        let tileBody = element(in: app, identifier: "shell.tile.body.sample.hive:hall-thermostat")
        XCTAssertTrue(
            scrollDashboardUntilHittable(in: app, target: tileBody),
            "The thermostat tile must remain vertically reachable and hittable at accessibility text size"
        )
        tileBody.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))

        let detailScroll = element(in: app, identifier: "deviceDetail.scroll")
        XCTAssertTrue(detailScroll.waitForExistence(timeout: 5))
        let openSchedule = element(in: app, identifier: "deviceDetail.hiveSchedule.open.heating")
        XCTAssertTrue(
            scrollUntilHittable(detailScroll, element: openSchedule),
            "At accessibility text sizes the schedule entry may require vertical scrolling, but it must remain reachable"
        )
        assertMinimumHitTarget(openSchedule, "Accessibility-size heating schedule entry")
        openSchedule.tap()

        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.editor").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "hiveSchedule.progression").waitForExistence(timeout: 5))
        let monday = element(in: app, identifier: "hiveSchedule.day.monday")
        XCTAssertTrue(monday.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(monday.frame.minX, 0)
        XCTAssertLessThanOrEqual(monday.frame.maxX, app.frame.width, "Accessibility-size schedule content must not overflow horizontally")
        XCTAssertFalse(element(in: app, identifier: "hiveSchedule.edit").exists)

        let done = element(in: app, identifier: "hiveSchedule.done")
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        assertMinimumHitTarget(done, "Accessibility-size schedule Done button")
    }

    func testSampleRingCameraDetailIsTruthfulWithoutFakeMedia() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        // Cameras sit in the dedicated dashboard camera row rather than inside
        // room sections, so the doorbell is opened from there.
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard.cameras").waitForExistence(timeout: interactionWait))
        let detailAffordance = element(in: app, identifier: "shell.tile.detail.sample.ring:front-doorbell")
        XCTAssertTrue(scrollDashboardUntilHittable(in: app, target: detailAffordance), "Dashboard camera row must be reachable by scrolling")
        detailAffordance.tap()

        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        let sampleNotice = element(in: app, identifier: "ringMedia.sampleNotice")
        XCTAssertTrue(sampleNotice.waitForExistence(timeout: 5))
        let sampleCopyExists = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "no fake media is shown")).firstMatch.exists
        XCTAssertTrue(sampleNotice.label.contains("no fake media is shown") || sampleCopyExists)
        let liveCopyExists = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Live view isn’t available for this camera.")).firstMatch.exists
        XCTAssertTrue(sampleNotice.label.contains("Live view isn’t available for this camera.") || liveCopyExists)
        XCTAssertFalse(element(in: app, identifier: "ringMedia.snapshotImage").exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ringMedia.playRecording")).firstMatch.exists)

        let done = element(in: app, identifier: "shell.detail.done")
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    func testSampleCamerasAppearOnceInTheDedicatedRow() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        // The camera row is its own dashboard section and the doorbell appears
        // in it exactly once: it must not also be repeated inside its room.
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard.cameras").waitForExistence(timeout: interactionWait))
        navigateByTapping(
            in: app,
            tapIdentifier: "shell.sidebar.room.sample.room.outside",
            destinationIdentifier: "shell.tile.body.sample.tapo:porch-light"
        )
        let doorbellTiles = app.descendants(matching: .any)
            .matching(identifier: "shell.tile.body.sample.ring:front-doorbell")
        XCTAssertEqual(doorbellTiles.count, 1, "A camera must be shown once, in the Cameras row, not repeated in its room section")
    }

    func testSampleDeviceDetailOffersRoomPicker() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.favourites", destinationIdentifier: "shell.favourites")
        let detailAffordance = element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp")
        XCTAssertTrue(detailAffordance.waitForExistence(timeout: interactionWait))
        detailAffordance.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: interactionWait))

        let roomPicker = element(in: app, identifier: "shell.detail.room")
        XCTAssertTrue(roomPicker.waitForExistence(timeout: interactionWait))
        XCTAssertTrue(roomPicker.label.hasPrefix("Room, "), "Room picker must announce the current room, got: \(roomPicker.label)")
        assertMinimumHitTarget(roomPicker, "Device room picker")

        // Sample mode is read-only: the picker is present but the detail sheet
        // keeps its sample notice and Done still closes it.
        XCTAssertTrue(element(in: app, identifier: "shell.detail.done").waitForExistence(timeout: interactionWait))
        element(in: app, identifier: "shell.detail.done").tap()
    }


    func testDeviceDetailAutomationSectionsRenderInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))

        // The kitchen lamp sample carries all three automation capabilities, so
        // the capability-driven planner must surface all three sections.
        XCTAssertTrue(element(in: app, identifier: "shell.detail.section.deviceSchedule").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "shell.detail.section.countdownTimer").exists)
        XCTAssertTrue(element(in: app, identifier: "shell.detail.section.awayMode").exists)

        // Sample rules load on demand. Assertions use locale-independent copy:
        // clock times render as "7:00 AM" in en_US and "07:00" in en_GB, but
        // the repeat/action composition and solar text are format-stable.
        XCTAssertTrue(app.staticTexts["Weekdays · Turn on"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Every day · Turn off"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "before sunset")).firstMatch.exists)

        // The automation sections sit below the fold in the detail sheet:
        // scroll until the schedule section is actually visible before
        // capturing, otherwise the screenshot reviews nothing. XCUI
        // existence queries see off-screen hierarchy, so hittability is the
        // honest visibility signal here.
        scrollDetailSheetUntilVisible(app: app, identifier: "automation.schedule.add")
        attachScreenshot(named: "automation-detail-schedules", app: app)

        scrollDetailSheetUntilVisible(app: app, identifier: "automation.awayMode.add")
        attachScreenshot(named: "automation-detail-away-mode", app: app)

        // Writes in sample mode fail closed with the honest read-only copy,
        // exactly like device commands.
        let addSchedule = element(in: app, identifier: "automation.schedule.add")
        XCTAssertTrue(addSchedule.waitForExistence(timeout: 5))
    }

    /// Scrolls the open detail sheet upwards until the element is on screen
    /// and hittable, with a bounded number of swipes so a missing element
    /// fails the test rather than looping forever.
    private func scrollDetailSheetUntilVisible(
        app: XCUIApplication,
        identifier: String,
        maximumSwipes: Int = 12,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let target = element(in: app, identifier: identifier)
        let sheet = element(in: app, identifier: "shell.detail")
        var swipes = 0
        var settled = false
        while !settled && swipes < maximumSwipes {
            if !isVisibleByFrame(target, in: sheet) {
                // Slow press-drags were tried here and did not scroll the
                // sheet at all — XCUI's element swipe is the only reliable
                // scroller. The inertia it imparts is neutralised by the
                // acceptance gate below: visibility is only trusted after the
                // frame proves stable across a sampling window.
                sheet.swipeUp()
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                swipes += 1
                continue
            }
            // The target sits inside the visible sheet region; confirm its
            // frame is genuinely at rest before accepting. A non-settling
            // episode is a retry signal, not yet a failure.
            let restFrame = settledFrame(of: target, timeout: 2.5)
            settled = restFrame != nil && isVisibleByFrame(target, in: sheet)
            if !settled {
                swipes += 1
            }
        }
        // Deliberately no isHittable evaluation anywhere in this helper:
        // hit-test computation records an unswallowable test failure
        // ('activation point invalid') for elements whose accessible frame
        // does not hit-test cleanly — observed on SwiftUI hidden-label
        // toggles even when the control is fully visible and settled.
        // Visibility here means geometry only; interactions use coordinate
        // taps, and the semantic assertions after them are what prove the
        // interaction actually landed.
        XCTAssertTrue(
            settled && target.exists,
            "\(identifier) must become visible in the detail sheet after scrolling",
            file: file,
            line: line
        )
    }

    /// Anchor the row below the fixed sheet header. A swipe can overshoot
    /// the first schedule, even with its toggle still inside the sheet frame.
    private func requestSampleScheduleDeletion(in app: XCUIApplication) {
        let jump = app.buttons["deviceDetail.jump.deviceSchedule"]
        XCTAssertTrue(jump.waitForExistence(timeout: interactionWait))
        jump.tap()
        let delete = element(in: app, identifier: "automation.schedule.delete.sample-schedule-morning")
        XCTAssertTrue(waitForHittable(delete))
        delete.tap()
    }

    /// Geometry-only visibility test: the element exists, has a non-degenerate
    /// frame, and its midpoint lies inside the container's frame. This never
    /// performs hit-test computation, so it is safe to evaluate while scroll
    /// inertia or layout animation is still in flight — unlike `isHittable`.
    private func isVisibleByFrame(_ element: XCUIElement, in container: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard !frame.isNull, !frame.isEmpty else { return false }
        let containerFrame = container.frame
        guard !containerFrame.isNull, !containerFrame.isEmpty else { return false }
        return containerFrame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    func testDeviceDetailAutomationReadOnlySampleAlert() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Weekdays · Turn on"].waitForExistence(timeout: 10))

        // A sample-mode automation write surfaces the read-only truth rather
        // than pretending to write. Drive it through the delete confirmation:
        // plain buttons, unlike the SwiftUI Toggle whose synthesized taps are
        // not reliably delivered on every simulator runtime.
        requestSampleScheduleDeletion(in: app)
        let confirmation = app.alerts.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), "deletion confirmation alert must present")
        confirmation.buttons["Delete"].tap()

        // Query label-agnostically (iOS folds title and message into the alert label).
        let readOnly = app.alerts.firstMatch
        // `firstMatch` re-resolves to the next alert once the confirmation closes.
        let readOnlyTitle = readOnly.staticTexts["Sample data is read-only"]
        XCTAssertTrue(readOnlyTitle.waitForExistence(timeout: 5), "the write must present the read-only alert")
        readOnly.buttons["OK"].tap()
        XCTAssertTrue(readOnly.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Weekdays · Turn on"].exists, "sample rule must remain after the blocked delete")
    }

    func testDeviceDetailCountdownAndAwaySectionsRenderInSampleMode() throws {
        let app = launchSampleApp(orientation: .portrait)
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "shell.detail.section.countdownTimer").waitForExistence(timeout: 5))

        // The kitchen lamp countdown list is empty in the sample: honest empty
        // copy plus an arm affordance, never a fake timer.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No active timer")).firstMatch.waitForExistence(timeout: 10))

        // The away-mode section renders its sample window rule.
        XCTAssertTrue(element(in: app, identifier: "shell.detail.section.awayMode").exists)

        scrollDetailSheetUntilVisible(app: app, identifier: "automation.awayMode.add")
        attachScreenshot(named: "automation-detail-portrait", app: app)
    }

    func testDeviceDetailAutomationEditorsRenderInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Weekdays · Turn on"].waitForExistence(timeout: 10))

        // The editors open read-write even in sample mode; the honest
        // read-only boundary is at save time, so composing a rule is always
        // reviewable. Each editor is captured for visual review.
        scrollDetailSheetUntilVisible(app: app, identifier: "automation.schedule.add")
        element(in: app, identifier: "automation.schedule.add").tap()
        XCTAssertTrue(element(in: app, identifier: "automation.editor.save").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "automation.editor.day.0").exists)
        attachScreenshot(named: "automation-editor-schedule", app: app)
        element(in: app, identifier: "automation.editor.cancel").tap()

        scrollDetailSheetUntilVisible(app: app, identifier: "automation.timer.set")
        element(in: app, identifier: "automation.timer.set").tap()
        XCTAssertTrue(element(in: app, identifier: "automation.editor.save").waitForExistence(timeout: 5))
        attachScreenshot(named: "automation-editor-timer", app: app)
        element(in: app, identifier: "automation.editor.cancel").tap()

        scrollDetailSheetUntilVisible(app: app, identifier: "automation.awayMode.add")
        element(in: app, identifier: "automation.awayMode.add").tap()
        XCTAssertTrue(element(in: app, identifier: "automation.editor.save").waitForExistence(timeout: 5))
        attachScreenshot(named: "automation-editor-away-mode", app: app)
        element(in: app, identifier: "automation.editor.cancel").tap()
    }

    func testDeviceDetailAutomationDeletionAlertPresentsInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Weekdays · Turn on"].waitForExistence(timeout: 10))

        // The destructive-action confirmation alert is attached inside the
        // scrolled automation section. iPadOS 15 nested presentations have
        // already broken once in this surface, so the alert path is covered
        // explicitly rather than assumed.
        requestSampleScheduleDeletion(in: app)
        // Query the alert container label-agnostically: iOS concatenates
        // title and message into the alert element's accessibility label, so
        // keying `alerts` by the title string alone is version-fragile. The
        // title is asserted as content inside whichever alert appears.
        let confirmation = app.alerts.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), "deletion confirmation alert must present")
        XCTAssertTrue(confirmation.staticTexts["Delete this schedule?"].exists, "confirmation must name the schedule being deleted")
        confirmation.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Weekdays · Turn on"].waitForExistence(timeout: 5))
    }

    private func attachScreenshot(named name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNewlyDiscoveredUnsupportedDeviceIsListedHonestlyWithoutControls() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.activity", destinationIdentifier: "shell.activity")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "new device added: Tapo C200")).firstMatch.waitForExistence(timeout: interactionWait))

        element(in: app, identifier: "shell.sidebar.room.unassigned").tap()
        let detailAffordance = element(in: app, identifier: "shell.tile.detail.sample.tapo:legacy-device")
        XCTAssertTrue(detailAffordance.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Unsupported device"].exists)
        detailAffordance.tap()

        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        let notice = element(in: app, identifier: "detail.unsupportedNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.label.contains("HOMEos does not support SMART.IPCAMERA devices yet."))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Tapo C200, turn")).firstMatch.exists)
        XCTAssertFalse(app.sliders.firstMatch.exists)
        element(in: app, identifier: "shell.detail.done").tap()
    }

    /// Real shell with the DEBUG-only scripted sign-in backend: no vendor is
    /// contacted. Covers the reported "Sign in does nothing" bug: the button
    /// must enable once both fields are filled, show progress, then a visible
    /// wrong-password message.
    func testSignInShowsProgressAndWrongPasswordError() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-scripted-auth"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.integrations", destinationIdentifier: "shell.integrations")

        let existingSignIn = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier CONTAINS[c] %@", "integrations.signIn.", "hive")).firstMatch
        if existingSignIn.waitForExistence(timeout: 3) {
            existingSignIn.tap()
        } else {
            element(in: app, identifier: "integrations.addIntegration").tap()
            let hive = app.buttons["Hive"]
            XCTAssertTrue(hive.waitForExistence(timeout: interactionWait))
            hive.tap()
        }

        let submit = app.buttons["integrations.authentication.submitCredentials"]
        XCTAssertTrue(submit.waitForExistence(timeout: interactionWait))
        XCTAssertFalse(submit.isEnabled)
        XCTAssertTrue(element(in: app, identifier: "integrations.authentication.submitHint").exists)

        let username = app.textFields.matching(NSPredicate(format: "identifier CONTAINS %@", "username")).firstMatch
        XCTAssertTrue(username.waitForExistence(timeout: interactionWait))
        username.tap()
        username.typeText("owner@example.invalid")
        let password = app.secureTextFields.firstMatch
        password.tap()
        password.typeText("wrong-password")

        // Typing the password last must enable the button (the original bug).
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        let status = element(in: app, identifier: "integrations.authentication.status")
        // The scripted backend holds for 3 s; the button disappears while
        // the request is in flight, which is a synchronous UI fact.
        XCTAssertTrue(submit.waitForNonExistence(timeout: 2), "Sign in must be replaced by the in-progress state")
        XCTAssertTrue(status.label.contains("Signing in to Hive") || status.label.contains("wasn't accepted"), status.label)
        let rejected = expectation(for: NSPredicate(format: "label CONTAINS %@", "username or password wasn't accepted"), evaluatedWith: status)
        wait(for: [rejected], timeout: 10)
        XCTAssertTrue(app.buttons["integrations.authentication.tryAgain"].exists)
        app.buttons["integrations.authentication.done"].tap()

        // The integration list is offscreen when its detail is pushed.
        // Authentication must still present from the shell on that route.
        let hiveRow = element(in: app, identifier: "integrations.row.hive.main")
        XCTAssertTrue(hiveRow.waitForExistence(timeout: interactionWait))
        hiveRow.tap()
        let detailSignIn = app.buttons["integrations.detail.signIn.hive.main"]
        XCTAssertTrue(detailSignIn.waitForExistence(timeout: interactionWait))
        detailSignIn.tap()
        XCTAssertTrue(submit.waitForExistence(timeout: interactionWait))
        app.buttons["integrations.authentication.cancel"].tap()
    }

    func testSignInWithPhoneShowsSingleUseQRCodeAndCancelStopsIt() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-scripted-auth"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.integrations", destinationIdentifier: "shell.integrations")
        let existingSignIn = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier CONTAINS[c] %@", "integrations.signIn.", "hive")).firstMatch
        if existingSignIn.waitForExistence(timeout: 3) {
            existingSignIn.tap()
        } else {
            element(in: app, identifier: "integrations.addIntegration").tap()
            let hive = app.buttons["Hive"]
            XCTAssertTrue(hive.waitForExistence(timeout: interactionWait))
            hive.tap()
        }

        let phone = app.buttons["integrations.authentication.signInWithPhone"]
        XCTAssertTrue(phone.waitForExistence(timeout: interactionWait))
        phone.tap()

        XCTAssertTrue(element(in: app, identifier: "phoneSignIn").waitForExistence(timeout: interactionWait))
        XCTAssertTrue(element(in: app, identifier: "phoneSignIn.qr").waitForExistence(timeout: 10))
        XCTAssertTrue(element(in: app, identifier: "phoneSignIn.countdown").exists)
        // The raw link is collapsed behind an optional disclosure by default.
        XCTAssertFalse(element(in: app, identifier: "phoneSignIn.url").exists)
        element(in: app, identifier: "phoneSignIn.showLink").tap()
        let url = element(in: app, identifier: "phoneSignIn.url")
        XCTAssertTrue(url.exists)
        XCTAssertTrue(url.label.hasPrefix("http://"))
        XCTAssertTrue(element(in: app, identifier: "phoneSignIn.status").label.contains("Waiting for your phone"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "expires in 5 minutes")).firstMatch.exists)

        app.buttons["phoneSignIn.close"].tap()
        XCTAssertTrue(app.buttons["integrations.authentication.submitCredentials"].waitForExistence(timeout: interactionWait))
        app.buttons["integrations.authentication.cancel"].tap()
    }

    func testSidebarActivityAndIntegrationsOpenInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.activity", destinationIdentifier: "shell.activity")

        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.integrations", destinationIdentifier: "shell.integrations")
        XCTAssertTrue(element(in: app, identifier: "shell.integrations.sampleNotice").exists)
        let ringRow = element(in: app, identifier: "integrations.row.sample.ring")
        XCTAssertTrue(ringRow.waitForExistence(timeout: interactionWait))
        assertMinimumHitTarget(ringRow, "Integration row")
        ringRow.tap()
        XCTAssertTrue(element(in: app, identifier: "integrations.detail.sample.ring").waitForExistence(timeout: interactionWait))
    }

    func testKioskAmbientEngagesAfterIdleAndAnyTouchRestores() throws {
        let app = launchSampleApp(additionalLaunchArguments: ["--kiosk-ambient", "--kiosk-idle-timeout", "4"])
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        // The ambient display must engage after the configured idle window.
        // The wait itself does not touch the panel, so no interaction resets
        // the idle clock meanwhile.
        let ambient = element(in: app, identifier: "kiosk.ambient")
        XCTAssertTrue(ambient.waitForExistence(timeout: 12))
        attachScreenshot(named: "kiosk-ambient-engaged", app: app)

        // Any touch wakes the panel. That waking touch is consumed by the
        // overlay on purpose — it is a wake signal, not a command — so the
        // dashboard interaction test below performs its own fresh tap.
        ambient.tap()
        // Dismissal must be immediate: poll briefly rather than asserting a
        // fixed instant, because the fade-out still renders the element for a
        // few frames after the state flips.
        var dismissed = false
        for _ in 1...10 {
            if !element(in: app, identifier: "kiosk.ambient").exists {
                dismissed = true
                break
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(dismissed, "the ambient display must dismiss on interaction")
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").exists)
    }

    func testSettingsKeepsDiagnosticsReachable() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        navigateByTapping(in: app, tapIdentifier: "shell.sidebar.fixed.settings", destinationIdentifier: "shell.settings")
        // Ask HOMEos / AI provider settings are no longer part of HOMEos.
        XCTAssertFalse(element(in: app, identifier: "settings.aiProvider").exists)
        XCTAssertFalse(element(in: app, identifier: "settings.aiProvider.sampleNotice").exists)
        let diagnostics = element(in: app, identifier: "settings.diagnostics")
        XCTAssertTrue(diagnostics.waitForExistence(timeout: interactionWait))
        assertMinimumHitTarget(diagnostics, "Settings Diagnostics row")
        diagnostics.tap()
        XCTAssertTrue(element(in: app, identifier: "diagnostics.status").waitForExistence(timeout: interactionWait))
        // Diagnostics is read-only: it must expose no sign-in, sign-out or
        // device command controls.
        XCTAssertTrue(element(in: app, identifier: "diagnostics.readOnlyNotice").exists)
        XCTAssertFalse(element(in: app, identifier: "diagnostics.signIn.tapo").exists)
        XCTAssertFalse(element(in: app, identifier: "diagnostics.signOut.tapo").exists)
        XCTAssertFalse(element(in: app, identifier: "diagnostics.refreshAll").exists)
    }
}
