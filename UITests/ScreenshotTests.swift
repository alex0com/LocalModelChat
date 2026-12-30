import XCTest

/// Takes the README's screenshots (`docs/screenshots/`): a chat with thinking, math, code and a
/// table, the chat settings, the on-device model library and its storage, a chat with Apple's
/// on-device model (a real reply; needs Apple Intelligence on the Mac), the models list and
/// Settings. Run it with `Tools/readme-screenshots.sh`, which starts the mock server (with
/// `--model Qwen3-8B`), installs the app fresh and sets the status bar.
///
/// Skipped unless `TEST_RUNNER_README_SCREENSHOTS=1`; screenshots go to `TEST_RUNNER_SNAPSHOT_DIR`.
@MainActor
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["README_SCREENSHOTS"] == "1", "Set TEST_RUNNER_README_SCREENSHOTS=1 to take the README's screenshots")
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testReadmeScreenshots() throws {
        // A server model: the mock server's scripted answer with thinking, math, code and a table.
        let field = app.textFields["192.168.1.20:8000/v1"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Needs a fresh install: the first launch shows Connect to a Server")
        field.tap()
        field.typeText("127.0.0.1:8080")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.navigationBars["Choose a Model"].waitForExistence(timeout: 20), "The mock server should answer")
        let model = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Qwen3-8B'")).firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 20), "Start the mock server with --model Qwen3-8B")
        model.tap()

        send("How does the Pythagorean theorem work? Show a quick check in Python.")
        // The finished speed line has a duration ("74.8 · 44 tok · 986 ms").
        let finished = app.buttons.matching(NSPredicate(format: "label CONTAINS ' tok · '")).firstMatch
        XCTAssertTrue(finished.waitForExistence(timeout: 60), "The reply should finish")
        dismissKeyboard()
        snapshot("chat")
        app.swipeUp(velocity: .slow)
        app.swipeUp(velocity: .slow)
        sleep(1)
        snapshot("chat-end")

        // The chat settings sheet.
        app.buttons["Chat Settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Model Type'")).firstMatch.waitForExistence(timeout: 5))
        if app.navigationBars["Settings"].exists { app.navigationBars["Settings"].swipeUp() }
        sleep(1)
        snapshot("chat-settings")
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }

        // The on-device model library, and where models are kept.
        goBackToModels()
        let getModels = app.buttons["Get Models…"]
        XCTAssertTrue(getModels.waitForExistence(timeout: 5), "The models list should offer Get Models…")
        getModels.tap()
        XCTAssertTrue(app.navigationBars["On-Device Models"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("model-library")
        let storage = element(labelContaining: "Models Folder")
        for _ in 0..<8 where !storage.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        snapshot("model-storage")

        // Apple's on-device model, when the simulator offers it: a real reply made on the device.
        let apple = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Apple On-Device Model'")).firstMatch
        for _ in 0..<8 where !apple.isHittable { app.collectionViews.firstMatch.swipeDown(velocity: .fast) }
        if apple.isEnabled {
            apple.tap()
            send("Write a haiku about the sea.")
            let finished = app.buttons.matching(NSPredicate(format: "label CONTAINS ' tok · '")).firstMatch
            if finished.waitForExistence(timeout: 120) {
                dismissKeyboard()
                sleep(1)
                snapshot("on-device")
            }
            goBackToModels()
        } else {
            app.navigationBars["On-Device Models"].buttons["Done"].tap()
        }

        // The models: on this iPhone and on the server.
        snapshot("models")

        // Settings.
        app.buttons["Settings"].firstMatch.tap()
        sleep(1)
        snapshot("settings")
    }

    // MARK: Steps

    private func send(_ text: String) {
        let message = app.textViews["Message"].exists ? app.textViews["Message"] : app.textFields["Message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.tap()
        message.typeText(text)
        app.buttons["Send"].tap()
    }

    private func dismissKeyboard() {
        if app.keyboards.firstMatch.exists {
            app.swipeDown(velocity: .fast)
        }
    }

    private func goBackToModels() {
        for _ in 0..<3 where !app.navigationBars["Models"].exists {
            let back = app.navigationBars.buttons["BackButton"].firstMatch
            if back.exists { back.tap() } else { app.navigationBars.buttons.element(boundBy: 0).tap() }
            _ = app.navigationBars["Models"].waitForExistence(timeout: 3)
        }
        XCTAssertTrue(app.navigationBars["Models"].exists, "Back should reach the models list")
    }

    private func element(labelContaining text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func snapshot(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
}
