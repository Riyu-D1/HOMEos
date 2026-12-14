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
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard.sampleNotice").exists)
        XCTAssertTrue(element(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp").waitForExistence(timeout: 5))
    }

    func testSidebarFavouritesAndDeviceDetailOpenInSampleMode() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.favourites").tap()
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

        element(in: app, identifier: "shell.sidebar.activity").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.activity").waitForExistence(timeout: 5))

        element(in: app, identifier: "shell.sidebar.integrations").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.integrations").waitForExistence(timeout: 5))
        XCTAssertTrue(element(in: app, identifier: "shell.integrations.row.ring").exists)
    }

    func testSettingsKeepsDiagnosticsReachable() throws {
        let app = launchSampleApp()
        XCTAssertTrue(element(in: app, identifier: "shell.dashboard").waitForExistence(timeout: 20))

        element(in: app, identifier: "shell.sidebar.settings").tap()
        XCTAssertTrue(element(in: app, identifier: "shell.settings").waitForExistence(timeout: 5))
        element(in: app, identifier: "settings.diagnostics").tap()
        XCTAssertTrue(element(in: app, identifier: "diagnostics.status").waitForExistence(timeout: 5))
    }
}
