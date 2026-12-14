import XCTest


private enum AskHomeUITestMetrics {
    static let minimumHitTarget: CGFloat = 44
}

final class HOMEosUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchSampleApp(orientation: UIDeviceOrientation = .landscapeLeft) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["--sample-ui"]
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
        XCTAssertGreaterThanOrEqual(sidebarFrame.width, 260)
        XCTAssertLessThanOrEqual(sidebarFrame.width, 280)
        let tile = element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp")
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        let tileFrame = waitForSettledFrame(of: tile)
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "The landscape-first geometry test must actually launch in landscape")
        // The dashboard accessibility identifier is deliberately attached
        // to the whole surface and can be reported at scene width by the
        // accessibility hierarchy. Derive the detail surface's leading
        // edge from the first tile instead: tiles always start after the
        // owner-required 20 pt detail margin. Width arithmetic still uses
        // the real measured detail width rather than a device constant.
        let detailLeadingEdge = tileFrame.minX - 20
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

    func testSidebarFavouritesAndDeviceDetailOpenInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.fixed.favourites").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.favourites").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp").waitForExistence(timeout: 5))

        element(in: app, identifier: "shell.tile.detail.sample.tapo:kitchen-lamp").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.detail").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Kitchen Lamp"].exists)
        XCTAssertTrue(app.staticTexts["Favourites are stored only in this app on this iPad. They do not sync to other devices."].exists)
        XCTAssertTrue(app.staticTexts["Sample device data is read-only in this shell build."].exists)

        let turnOff = app.buttons["Kitchen Lamp, turn off"]
        XCTAssertTrue(turnOff.waitForExistence(timeout: 5))
        turnOff.tap()
        XCTAssertTrue(app.staticTexts["Sample data is read-only"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No device command or favourite change was made")).firstMatch.exists)
        app.buttons["OK"].tap()
        element(in: app, identifier: "shell.detail.done").tap()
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
        XCTAssertGreaterThanOrEqual(promptFrame.height, AskHomeUITestMetrics.minimumHitTarget)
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
        XCTAssertGreaterThanOrEqual(send.frame.minX, 0)
        XCTAssertGreaterThanOrEqual(send.frame.minY, 0)
        XCTAssertLessThanOrEqual(send.frame.maxX, app.frame.width)
        XCTAssertLessThanOrEqual(send.frame.maxY, app.frame.height)
        send.tap()

        XCTAssertTrue(app.staticTexts["Sample UI is read-only"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No AI provider was contacted and no device command was sent")).firstMatch.exists)
    }

    func testSettingsKeepsDiagnosticsReachable() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.fixed.settings").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.settings").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "settings.aiProvider.sampleNotice").exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "AI provider settings are unavailable in sample UI mode")).firstMatch.exists)
        XCTAssertFalse(element(in: app, identifier: "settings.aiProvider").exists)
        element(in: app, identifier: "settings.diagnostics").tap()
        XCTAssertTrue(element(in: app, identifier: "diagnostics.status").waitForExistence(timeout: 5))
    }
}
