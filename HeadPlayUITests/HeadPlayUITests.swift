import XCTest

/// Runs in the simulator on scripted motion. Proves the interface works, not the sensor.
final class HeadPlayUITests: XCTestCase {
    @MainActor
    private func launch(onboarded: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Gestures are off until onboarding ends, so the two settings go together.
        let state = onboarded ? "YES" : "NO"
        app.launchArguments = ["-simulateMotion", "YES", "-hasOnboarded", state, "-isOn", state]
        app.launch()
        return app
    }

    @MainActor
    func testOnboardingReachesHome() {
        let app = launch(onboarded: false)
        app.buttons["Get started"].tap()
        app.buttons["Check head movement"].tap()
        app.buttons["Continue"].tap()
        let skip = app.buttons["Skip for now"]
        if skip.waitForExistence(timeout: 2) { skip.tap() } else { app.buttons["Continue"].tap() }
        XCTAssertTrue(app.buttons["Turn on gestures"].waitForExistence(timeout: 2))
    }

    @MainActor
    func testHomeShowsSimulationNoticeAndRecognizesANod() {
        let app = launch(onboarded: true)
        XCTAssertTrue(app.staticTexts["Simulated motion, not headphones"].waitForExistence(timeout: 5))
        let last = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Last: nod'")).firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 12))
    }

    @MainActor
    func testEveryScreenOpens() {
        let app = launch(onboarded: true)
        for (row, title) in [("Headphones", "Headphones"), ("Head movement", "Calibration"), ("Spotify", "Spotify")] {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 3), title)
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.buttons["Diagnostics"].tap()
        XCTAssertTrue(app.navigationBars["Diagnostics"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testSurvivesBackgrounding() {
        let app = launch(onboarded: true)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.switches["gesturesToggle"].waitForExistence(timeout: 5))
    }
}
