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

#if !FLAREMAIL_SELF_HOSTED && !FLAREMAIL_SELF_HOSTED_UI_TEST && !FLAREMAIL_INTERNAL_FIXTURE
/// Run against the ordinary product without an xcconfig override.
final class OfflineReleaseUITests: XCTestCase {
    @MainActor func testChineseDemoUsesSharedMailboxAndOfflineTable() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let mailbox = app.buttons["邮箱"]
        XCTAssertTrue(mailbox.waitForExistence(timeout: 10))
        mailbox.tap()
        let demo = app.buttons["体验只读演示"]
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        demo.tap()
        let end = app.buttons["结束演示会话"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        end.tap()
        XCTAssertTrue(app.staticTexts["演示会话已结束"].waitForExistence(timeout: 5))
    }

    @MainActor func testOrdinaryReaderRetainsItsBundledSession() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let menu = app.buttons["Mailbox"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["HTTPS service address"].exists)
        XCTAssertFalse(app.textFields["Username"].exists)
        menu.tap()
        let demo = app.buttons["Try read-only demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        demo.tap()
        let end = app.buttons["End demo session"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        let message = app.buttons["Your library hold is ready"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        let text = app.staticTexts["The book is at the front desk through Sunday."]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        end.tap()
        XCTAssertTrue(app.staticTexts["Demo session ended"].waitForExistence(timeout: 5))
        XCTAssertFalse(text.exists)
    }
}
#endif
