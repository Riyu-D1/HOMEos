import XCTest

final class HOMEosUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testDiagnosticsScreenLaunches() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        let status = app.staticTexts["diagnostics.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
    }
}
