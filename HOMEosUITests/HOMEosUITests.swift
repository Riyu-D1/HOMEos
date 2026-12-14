import XCTest

final class HOMEosUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchSampleApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--sample-ui"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        return app
    }

    private func element(in app: XCUIApplication, identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    func testSampleShellDashboardLaunchesWithTruthfulTiles() throws {
        let app = launchSampleApp()

        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))
        XCTAssertTrue(element(in: app, identifier: "shell.sidebar").exists)
        XCTAssertTrue(element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp").waitForExistence(timeout: 5))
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

        XCTAssertGreaterThanOrEqual(sidebar.frame.width, 260)
        XCTAssertLessThanOrEqual(sidebar.frame.width, 280)
        XCTAssertGreaterThanOrEqual(dashboard.frame.width, 748)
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
        element(in: app, identifier: "shell.detail.done").tap()
    }


    func testSidebarActivityAndIntegrationsOpenInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.fixed.activity").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.activity").waitForExistence(timeout: 5))

        element(in: app, identifier: "shell.sidebar.fixed.integrations").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.integrations").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "shell.integrations.row.ring").exists)
    }

    func testSettingsKeepsDiagnosticsReachable() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.fixed.settings").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.settings").waitForExistence(timeout: 5))
        element(in: app, identifier: "settings.diagnostics").tap()
        XCTAssertTrue(element(in: app, identifier: "diagnostics.status").waitForExistence(timeout: 5))
    }
}
