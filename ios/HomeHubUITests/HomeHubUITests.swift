import XCTest

/// Drives the real app on the simulator in demo mode (made-up devices, no network): what taps, holds and swipes send.
final class HomeHubUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func launch(_ section: String = "MENU", style: String = "glass", extra: [String] = []) {
        app.launchArguments = ["-demo", "YES", "-demoStyle", style, "-demoSection", section] + extra
        app.launch()
    }

    /// The keys the demo mode recorded, comma separated ("" when none).
    private var pressed: String { app.staticTexts["demo-keys"].label }

    /// Waits until the recorded keys equal `expected`, then a little longer: a key sent twice must show up as twice.
    private func expectPressed(_ expected: String, _ message: String = "", timeout: TimeInterval = 3, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout)
        while pressed != expected && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(pressed, expected, message, line: line)
    }

    func testMenuOpensTheAmplifierAndBackReturns() {
        launch()
        let amp = app.buttons["menu-Amplifier"]
        XCTAssertTrue(amp.waitForExistence(timeout: 15), "the menu did not appear:\n\(app.debugDescription)")
        amp.tap()
        XCTAssertTrue(app.buttons["ir-Amp Volume Up"].waitForExistence(timeout: 5), "the amplifier page did not open")
        app.buttons["back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["menu-Amplifier"].waitForExistence(timeout: 5), "back did not return to the menu")
    }

    func testAnIrKeySendsItsBridgeButtonOnce() {
        launch("AMP")
        let up = app.buttons["ir-Amp Volume Up"]
        XCTAssertTrue(up.waitForExistence(timeout: 15))
        up.tap()
        expectPressed("Amp Volume Up")
    }

    func testHdmiKeys() {
        launch("HDMI", style: "crt")
        let two = app.buttons["ir-HDMI 2"]
        XCTAssertTrue(two.waitForExistence(timeout: 15))
        two.tap()
        app.buttons["ir-HDMI Next"].tap()
        expectPressed("HDMI 2,HDMI Next")
    }

    func testAndroidTvTapSendsTheKeyOnce() {
        launch("TV")
        let ok = app.buttons["key-OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 15), "the remote did not appear:\n\(app.debugDescription)")
        app.buttons["key-Up"].tap()
        expectPressed("19")
    }

    func testSwipingFromAKeyOnTheRemoteSendsNothing() {
        launch("TV")
        let ok = app.buttons["key-OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 15))
        let start = ok.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: -260, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.buttons["key-Digit 5"].waitForExistence(timeout: 5), "the number pad page is shown after the swipe")
        XCTAssertEqual(pressed, "", "swiping from OK must not press OK")
    }

    func testAnActionRunsItsStepsInOrder() {
        launch("PAGE")
        let action = app.buttons["action-All on"]
        XCTAssertTrue(action.waitForExistence(timeout: 15), "the custom page did not appear:\n\(app.debugDescription)")
        action.tap()
        // Stick on, Wake-on-LAN, 1 s wait, then the amp's power key.
        expectPressed("stick_on,wake,Amp Power", timeout: 6)
    }

    func testBackLeavesSettingsPagesOneByOne() {
        launch("SETTINGS")
        let look = app.buttons["nav-Look"]
        XCTAssertTrue(look.waitForExistence(timeout: 15), "Settings did not appear:\n\(app.debugDescription)")
        look.tap()
        XCTAssertTrue(app.buttons["style-Glass"].waitForExistence(timeout: 5))
        app.buttons["back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["nav-Look"].waitForExistence(timeout: 5), "back from a Settings page returns to the overview")
        app.buttons["back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["menu-Amplifier"].waitForExistence(timeout: 5), "back from the overview returns to the menu")
    }

    func testAddingAnActionOpensItsSteps() {
        launch("PAGE", extra: ["-demoEdit", "YES"])
        let add = app.buttons["add-block"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "the page editor did not appear:\n\(app.debugDescription)")
        add.tap()
        let action = app.buttons["Action · one key, your own steps"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
        XCTAssertTrue(app.buttons["+ Step"].waitForExistence(timeout: 5), "a new action opens its steps")
    }

    func testSwitchingAnOutputShowsItsNewState() {
        launch("SWITCHES")
        let strip = app.buttons["switch-LED strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 15), "the switches did not appear:\n\(app.debugDescription)")
        XCTAssertTrue(strip.label.contains(": off"), strip.label)
        strip.tap()
        let on = NSPredicate(format: "label CONTAINS ': on'")
        expectation(for: on, evaluatedWith: strip)
        waitForExpectations(timeout: 3)
    }
}
