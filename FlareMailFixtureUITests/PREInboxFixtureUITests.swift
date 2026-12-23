import XCTest

final class PREInboxFixtureUITests: XCTestCase {
    @MainActor func testSyntheticSignInReadsMailAndClearsItOnSignOut() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 10))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Sign in"].tap()

        let message = app.buttons["fixture-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        message.tap()
        let body = app.staticTexts["The book is at the front desk through Sunday."]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        app.buttons["Sign out"].tap()
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        XCTAssertFalse(body.exists)
        XCTAssertFalse(message.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        XCTAssertFalse(message.exists)
    }
}
