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

    /// Once the TV is paired (it is in demo mode), the Android TV page's volume keys go to the TV's own remote and the
    /// rocker shows the level the TV reports.
    func testAndroidTvVolumeGoesToTheTvsOwnRemote() {
        launch("TV")
        let up = app.buttons["key-Volume up"]
        XCTAssertTrue(up.waitForExistence(timeout: 15), "the remote did not appear:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["VOL 18"].exists, "the level the TV's own remote reported")
        up.tap()
        expectPressed("KEY_VOLUMEUP")
        XCTAssertTrue(app.staticTexts["VOL 19"].exists)
    }

    /// The key at the bottom switches straight between the Android TV page and the TV page, both ways.
    func testTheSwitchKeyGoesBetweenTheTwoTvPages() {
        launch("TV")
        let toTv = app.buttons["switch-tv"]
        XCTAssertTrue(toTv.waitForExistence(timeout: 15), "the remote did not appear:\n\(app.debugDescription)")
        XCTAssertEqual(toTv.label, "Switch to the TV page")
        toTv.tap()
        let toAndroidTv = app.buttons["switch-android-tv"]
        XCTAssertTrue(toAndroidTv.waitForExistence(timeout: 5), "the TV page did not open")
        XCTAssertTrue(app.buttons["tv-KEY_INPUT"].exists)
        XCTAssertEqual(toAndroidTv.label, "Switch to the Android TV page")
        toAndroidTv.tap()
        XCTAssertTrue(app.buttons["switch-tv"].waitForExistence(timeout: 5), "the Android TV page did not open again")
        XCTAssertTrue(app.buttons["key-Play or pause"].exists)
        XCTAssertEqual(pressed, "", "switching pages sends nothing")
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

    /// The TV page (the Hisense TV over its own protocol; a made-up TV in demo mode): a tap sends the key once.
    func testTheTvPageSendsItsKeys() {
        launch("TV_IR")
        let ok = app.buttons["tv-KEY_OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 15), "the TV page did not appear:\n\(app.debugDescription)")
        app.buttons["tv-KEY_UP"].tap()
        ok.tap()
        app.buttons["tv-KEY_HOME"].tap()
        app.buttons["tv-KEY_INPUT"].tap()
        expectPressed("KEY_UP,KEY_OK,KEY_HOME,KEY_INPUT")
    }

    /// Volume, mute and power show what the TV reports back, not what was pressed.
    func testTheTvPageShowsWhatTheTvReports() {
        launch("TV_IR")
        let up = app.buttons["tv-KEY_VOLUMEUP"]
        XCTAssertTrue(up.waitForExistence(timeout: 15), "the TV page did not appear:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["VOL 18"].exists, "the level the TV reported")
        up.tap()
        XCTAssertTrue(app.staticTexts["VOL 19"].waitForExistence(timeout: 3), "one tap is one step")
        let mute = app.buttons["tv-KEY_MUTE"]
        XCTAssertEqual(mute.label, "Mute, off")
        mute.tap()
        XCTAssertTrue(app.staticTexts["MUTED"].waitForExistence(timeout: 3))
        XCTAssertEqual(mute.label, "Mute, on")
        let power = app.buttons["tv-KEY_POWER"]
        XCTAssertEqual(power.label, "Power, on")
        power.tap()
        expectation(for: NSPredicate(format: "label == 'Power, standby'"), evaluatedWith: power)
        waitForExpectations(timeout: 3)
        app.buttons["tv-wake"].tap()
        expectPressed("KEY_VOLUMEUP,KEY_MUTE,KEY_POWER,wake")
    }

    /// Swiping from the pad shows the TV's inputs under their names; a tap switches, and the TV's report lights it.
    func testSwipingToTheInputsAndPickingOne() {
        launch("TV_IR")
        let ok = app.buttons["tv-KEY_OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 15))
        let start = ok.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: -260, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        let box = app.buttons["tv-source-HDMI2"]
        XCTAssertTrue(box.waitForExistence(timeout: 5), "the inputs are shown after the swipe")
        XCTAssertEqual(pressed, "", "swiping from OK must not press OK")
        XCTAssertEqual(app.buttons["tv-source-HDMI1"].label, "Switch to Console (HDMI1), in use")
        XCTAssertEqual(box.label, "Switch to Streaming box (HDMI2)")
        box.tap()
        expectation(for: NSPredicate(format: "label == 'Switch to Streaming box (HDMI2), in use'"), evaluatedWith: box)
        waitForExpectations(timeout: 3)
        expectPressed("source:HDMI2")
        XCTAssertEqual(app.buttons["tv-source-HDMI1"].label, "Switch to Console (HDMI1)")
    }

    /// Pairing asks for the PIN on the TV page; Cancel returns to the remote (the demo's TV stays paired).
    func testTheTvPairingScreenAsksForThePinAndCanBeCancelled() {
        launch("TV_IR", extra: ["-demoHisense", "pairing"])
        let pin = app.textFields["tv-pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 15), "the pairing screen did not appear:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Enter the PIN shown on the TV."].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["tv-KEY_OK"].waitForExistence(timeout: 5), "cancel returns to the remote")
    }

    func testAnActionRunsItsStepsInOrder() {
        launch("PAGE")
        let action = app.buttons["action-All on"]
        XCTAssertTrue(action.waitForExistence(timeout: 15), "the custom page did not appear:\n\(app.debugDescription)")
        action.tap()
        // Stick on; TV on (the made-up TV reports it is on already: nothing is sent, and no Wake-on-LAN); 1 s wait;
        // then the amp's power key.
        expectPressed("stick_on,Amp Power", timeout: 6)
    }

    /// An action's TV steps go over the TV's own protocol and check its state first: on is nothing while it is on,
    /// then the input by its id, a key, and off as one power press.
    func testAnActionsTvStepsGoToTheTv() {
        launch("PAGE")
        let action = app.buttons["action-Streaming"]
        XCTAssertTrue(action.waitForExistence(timeout: 15), "the custom page did not appear:\n\(app.debugDescription)")
        action.tap()
        expectPressed("source:HDMI2,KEY_MUTE,KEY_POWER", timeout: 6)
    }

    /// The step editor offers the TV's steps; "TV input…" lists the inputs under the names set on the TV.
    func testTheStepEditorListsTheTvsInputs() {
        launch("PAGE", extra: ["-demoEdit", "YES"])
        let add = app.buttons["add-block"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "the page editor did not appear:\n\(app.debugDescription)")
        add.tap()
        let action = app.buttons["Action · one key, your own steps"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
        let step = app.buttons["+ Step"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        step.tap()
        XCTAssertTrue(app.buttons["TV off"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["TV mute (toggle)"].exists)
        app.buttons["TV input…"].tap()
        let box = app.buttons["Streaming box"]
        XCTAssertTrue(box.waitForExistence(timeout: 5), "the TV's inputs by name")
        box.tap()
        XCTAssertTrue(app.staticTexts["1. TV input Streaming box"].waitForExistence(timeout: 5))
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
