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

    private func element(in app: XCUIApplication, identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Geometry is asynchronous while iPadOS rotates the scene, lays out the
    /// split columns and measures the Ask editor. XCTest evaluates `frame`
    /// immediately, so exact-layout assertions use a short stability window
    /// rather than accidentally measuring a rotation/layout transition.
    private func waitForSettledFrame(
        of element: XCUIElement,
        timeout: TimeInterval = 5,
        stabilityWindow: TimeInterval = 0.5,
        tolerance: CGFloat = 0.5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> CGRect {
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
        XCTFail("Geometry did not settle; last frame was \(measuredFrame)", file: file, line: line)
        return measuredFrame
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
        XCTAssertTrue(element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "askHome.commandBar").waitForExistence(timeout: 5))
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
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))

        let sidebarFrame = waitForSettledFrame(of: sidebar)
        let tile = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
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
        XCTAssertTrue(element(in: app, identifier: "askHome.commandBar").waitForExistence(timeout: 5))
        XCTAssertLessThan(app.frame.width, app.frame.height, "The secondary portrait test must actually launch in portrait")

        let tile = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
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
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        let summaryFrame = waitForSettledFrame(of: summary)
        XCTAssertGreaterThanOrEqual(summaryFrame.minX, 0)
        XCTAssertLessThanOrEqual(summaryFrame.maxX, app.frame.width)

        let commandBar = element(in: app, identifier: "askHome.commandBar")
        XCTAssertTrue(commandBar.waitForExistence(timeout: 5))
        let commandBarFrame = waitForSettledFrame(of: commandBar)
        XCTAssertGreaterThanOrEqual(commandBarFrame.minX, 0)
        XCTAssertLessThanOrEqual(commandBarFrame.maxX, app.frame.width)

        element(in: app, identifier: "shell.sidebar.fixed.favourites").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.favourites").waitForExistence(timeout: 5))
        let tile = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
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

    func testSidebarFavouritesAndDeviceDetailOpenInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.fixed.favourites").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.favourites").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp").waitForExistence(timeout: 5))

        let detailAffordance = element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp")
        XCTAssertTrue(detailAffordance.waitForExistence(timeout: 5))
        assertMinimumHitTarget(detailAffordance, "Tile detail affordance")
        detailAffordance.tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Kitchen Lamp"].exists)
        XCTAssertTrue(app.staticTexts["Favourites are stored only in this app on this iPad. They do not sync to other devices."].exists)
        XCTAssertTrue(app.staticTexts["Sample device data is read-only in this shell build."].exists)

        let turnOff = app.buttons["Kitchen Lamp, turn off"]
        XCTAssertTrue(turnOff.waitForExistence(timeout: 5))
        assertMinimumHitTarget(turnOff, "Device power control")
        turnOff.tap()
        XCTAssertTrue(app.staticTexts["Sample data is read-only"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No device command or favourite change was made")).firstMatch.exists)
        app.buttons["OK"].tap()
        let done = element(in: app, identifier: "shell.detail.done")
        XCTAssertTrue(done.waitForExistence(timeout: 5))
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

    func testSidebarActivityAndIntegrationsOpenInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.fixed.activity").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.activity").waitForExistence(timeout: 5))

        element(in: app, identifier: "shell.sidebar.fixed.integrations").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.integrations").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "shell.integrations.sampleNotice").exists)
        let ringRow = element(in: app, identifier: "integrations.row.sample.ring")
        XCTAssertTrue(ringRow.waitForExistence(timeout: 5))
        assertMinimumHitTarget(ringRow, "Integration row")
        ringRow.tap()
        XCTAssertTrue(element(in: app, identifier: "integrations.detail.sample.ring").waitForExistence(timeout: 5))
    }

    func testAskHomeCommandBarReportsReadOnlySampleTruthfully() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))
        let commandBar = element(in: app, identifier: "askHome.commandBar")
        XCTAssertTrue(commandBar.waitForExistence(timeout: 5))
        let commandBarFrame = waitForSettledFrame(of: commandBar)
        XCTAssertLessThanOrEqual(commandBarFrame.height, 96, "The collapsed Ask bar must remain compact in landscape")

        let prompt = app.textViews["Ask HOMEos command"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        let promptFrame = waitForSettledFrame(of: prompt)
        XCTAssertGreaterThanOrEqual(promptFrame.width, 300, "The prompt must have a real visible width in compact landscape")
        XCTAssertGreaterThanOrEqual(promptFrame.height, ShellUITestMetrics.minimumHitTarget)
        prompt.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let clearanceDeadline = Date().addingTimeInterval(5)
        var keyboardTop = app.keyboards.firstMatch.frame.minY
        var commandBarBottom = commandBar.frame.maxY
        repeat {
            keyboardTop = app.keyboards.firstMatch.frame.minY
            commandBarBottom = commandBar.frame.maxY
            if commandBarBottom <= keyboardTop + 2 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < clearanceDeadline
        XCTAssertLessThanOrEqual(commandBarBottom, keyboardTop + 2, "Keyboard avoidance must keep the compact bar above the software keyboard")
        prompt.typeText("Turn off Kitchen Lamp")

        let send = app.buttons["Send one-shot command"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        assertMinimumHitTarget(send, "Ask Send button")
        XCTAssertGreaterThanOrEqual(send.frame.minX, 0)
        XCTAssertGreaterThanOrEqual(send.frame.minY, 0)
        XCTAssertLessThanOrEqual(send.frame.maxX, app.frame.width)
        XCTAssertLessThanOrEqual(send.frame.maxY, app.frame.height)
        send.tap()

        XCTAssertTrue(app.staticTexts["Sample UI is read-only"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No AI provider was contacted and no device command was sent")).firstMatch.exists)
        let dismissError = app.buttons["Dismiss error"]
        XCTAssertTrue(dismissError.waitForExistence(timeout: 5))
        assertMinimumHitTarget(dismissError, "Ask Dismiss error button")
    }

    func testSettingsKeepsDiagnosticsReachable() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.fixed.settings").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.settings").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "settings.aiProvider.sampleNotice").exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "AI provider settings are unavailable in sample UI mode")).firstMatch.exists)
        XCTAssertFalse(element(in: app, identifier: "settings.aiProvider").exists)
        let diagnostics = element(in: app, identifier: "settings.diagnostics")
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 5))
        assertMinimumHitTarget(diagnostics, "Settings Diagnostics row")
        diagnostics.tap()
        XCTAssertTrue(element(in: app, identifier: "diagnostics.status").waitForExistence(timeout: 5))
    }
}
