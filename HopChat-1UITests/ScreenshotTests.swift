//
//  ScreenshotTests.swift
//  HopChat-1UITests
//
//  Not a test of behaviour: it drives the app through the screens shown on
//  the App Store and on hoppin.chat, and saves a screenshot of each. It is
//  skipped unless scripts/capture_screenshots.sh runs it, which starts a
//  development server, sets the simulator's appearance and status bar, and
//  passes (as TEST_RUNNER_ variables):
//
//      HOPPIN_SCREENSHOTS_DIR     where to write the PNGs
//      HOPPIN_SCREENSHOT_SCENE    "store" (App Store set) or "web" (website set)
//      HOPPIN_SCREENSHOT_PHONE    the made-up number to sign in with
//      HOPPIN_TEST_SERVER         the dev server's info file (host, port, key, code)
//
//  The demo content (made-up people, +44 7700 900xxx) comes from DemoContent.
//

import XCTest

final class ScreenshotTests: XCTestCase {

    private var dir: URL!
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCaptureScreenshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["HOPPIN_SCREENSHOTS_DIR"], !out.isEmpty else {
            throw XCTSkip("Run by scripts/capture_screenshots.sh")
        }
        dir = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scene = env["HOPPIN_SCREENSHOT_SCENE"] ?? "store"
        let phone = env["HOPPIN_SCREENSHOT_PHONE"] ?? "+447700900100"
        let server = try ServerInfo(path: env["HOPPIN_TEST_SERVER"] ?? "/tmp/hoppin-test-server.json")

        app = XCUIApplication()
        app.launchArguments += [
            "-UITestResetState", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
            "-hoppin.hasSeenOnboarding", "YES", "-hoppin.hasAcceptedTerms", "YES",
            "-hoppin.appLock.enabled", "NO",
            "-hoppinDemo", "-hoppinDemoScene", scene,
            "-hoppin.appearance.backgroundTheme", scene == "web" ? "aurora" : "plain",
            "-hoppin.appearance.animatedBackground", "NO",
        ]
        app.launchEnvironment["HOPPIN_DEV_SERVER_HOST"] = server.host
        app.launchEnvironment["HOPPIN_DEV_SERVER_PORT"] = String(server.port)
        app.launchEnvironment["HOPPIN_DEV_SERVER_KEY"] = server.serverKey
        app.launchEnvironment["HOPPIN_DEV_ALLOW_PLAINTEXT"] = "1"
        // A notification-permission prompt may appear right after sign-in.
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for title in ["Allow", "Don’t Allow", "Don't Allow", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap(); return true
            }
            return false
        }
        app.launch()

        try signIn(phone: phone, code: server.fixedCode)

        if scene == "web" {
            try captureWebsite()
        } else {
            try captureStore()
        }
    }

    // MARK: Sets

    private func captureStore() throws {
        try openChats(waitingFor: "Maya Thompson")
        shot("1-chats")
        try openChat("Maya Thompson"); shot("2-direct"); back()
        try openChat("Tom Brennan"); shot("3-bluetooth"); back()
        try openChat("Lisbon trip"); shot("4-group"); back()

        try openSettings()
        tap(app.buttons["Privacy & Security"])
        let yourData = app.buttons["Your data on the relay"]
        scrollUntilHittable(yourData)
        tap(yourData)
        XCTAssertTrue(app.staticTexts["What the relay holds"].waitForExistence(timeout: 10))
        settle()
        shot("6-relay-data-top")
        // The App Store shot starts at "What it never sees".
        scroll(app.staticTexts["What it never sees"], toY: 210)
        shot("5-relay-data")
    }

    private func captureWebsite() throws {
        try openChats(waitingFor: "Ana Ribeiro")
        shot("inbox")
        try openChat("Ana Ribeiro"); shot("conversation"); back()
        try openSettings()
        tap(app.buttons["Bluetooth mesh"])
        XCTAssertTrue(app.navigationBars["Bluetooth mesh"].waitForExistence(timeout: 10))
        settle()
        shot("mesh")
    }

    // MARK: Steps

    private func signIn(phone: String, code: String) throws {
        let phoneField = app.textFields["verification.phoneField"]
        guard phoneField.waitForExistence(timeout: 30) else { return }   // already signed in
        phoneField.tap()
        phoneField.typeText(phone)
        tap(app.buttons["verification.submit"])
        let codeField = app.textFields["Six digit verification code"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 30), "the code step should appear")
        codeField.tap()
        codeField.typeText(code)      // six digits confirm on their own
    }

    private func openChats(waitingFor name: String) throws {
        let row = row(named: name)
        app.tap()                     // lets the interruption monitor handle any prompt
        XCTAssertTrue(row.waitForExistence(timeout: 60), "\(name) should be in the chat list")
        settle(2)
    }

    private func openChat(_ name: String) throws {
        tap(row(named: name))
        settle(1.5)
    }

    private func openSettings() throws {
        tap(app.buttons["Settings"])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        settle()
    }

    private func row(named name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", name, "Group, \(name)")).firstMatch
    }

    private func back() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists { back.tap() } else { app.buttons["Back to chats"].tap() }
        settle()
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "missing: \(element)")
        element.tap()
    }

    private func scrollUntilHittable(_ element: XCUIElement) {
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            app.swipeUp(velocity: .slow)
        }
    }

    /// Drags (no fling) so that `element`'s top lands at `y` points.
    private func scroll(_ element: XCUIElement, toY y: CGFloat) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        for _ in 0..<4 {
            let dy = element.frame.minY - y
            guard abs(dy) > 4 else { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = start.withOffset(CGVector(dx: 0, dy: -dy))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
            settle(0.6)
        }
        settle()
    }

    private func settle(_ seconds: TimeInterval = 1) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let url = dir.appendingPathComponent("\(name).png")
        XCTAssertNoThrow(try png.write(to: url))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// The dev server's handshake file, as written by the capture script.
private struct ServerInfo: Decodable {
    let host: String
    let port: Int
    let serverKey: String
    let fixedCode: String

    init(path: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        self = try JSONDecoder().decode(ServerInfo.self, from: data)
    }
}
