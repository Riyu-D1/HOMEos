import UIKit
import XCTest

/// Focused visual capture harness for the deterministic sample shell.
///
/// These tests intentionally do not duplicate the product assertions in
/// `HOMEosUITests`. They navigate representative states, wait for each scene
/// to become stable, and attach full-screen captures to the result bundle for
/// design review. Attachment names are stable because the capture script
/// exports and compares them by name.
final class HOMEosVisualScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // Appearance is device-wide. Start every pass from the same baseline
        // even when tests are run as one class rather than through the script.
        XCUIDevice.shared.appearance = .light
    }

    override func tearDownWithError() throws {
        // Dark mode must never leak into a later pass or into unrelated local
        // simulator use after a failure. `XCUIDevice.appearance` is available
        // on iOS 15, matching the deployment target.
        XCUIDevice.shared.appearance = .light
    }

    private func launchSampleApp(
        orientation: UIDeviceOrientation = .landscapeLeft,
        darkAppearance: Bool = false,
        contentSizeCategoryName: String? = nil,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        XCUIDevice.shared.appearance = darkAppearance ? .dark : .light

        let app = XCUIApplication()
        // Override only the launch domain so previous Settings choices
        // cannot change the screenshots or be overwritten by this test.
        var launchArguments = ["--sample-ui", "-homeos.wallpaper", darkAppearance ? "alpine" : "coast"]
        launchArguments.append(contentsOf: extraArguments)
        if let contentSizeCategoryName {
            launchArguments.append(contentsOf: [
                "-UIPreferredContentSizeCategoryName",
                contentSizeCategoryName
            ])
        }
        app.launchArguments = launchArguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        requireInterfaceAppearance(dark: darkAppearance)
        return app
    }

    private func element(in app: XCUIApplication, identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    @discardableResult
    private func requireElement(
        in app: XCUIApplication,
        identifier: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let element = element(in: app, identifier: identifier)
        XCTAssertTrue(
            element.waitForExistence(timeout: timeout),
            "Expected element '\(identifier)' to exist",
            file: file,
            line: line
        )
        return element
    }

    /// Geometry is asynchronous while iPadOS rotates the scene, lays out the
    /// split columns, presents sheets and shows the keyboard. XCTest evaluates
    /// `frame` immediately, so captures use a short stability window rather
    /// than accidentally sampling a transition frame. This deliberately small
    /// helper is duplicated from the product UI tests to keep the visual
    /// harness self-contained.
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

    private func waitForInterfaceOrientation(
        in app: XCUIApplication,
        landscape: Bool,
        timeout: TimeInterval = 8,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let frame = app.frame
            let orientationMatches = landscape ? frame.width > frame.height : frame.width < frame.height
            if orientationMatches {
                _ = waitForSettledFrame(of: app, timeout: 3, stabilityWindow: 0.3, file: file, line: line)
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        XCTFail(
            "Interface did not reach the requested \(landscape ? "landscape" : "portrait") orientation; app frame was \(app.frame)",
            file: file,
            line: line
        )
    }

    private func captureScreenshot(
        named name: String,
        afterSettling element: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        _ = waitForSettledFrame(of: element, file: file, line: line)
        // Let non-geometric effects such as sheet dimming, keyboard key fades
        // and navigation emphasis finish before sampling the complete screen.
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Fail closed when the simulator accessibility override did not reach the
    /// test process. Otherwise a normal-transparency or standard-contrast frame
    /// could be exported under a misleading pass name and look like valid
    /// design evidence.
    private func requireCaptureEnvironment(
        increaseContrast expectedIncreaseContrast: Bool,
        reduceTransparency expectedReduceTransparency: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            UIAccessibility.isDarkerSystemColorsEnabled,
            expectedIncreaseContrast,
            "Simulator Increase Contrast state does not match this capture pass",
            file: file,
            line: line
        )
        XCTAssertEqual(
            UIAccessibility.isReduceTransparencyEnabled,
            expectedReduceTransparency,
            "Simulator Reduce Transparency state does not match this capture pass",
            file: file,
            line: line
        )
    }

    /// Dark-labelled passes previously captured light chrome because the
    /// simulator appearance override did not stick. Fail closed instead of
    /// exporting a misleading PNG.
    private func requireInterfaceAppearance(
        dark: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let expected: UIUserInterfaceStyle = dark ? .dark : .light
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if UITraitCollection.current.userInterfaceStyle == expected {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(
            UITraitCollection.current.userInterfaceStyle,
            expected,
            dark ? "Dark capture pass rendered in light appearance" : "Light capture pass rendered in dark appearance",
            file: file,
            line: line
        )
    }

    private func requireScreenshotAppearance(
        dark: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let image = XCUIScreen.main.screenshot().image
        guard let luminance = averageCornerLuminance(of: image) else {
            XCTFail("Could not sample screenshot luminance", file: file, line: line)
            return
        }
        if dark {
            XCTAssertLessThan(
                luminance,
                0.45,
                "Dark capture screenshot is too bright (\(luminance)); appearance likely stayed light",
                file: file,
                line: line
            )
        } else {
            XCTAssertGreaterThan(
                luminance,
                0.45,
                "Light capture screenshot is too dark (\(luminance)); appearance likely stayed dark",
                file: file,
                line: line
            )
        }
    }

    private func averageCornerLuminance(of image: UIImage) -> CGFloat? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 8, height > 8 else { return nil }
        let sample = 12
        let rect = CGRect(x: width - sample - 4, y: 4, width: sample, height: sample)
        guard let cropped = cgImage.cropping(to: rect) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let red = CGFloat(pixel[0]) / 255
        let green = CGFloat(pixel[1]) / 255
        let blue = CGFloat(pixel[2]) / 255
        return (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
    }

    /// Start safely inside the detail column in either orientation. Coordinates
    /// are relative to the dashboard scroll view rather than the whole screen:
    /// at very large portrait text sizes the Ask bar can legitimately occupy
    /// the lower screen area where an app-relative drag would start. A modest
    /// controlled drag avoids the large-fling overshoot that can move a very
    /// tall accessibility tile straight past the viewport.
    private func dragDashboardUp(on dashboard: XCUIElement) {
        let start = dashboard.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.72))
        let end = dashboard.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.38))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// Lazy dashboard rows are not necessarily instantiated when a very large
    /// content size pushes them below the fold. Reveal a row with bounded,
    /// deliberate upward scrolls. Do not inspect the row's frame while it is
    /// absent: SwiftUI can drop the lazy accessibility node between existence
    /// resolution and frame evaluation, which XCTest reports as a snapshot
    /// failure rather than a plain false value.
    private func revealElement(
        in app: XCUIApplication,
        identifier: String,
        requireReviewableCenter: Bool = false,
        maximumDrags: Int = 14,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let rowElement = element(in: app, identifier: identifier)
        let dashboard = element(in: app, identifier: "shell.dashboard")
        if rowElement.waitForExistence(timeout: 1), isRevealVisible(
            rowElement,
            in: dashboard,
            requireReviewableCenter: requireReviewableCenter,
            file: file,
            line: line
        ) {
            return rowElement
        }
        for _ in 0..<maximumDrags {
            dragDashboardUp(on: dashboard)
            RunLoop.current.run(until: Date().addingTimeInterval(0.65))
            if rowElement.waitForExistence(timeout: 0.5), isRevealVisible(
                rowElement,
                in: dashboard,
                requireReviewableCenter: requireReviewableCenter,
                file: file,
                line: line
            ) {
                return rowElement
            }
        }
        XCTFail("Could not reveal '\(identifier)' after \(maximumDrags) controlled scrolls", file: file, line: line)
        return rowElement
    }

    private func isRevealVisible(
        _ element: XCUIElement,
        in container: XCUIElement,
        requireReviewableCenter: Bool,
        file: StaticString,
        line: UInt
    ) -> Bool {
        guard requireReviewableCenter else { return element.isHittable }
        guard element.exists, container.exists else { return false }
        let elementFrame = waitForSettledFrame(of: element, timeout: 3, file: file, line: line)
        guard !elementFrame.isEmpty else { return false }
        let containerFrame = container.frame
        let center = CGPoint(x: elementFrame.midX, y: elementFrame.midY)
        return center.x >= containerFrame.minX + 8
            && center.x <= containerFrame.maxX - 8
            && center.y >= containerFrame.minY + 8
            && center.y <= containerFrame.minY + containerFrame.height * 0.65
    }

    private func tapDetailAffordance(_ element: XCUIElement) {
        if element.isHittable {
            element.tap()
        } else {
            // The 22 pt detail symbol deliberately shares visual space with
            // the tile body while owning a 44×44 hit target. XCTest can report
            // the symbol as non-hittable after a large-text scroll even when
            // its visible target is centered; a coordinate tap is sufficient
            // for this visual-navigation harness. Product hit-region behavior
            // remains covered by the ordinary UI tests.
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func openKitchenDetailAndCapture(
        in app: XCUIApplication,
        screenshotName: String,
        deviceID: String = "sample.tapo:kitchen-lamp",
        dismissAfterCapture: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let detailAffordance = requireElement(
            in: app,
            identifier: "shell.tile.detail.\(deviceID)",
            file: file,
            line: line
        )
        // XCTest occasionally synthesizes a tile-center event without the
        // sibling detail button accepting it, even though the same product hit
        // region is covered deterministically in `HOMEosUITests`. This harness
        // is navigating to a review scene rather than re-testing that hit
        // region, so make the navigation bounded and explicit instead of
        // turning one dropped synthetic event into a missing capture. Sample
        // mode is read-only, so an accidental body hit cannot mutate state.
        let detail = element(in: app, identifier: "shell.detail")
        for _ in 0..<3 {
            tapDetailAffordance(detailAffordance)
            if detail.waitForExistence(timeout: 2) {
                break
            }
        }
        XCTAssertTrue(
            detail.waitForExistence(timeout: 1),
            "Expected element 'shell.detail' to exist after tapping the tile detail affordance",
            file: file,
            line: line
        )
        captureScreenshot(named: screenshotName, afterSettling: detail, file: file, line: line)

        if dismissAfterCapture {
            let done = requireElement(in: app, identifier: "shell.detail.done", file: file, line: line)
            done.tap()
            XCTAssertTrue(detail.waitForNonExistence(timeout: 5), file: file, line: line)
        }
    }

    private func prepareDashboard(
        in app: XCUIApplication,
        landscape: Bool,
        requireKitchenTile: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        waitForInterfaceOrientation(in: app, landscape: landscape, file: file, line: line)
        let dashboard = requireElement(in: app, identifier: "shell.dashboard", timeout: 20, file: file, line: line)
        if requireKitchenTile {
            _ = requireElement(in: app, identifier: "shell.tile.body.sample.tapo:kitchen-lamp", file: file, line: line)
        }
        _ = requireElement(in: app, identifier: "askHome.commandBar", file: file, line: line)
        return dashboard
    }

    private func captureDashboardAndDetailPass(
        named passName: String,
        orientation: UIDeviceOrientation,
        darkAppearance: Bool,
        expectIncreaseContrast: Bool = false,
        expectReduceTransparency: Bool = false,
        captureNewDevice: Bool = false,
        captureHomeReview: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let landscape = orientation == .landscapeLeft || orientation == .landscapeRight
        let app = launchSampleApp(orientation: orientation, darkAppearance: darkAppearance)
        requireCaptureEnvironment(
            increaseContrast: expectIncreaseContrast,
            reduceTransparency: expectReduceTransparency,
            file: file,
            line: line
        )
        let dashboard = prepareDashboard(in: app, landscape: landscape, file: file, line: line)
        captureScreenshot(
            named: "01-\(passName)-dashboard-ask-collapsed",
            afterSettling: dashboard,
            file: file,
            line: line
        )
        requireScreenshotAppearance(dark: darkAppearance, file: file, line: line)
        openKitchenDetailAndCapture(
            in: app,
            screenshotName: "02-\(passName)-device-detail-sheet",
            file: file,
            line: line
        )
        if captureNewDevice {
            captureNewUnsupportedDevice(in: app, passName: passName, index: "03", file: file, line: line)
        }
        if captureHomeReview {
            captureCameraAndSignIn(
                in: app,
                passName: passName,
                orientation: orientation,
                darkAppearance: darkAppearance,
                firstIndex: captureNewDevice ? 4 : 3,
                file: file,
                line: line
            )
        }
    }

    private func captureNewUnsupportedDevice(in app: XCUIApplication, passName: String, index: String, file: StaticString = #filePath, line: UInt = #line) {
        element(in: app, identifier: "shell.sidebar.room.unassigned").tap()
        openKitchenDetailAndCapture(
            in: app,
            screenshotName: "\(index)-\(passName)-new-unsupported-device-detail",
            deviceID: "sample.tapo:legacy-device",
            file: file,
            line: line
        )
    }

    private func captureAccessibilityPass(
        named passName: String,
        orientation: UIDeviceOrientation,
        contentSizeCategoryName: String,
        includeDetail: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let landscape = orientation == .landscapeLeft || orientation == .landscapeRight
        let app = launchSampleApp(
            orientation: orientation,
            contentSizeCategoryName: contentSizeCategoryName
        )
        requireCaptureEnvironment(
            increaseContrast: false,
            reduceTransparency: false,
            file: file,
            line: line
        )
        let dashboard = prepareDashboard(
            in: app,
            landscape: landscape,
            requireKitchenTile: false,
            file: file,
            line: line
        )
        captureScreenshot(
            named: "01-\(passName)-dashboard-initial",
            afterSettling: dashboard,
            file: file,
            line: line
        )

        // The first accessibility viewport can legitimately be consumed by
        // summary cards. Capture that truthfully, then scroll far enough to
        // review the tile grid without assuming the first tile was initially
        // instantiated.
        let kitchenTile = revealElement(
            in: app,
            identifier: "shell.tile.body.sample.tapo:kitchen-lamp",
            file: file,
            line: line
        )
        _ = revealElement(
            in: app,
            identifier: "shell.tile.detail.sample.tapo:kitchen-lamp",
            requireReviewableCenter: true,
            file: file,
            line: line
        )
        captureScreenshot(
            named: "02-\(passName)-tile-grid-scrolled",
            afterSettling: kitchenTile,
            file: file,
            line: line
        )

        if includeDetail {
            openKitchenDetailAndCapture(
                in: app,
                screenshotName: "03-\(passName)-device-detail-sheet",
                dismissAfterCapture: false,
                file: file,
                line: line
            )
        }
    }

    func testCaptureLandscapeLightPass() throws {
        let app = launchSampleApp()
        requireCaptureEnvironment(increaseContrast: false, reduceTransparency: false)
        let dashboard = prepareDashboard(in: app, landscape: true)
        captureScreenshot(named: "01-landscape-light-dashboard-ask-collapsed", afterSettling: dashboard)

        openKitchenDetailAndCapture(
            in: app,
            screenshotName: "02-landscape-light-device-detail-sheet"
        )
        captureNewUnsupportedDevice(in: app, passName: "landscape-light", index: "08")

        element(in: app, identifier: "shell.sidebar.fixed.activity").tap()
        let activity = requireElement(in: app, identifier: "shell.activity")
        captureScreenshot(named: "03-landscape-light-activity", afterSettling: activity)

        element(in: app, identifier: "shell.sidebar.fixed.integrations").tap()
        let integrations = requireElement(in: app, identifier: "shell.integrations")
        _ = requireElement(in: app, identifier: "shell.integrations.sampleNotice")
        captureScreenshot(named: "04-landscape-light-integrations", afterSettling: integrations)

        let ringRow = requireElement(in: app, identifier: "integrations.row.sample.ring")
        ringRow.tap()
        let ringDetail = requireElement(in: app, identifier: "integrations.detail.sample.ring")
        captureScreenshot(named: "05-landscape-light-integration-detail-ring", afterSettling: ringDetail)

        element(in: app, identifier: "shell.sidebar.fixed.activity").tap()
        _ = requireElement(in: app, identifier: "shell.activity")
        element(in: app, identifier: "shell.sidebar.fixed.integrations").tap()
        requireElement(in: app, identifier: "integrations.row.sample.tapo").tap()
        let manualIP = requireElement(in: app, identifier: "integrations.tapo.manualIP")
        XCTAssertFalse(manualIP.isEnabled, "Sample mode must not probe any address")
        captureScreenshot(named: "12-landscape-light-tapo-manual-discovery", afterSettling: manualIP)


        element(in: app, identifier: "shell.sidebar.fixed.settings").tap()
        let settings = requireElement(in: app, identifier: "shell.settings")
        let sampleNotice = requireElement(in: app, identifier: "settings.aiProvider.sampleNotice")
        _ = waitForSettledFrame(of: sampleNotice)
        captureScreenshot(named: "06-landscape-light-settings-ai-provider-sample", afterSettling: settings)

        element(in: app, identifier: "shell.sidebar.fixed.dashboard").tap()
        _ = prepareDashboard(in: app, landscape: true)
        let commandBar = requireElement(in: app, identifier: "askHome.commandBar")
        let prompt = app.textViews["Ask HOMEos command"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        _ = waitForSettledFrame(of: keyboard)
        captureScreenshot(named: "07-landscape-light-ask-prompt-software-keyboard", afterSettling: commandBar)
        captureCameraAndSignIn(
            in: app,
            passName: "landscape-light",
            orientation: .landscapeLeft,
            darkAppearance: false,
            firstIndex: 9
        )
    }

    private static func indexText(_ index: Int) -> String {
        index < 10 ? "0\(index)" : "\(index)"
    }

    /// Camera tile, the live-view stage inside its detail sheet, and the
    /// sample sign-in form. Sign-in is a second launch so the keyboard from
    /// the Ask capture cannot cover it, and the preview sends nothing.
    private func captureCameraAndSignIn(
        in app: XCUIApplication,
        passName: String,
        orientation: UIDeviceOrientation,
        darkAppearance: Bool,
        firstIndex: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let landscape = orientation == .landscapeLeft || orientation == .landscapeRight
        element(in: app, identifier: "shell.sidebar.fixed.dashboard").tap()
        _ = prepareDashboard(in: app, landscape: landscape, file: file, line: line)
        element(in: app, identifier: "shell.sidebar.room.sample.room.outside").tap()
        let cameraTile = revealElement(
            in: app,
            identifier: "shell.tile.body.sample.ring:front-doorbell",
            file: file,
            line: line
        )
        captureScreenshot(
            named: "\(Self.indexText(firstIndex))-\(passName)-camera-tile",
            afterSettling: cameraTile,
            file: file,
            line: line
        )
        openKitchenDetailAndCapture(
            in: app,
            screenshotName: "\(Self.indexText(firstIndex + 1))-\(passName)-camera-live-view",
            deviceID: "sample.ring:front-doorbell",
            file: file,
            line: line
        )

        app.terminate()
        let signIn = launchSampleApp(
            orientation: orientation,
            darkAppearance: darkAppearance,
            extraArguments: ["--sample-sign-in-preview"]
        )
        let form = requireElement(in: signIn, identifier: "integrations.authentication.username", timeout: 20, file: file, line: line)
        captureScreenshot(
            named: "\(Self.indexText(firstIndex + 2))-\(passName)-sign-in",
            afterSettling: form,
            file: file,
            line: line
        )
    }

    func testCaptureLandscapeDarkPass() throws {
        captureDashboardAndDetailPass(
            named: "landscape-dark",
            orientation: .landscapeLeft,
            darkAppearance: true,
            captureHomeReview: true
        )
    }

    func testCapturePortraitLightPass() throws {
        captureDashboardAndDetailPass(
            named: "portrait-light",
            orientation: .portrait,
            darkAppearance: false,
            captureNewDevice: true,
            captureHomeReview: true
        )
    }

    func testCapturePortraitDarkPass() throws {
        captureDashboardAndDetailPass(
            named: "portrait-dark",
            orientation: .portrait,
            darkAppearance: true,
            captureHomeReview: true
        )
    }

    func testCaptureLandscapeContrastLightPass() throws {
        captureDashboardAndDetailPass(
            named: "landscape-contrast-light",
            orientation: .landscapeLeft,
            darkAppearance: false,
            expectIncreaseContrast: true
        )
    }

    func testCaptureLandscapeContrastDarkPass() throws {
        captureDashboardAndDetailPass(
            named: "landscape-contrast-dark",
            orientation: .landscapeLeft,
            darkAppearance: true,
            expectIncreaseContrast: true
        )
    }

    func testCaptureLandscapeTransparencyLightPass() throws {
        captureDashboardAndDetailPass(
            named: "landscape-transparency-light",
            orientation: .landscapeLeft,
            darkAppearance: false,
            expectReduceTransparency: true
        )
    }

    func testCaptureLandscapeTransparencyDarkPass() throws {
        captureDashboardAndDetailPass(
            named: "landscape-transparency-dark",
            orientation: .landscapeLeft,
            darkAppearance: true,
            expectReduceTransparency: true
        )
    }

    func testCaptureLandscapeContrastTransparencyLightPass() throws {
        captureDashboardAndDetailPass(
            named: "landscape-contrast-transparency-light",
            orientation: .landscapeLeft,
            darkAppearance: false,
            expectIncreaseContrast: true,
            expectReduceTransparency: true
        )
    }

    func testCaptureLandscapeContrastTransparencyDarkPass() throws {
        captureDashboardAndDetailPass(
            named: "landscape-contrast-transparency-dark",
            orientation: .landscapeLeft,
            darkAppearance: true,
            expectIncreaseContrast: true,
            expectReduceTransparency: true
        )
    }

    func testCaptureLandscapeAccessibilityAX1Pass() throws {
        captureAccessibilityPass(
            named: "landscape-accessibility-ax1",
            orientation: .landscapeLeft,
            contentSizeCategoryName: "UICTContentSizeCategoryAccessibilityM",
            includeDetail: false
        )
    }

    func testCaptureLandscapeAccessibilityAX3Pass() throws {
        captureAccessibilityPass(
            named: "landscape-accessibility-ax3",
            orientation: .landscapeLeft,
            contentSizeCategoryName: "UICTContentSizeCategoryAccessibilityXL",
            includeDetail: true
        )
    }

    func testCaptureLandscapeAccessibilityAX5Pass() throws {
        captureAccessibilityPass(
            named: "landscape-accessibility-ax5",
            orientation: .landscapeLeft,
            contentSizeCategoryName: "UICTContentSizeCategoryAccessibilityXXXL",
            includeDetail: false
        )
    }

    func testCapturePortraitAccessibilityAX5Pass() throws {
        captureAccessibilityPass(
            named: "portrait-accessibility-ax5",
            orientation: .portrait,
            contentSizeCategoryName: "UICTContentSizeCategoryAccessibilityXXXL",
            includeDetail: false
        )
    }
}
