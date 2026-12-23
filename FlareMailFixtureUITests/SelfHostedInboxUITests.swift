import XCTest
import UIKit

final class SelfHostedInboxUITests: XCTestCase {
    @MainActor func testOutboundStorageSurvivesColdAppRelaunch() {
        let app = XCUIApplication(bundleIdentifier: "com.knowsky404.flaremail.outboundstorageprobe")
        let probeID = UUID().uuidString
        app.launchArguments = [probeID]
        app.launch()
        XCTAssertTrue(app.staticTexts["Storage probe passed"].waitForExistence(timeout: 8), app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: ", "))
        app.terminate()
        app.launchArguments = ["--verify-storage-probe", probeID]
        app.launch()
        XCTAssertTrue(app.staticTexts["Storage probe passed"].waitForExistence(timeout: 8), app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: ", "))
    }

    @MainActor func testDraftSave401RetainsTextUntilExplicitDiscard() {
        exerciseDraftSave401RetainsTextUntilExplicitDiscard()
    }

    @MainActor func testDraftSave401InIPadLandscape() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires a native iPad")
        let previous = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = previous }
        exerciseDraftSave401RetainsTextUntilExplicitDiscard(expectLandscape: true)
    }

    @MainActor private func exerciseDraftSave401RetainsTextUntilExplicitDiscard(expectLandscape: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if expectLandscape {
            let landscape = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
            wait(for: [landscape], timeout: 8)
            XCTAssertGreaterThan(app.frame.width, app.frame.height)
        }
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://draft-expiry.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        selectWorkspaceTab(app, "Drafts")
        XCTAssertTrue(app.staticTexts["Plain-text drafts"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Draft listing is not available in this version."].exists)
        XCTAssertTrue(app.staticTexts["Enable mailbox changes in Settings to save plain-text drafts."].exists)
        XCTAssertFalse(app.buttons["New plain-text draft"].exists)
        selectWorkspaceTab(app, "Settings")
        XCTAssertTrue(app.staticTexts["Signed in"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, "https://draft-expiry.synthetic.example")
        let enable = app.switches["Allow mailbox changes for this session"]
        XCTAssertTrue(enable.waitForExistence(timeout: 8))
        XCTAssertEqual(enable.value as? String, "0")
        enable.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(app, "Drafts")
        let start = app.buttons["New plain-text draft"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        let subject = app.textFields["Subject"]
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["draft-editor-origin"].label, "https://draft-expiry.synthetic.example")
        let save = app.buttons["Save draft"]
        XCTAssertFalse(save.isEnabled)
        XCTAssertEqual(app.staticTexts["draft-subject-byte-count"].label, "0 / 998 bytes")
        subject.tap()
        subject.typeText("Unsaved subject")
        XCTAssertEqual(app.staticTexts["draft-subject-byte-count"].label, "15 / 998 bytes")
        let body = app.textViews["Draft body"]
        body.tap()
        body.typeText("Unsaved body must remain")
        // A larger writing surface may put the count and Save below the keyboard.
        revealDraftAction(app, save)
        assertDraftByteCount(app, identifier: "draft-body-byte-count", used: 24, limit: 2048)
        XCTAssertTrue(save.isEnabled)
        XCTAssertFalse(app.buttons["Send"].exists)
        attachDraftScreenshot(app, name: "Draft editor before confirmation", origin: "https://draft-expiry.synthetic.example")
        save.tap()
        XCTAssertTrue(app.alerts.buttons["Save to this server"].waitForExistence(timeout: 8))
        app.alerts.buttons["Keep editing"].tap()
        XCTAssertEqual(body.value as? String, "Unsaved body must remain")
        revealDraftAction(app, save)
        save.tap()
        app.alerts.buttons["Save to this server"].tap()
        let retiredSubject = app.staticTexts["retired-draft-subject"]
        XCTAssertTrue(retiredSubject.waitForExistence(timeout: 8))
        XCTAssertEqual(retiredSubject.label, "Unsaved subject")
        XCTAssertEqual(app.staticTexts["retired-draft-body"].label, "Unsaved body must remain")
        XCTAssertTrue(app.buttons["Copy draft text"].exists)
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(app.textViews["Draft body"].exists)
        XCTAssertFalse(app.buttons["Send"].exists)
        revealDraftAction(app, app.buttons["Copy draft text"])
        attachDraftScreenshot(app, name: "Draft retirement and recovery", origin: "https://draft-expiry.synthetic.example")
        app.buttons["Close"].tap()
        app.alerts.buttons["Keep editing"].tap()
        XCTAssertTrue(retiredSubject.exists)
        app.buttons["Close"].tap()
        app.alerts.buttons["Close editor"].tap()
        XCTAssertTrue(app.buttons["Change server or sign out"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["retired-draft-body"].exists)
        XCTAssertFalse(start.exists)
        XCTAssertFalse(workspaceTab(app, "Mail").exists)
        app.buttons["Change server or sign out"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertFalse(retiredSubject.exists)
    }

    @MainActor func testDraftConfirmationsUseChineseTitlesWithoutSubmitting() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let address = app.textFields["HTTPS 服务地址"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://draft-expiry.synthetic.example")
        app.buttons["核对服务器地址"].tap()
        let username = app.textFields["用户名"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["密码"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["连接"].tap()
        selectWorkspaceTab(app, "设置")
        let enable = app.switches["允许在当前会话修改邮箱"]
        XCTAssertTrue(enable.waitForExistence(timeout: 8))
        enable.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(app, "草稿")
        let start = app.buttons["新建纯文本草稿"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        let subject = app.textFields["主题"]
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        subject.tap()
        subject.typeText("Synthetic")
        let done = app.buttons["draft-keyboard-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        done.tap()
        XCTAssertEqual(subject.value as? String, "Synthetic")
        let save = app.buttons["保存草稿"]
        revealDraftAction(app, save)
        save.tap()
        XCTAssertTrue(app.alerts["保存草稿到此服务器？"].waitForExistence(timeout: 8))
        app.alerts.buttons["继续编辑"].tap()
        XCTAssertEqual(subject.value as? String, "Synthetic")
        app.buttons["关闭"].tap()
        XCTAssertTrue(app.alerts["关闭并丢弃未保存的修改？"].waitForExistence(timeout: 8))
        app.alerts.buttons["继续编辑"].tap()
        XCTAssertEqual(subject.value as? String, "Synthetic")
        app.buttons["关闭"].tap()
        app.alerts.buttons["关闭编辑器"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 8))
    }

    @MainActor func testSyntheticTriageUsesAnExplicitInboxRowAndRefreshes() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://127.0.0.1:44444")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let menu = app.buttons["triage-menu-email:demo-inbound"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout: 8))
        let readerMenu = app.navigationBars["Message"].buttons["triage-menu-email:demo-inbound"]
        XCTAssertTrue(readerMenu.waitForExistence(timeout: 8))
        if UIDevice.current.userInterfaceIdiom == .pad && app.frame.width >= 760 {
            let close = app.buttons["close-split-reader"]
            XCTAssertTrue(close.waitForExistence(timeout: 8))
            XCTAssertTrue(close.isHittable)
            XCTAssertTrue(readerMenu.isHittable)
            XCTAssertFalse(close.frame.intersects(readerMenu.frame),
                           "Close and message actions must remain distinct targets")
            XCTAssertGreaterThanOrEqual(close.frame.width, 44)
            XCTAssertGreaterThanOrEqual(close.frame.height, 44)
        }
        readerMenu.tap()
        app.alerts.buttons["Mark test message unread"].tap()
        XCTAssertTrue(app.navigationBars["Mail"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists)
        XCTAssertTrue(app.staticTexts["Test message updated."].waitForExistence(timeout: 8))
        menu.tap()
        XCTAssertTrue(app.alerts.buttons["Mark test message read"].exists)
        app.alerts.buttons["Unstar test message"].tap()
        XCTAssertTrue(app.staticTexts["Test message updated."].waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Message filter,", option: "Starred")
        XCTAssertTrue(app.staticTexts["No messages"].waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Message filter,", option: "All messages")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        menu.tap()
        app.alerts.buttons["Star test message"].tap()
        XCTAssertTrue(app.staticTexts["Test message updated."].waitForExistence(timeout: 8))
        menu.tap()
        app.alerts.buttons["Archive test message"].tap()
        XCTAssertTrue(app.staticTexts["No messages"].waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Mailbox,", option: "Archive")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(menu.exists)
    }

    @MainActor func testChineseSyntheticTriageConfirmationAndScope() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let address = app.textFields["HTTPS 服务地址"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://127.0.0.1:44444")
        app.buttons["核对服务器地址"].tap()
        let username = app.textFields["用户名"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["密码"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["连接"].tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let menu = app.buttons["triage-menu-email:demo-inbound"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let alert = app.alerts["测试邮件操作"]
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        XCTAssertTrue(alert.staticTexts["仅可修改这封合成测试邮件。"].exists)
        XCTAssertTrue(alert.buttons["将测试邮件标为未读"].exists)
        XCTAssertTrue(alert.buttons["归档测试邮件"].exists)
        alert.buttons["取消"].tap()
        XCTAssertTrue(row.exists)
        XCTAssertFalse(app.staticTexts["测试邮件已更新。"].exists)
        menu.tap()
        XCTAssertTrue(alert.buttons["将测试邮件标为未读"].waitForExistence(timeout: 8))
        alert.buttons["将测试邮件标为未读"].tap()
        XCTAssertTrue(app.staticTexts["测试邮件已更新。"].waitForExistence(timeout: 8))
        menu.tap()
        XCTAssertTrue(alert.buttons["将测试邮件标为已读"].waitForExistence(timeout: 8))
        alert.buttons["取消测试邮件星标"].tap()
        XCTAssertTrue(app.staticTexts["测试邮件已更新。"].waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "邮件筛选", option: "已加星标")
        XCTAssertTrue(app.staticTexts["没有邮件"].waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "邮件筛选", option: "全部邮件")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        menu.tap()
        alert.buttons["为测试邮件添加星标"].tap()
        XCTAssertTrue(app.staticTexts["测试邮件已更新。"].waitForExistence(timeout: 8))
        menu.tap()
        alert.buttons["归档测试邮件"].tap()
        XCTAssertTrue(app.staticTexts["没有邮件"].waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "邮箱", option: "归档")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(menu.exists, "Archived row must not expose Inbox-only actions")
    }

    @MainActor func testChineseOfflinePracticeFieldFeedbackIsNotASave() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let address = app.textFields["HTTPS 服务地址"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://first.synthetic.example")
        app.buttons["核对服务器地址"].tap()
        let username = app.textFields["用户名"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["密码"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["连接"].tap()
        selectWorkspaceTab(app, "草稿")
        XCTAssertTrue(app.buttons["练习撰写"].waitForExistence(timeout: 8))
        app.buttons["练习撰写"].tap()
        XCTAssertTrue(app.staticTexts["仅使用合成数据练习，不会保存或发送任何内容。"].waitForExistence(timeout: 8))
        let to = app.textFields["practice-to"]
        XCTAssertTrue(to.waitForExistence(timeout: 8))
        to.tap()
        to.typeText("invalid")
        app.buttons["检查草稿字段"].tap()
        XCTAssertTrue(app.staticTexts["请在收件人中输入有效的纯邮箱地址。"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["发送已确认的邮件"].exists)
        app.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["丢弃草稿"].waitForExistence(timeout: 8))
        app.buttons["丢弃草稿"].tap()
        XCTAssertTrue(app.buttons["练习撰写"].waitForExistence(timeout: 8))
    }

    @MainActor func testSyntheticSaveConflictKeepsTextUntilExplicitReload() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://first.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        selectWorkspaceTab(app, "Drafts")
        let practice = app.buttons["Practice drafting"]
        XCTAssertTrue(practice.waitForExistence(timeout: 10))
        practice.tap()
        let body = app.textFields["Draft body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        body.tap()
        body.typeText("my local note")
        let save = app.buttons["Save test draft"]
        revealDraftAction(app, save)
        assertDraftByteCount(app, identifier: "draft-body-byte-count", used: 13, limit: 2048)
        save.tap()
        XCTAssertTrue(app.staticTexts["Test draft saved in memory."].waitForExistence(timeout: 8))
        body.tap()
        body.typeText(" updated")
        revealDraftAction(app, save)
        save.tap()
        XCTAssertTrue(app.staticTexts["A newer test draft exists. Your text is still here."].waitForExistence(timeout: 8))
        XCTAssertEqual(body.value as? String, "my local note updated")
        XCTAssertFalse(save.isEnabled)
        let reload = app.buttons["Reload newer test draft"]
        revealDraftAction(app, reload)
        app.buttons["Reload newer test draft"].tap()
        XCTAssertTrue(app.alerts.buttons["Keep my text"].waitForExistence(timeout: 8))
        app.alerts.buttons["Keep my text"].tap()
        XCTAssertEqual(body.value as? String, "my local note updated")
        app.buttons["Reload newer test draft"].tap()
        XCTAssertTrue(app.alerts.buttons["Replace with newer text"].waitForExistence(timeout: 8))
        app.alerts.buttons["Replace with newer text"].tap()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Newer content from the disposable fixture"), object: body)
        wait(for: [changed], timeout: 8)
        XCTAssertEqual(app.textFields["Subject"].value as? String, "Newer synthetic subject")
        XCTAssertFalse(app.buttons["Send"].exists)
        save.tap()
        XCTAssertTrue(app.staticTexts["Test draft saved in memory."].waitForExistence(timeout: 8))
    }

    @MainActor func testOfflineAddressReviewDoesNotExposeFixtureOrMailbox() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertFalse(app.textFields["Username"].exists)
        address.tap()
        address.typeText("http://blocked.invalid")
        app.buttons["Review server address"].tap()
        XCTAssertTrue(app.staticTexts["Enter an HTTPS address without a path or query."].exists)
        XCTAssertFalse(app.textFields["Username"].exists)
        if let value = address.value as? String {
            address.tap()
            address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        address.typeText("https://example.invalid")
        app.buttons["Review server address"].tap()
        let reviewed = app.staticTexts["reviewed-server-origin"]
        XCTAssertTrue(reviewed.waitForExistence(timeout: 8))
        XCTAssertEqual(reviewed.label, "https://example.invalid")
        XCTAssertTrue(app.textFields["Username"].exists)
        XCTAssertFalse(app.buttons["Connect"].isEnabled)
        XCTAssertFalse(app.buttons["Practice drafting"].exists)
        XCTAssertFalse(app.buttons["Your library hold is ready"].exists)
        app.buttons["Change server"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertFalse(app.textFields["Username"].exists)
    }

    @MainActor func testConfiguredAddressLoginAndSwitchesWithoutStaleMail() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText("https://first.synthetic.example")
        let username = app.textFields["Username"]
        XCTAssertFalse(username.exists)
        app.buttons["Review server address"].tap()
        XCTAssertTrue(app.staticTexts["reviewed-server-origin"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, "https://first.synthetic.example")
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue((row.value as? String ?? "").contains("Read"))
        XCTAssertTrue((row.value as? String ?? "").contains("Juniper Library"))
        XCTAssertTrue((row.value as? String ?? "").contains("Starred"))
        XCTAssertEqual(app.staticTexts["mailbox-origin"].label, "https://first.synthetic.example")
        keepSyntheticScreenshot(app, name: "Quiet Precision mailbox")
        selectWorkspaceTab(app, "Drafts")
        keepSyntheticScreenshot(app, name: "Quiet Precision drafts")
        app.buttons["Practice drafting"].tap()
        XCTAssertTrue(app.navigationBars["Practice draft"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Nothing is saved or sent."].exists ||
                      app.staticTexts["Practice with synthetic data only. Nothing is saved or sent."].exists)
        XCTAssertFalse(app.buttons["Send"].exists)
        let to = app.textFields["practice-to"]
        to.tap()
        to.typeText("fixture@example.invalid")
        app.buttons["Cancel"].tap()
        app.buttons["Discard draft"].tap()
        XCTAssertTrue(app.buttons["Practice drafting"].waitForExistence(timeout: 8))
        app.buttons["Practice drafting"].tap()
        XCTAssertTrue(to.waitForExistence(timeout: 8))
        XCTAssertNotEqual(to.value as? String, "fixture@example.invalid")
        app.buttons["Cancel"].tap()
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let body = app.staticTexts.matching(identifier: "mail-reader-body").matching(NSPredicate(format: "label == %@", "The book is at the front desk through Sunday.")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["Message"].exists)
        XCTAssertEqual(app.staticTexts["mail-reader-subject"].label, "Your library hold is ready")
        XCTAssertEqual(app.staticTexts["reader-origin"].label, "https://first.synthetic.example")
        XCTAssertTrue(app.staticTexts["mail-reader-sender"].label.contains("desk@juniper.example"))
        XCTAssertTrue(app.descendants(matching: .any)["envelope-recipient"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["library-note.txt"].exists)
        keepSyntheticScreenshot(app, name: "Quiet Precision reader")
        selectWorkspaceTab(app, "Settings")
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, "https://first.synthetic.example")
        keepSyntheticScreenshot(app, name: "Quiet Precision settings")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["library-note.txt"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.exists)
        returnToMail(app)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.buttons["Load more messages"].tap()
        let second = app.buttons["Second test message"]
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue((second.value as? String ?? "").contains("Unread"))
        XCTAssertTrue(row.exists)
        let search = app.textFields["Search this mailbox"]
        search.tap()
        search.typeText("Second test")
        app.buttons["Search"].tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
        wait(for: [removed], timeout: 8)
        XCTAssertTrue(second.exists)
        selectWorkspaceTab(app, "Settings")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertFalse(row.exists)
        XCTAssertEqual(search.value as? String, "Second test")
        app.buttons["Clear search"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.buttons["Unread"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertFalse(row.exists)
        app.buttons["Starred"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        app.buttons["All messages"].tap()
        app.buttons["Archive"].tap()
        let archived = app.buttons["Archived test message"]
        XCTAssertTrue(archived.waitForExistence(timeout: 8))
        XCTAssertFalse(row.exists)
        archived.tap()
        XCTAssertTrue(app.staticTexts.matching(identifier: "mail-reader-body").matching(NSPredicate(format: "label == %@", "This test message is archived.")).firstMatch.waitForExistence(timeout: 8))
        returnToMail(app)
        app.buttons["Sent"].tap()
        let sent = app.buttons["Thanks for holding the book"]
        XCTAssertTrue(sent.waitForExistence(timeout: 8))
        XCTAssertFalse(archived.exists)
        app.buttons["Needs attention"].tap()
        XCTAssertTrue(app.buttons["Delivery needs attention"].waitForExistence(timeout: 8))
        XCTAssertFalse(sent.exists)
        app.buttons["All messages"].tap()
        XCTAssertTrue(sent.waitForExistence(timeout: 8))
        sent.tap()
        XCTAssertTrue(app.staticTexts.matching(identifier: "mail-reader-body").matching(NSPredicate(format: "label == %@", "Thanks. I’ll stop by before Sunday.")).firstMatch.waitForExistence(timeout: 8))
        selectWorkspaceTab(app, "Settings")
        app.buttons["Change server or sign out"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertFalse(workspaceTab(app, "Mail").exists)
        XCTAssertFalse(username.exists)
        XCTAssertFalse(row.exists)
        XCTAssertFalse(second.exists)
        XCTAssertFalse(body.exists)
        XCTAssertFalse(app.descendants(matching: .any)["envelope-recipient"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["library-note.txt"].exists)
        address.tap()
        address.typeText("https://second.synthetic.example")
        XCTAssertFalse(row.exists)
        XCTAssertFalse(body.exists)
        XCTAssertFalse(app.buttons["Connect"].exists)
        app.buttons["Review server address"].tap()
        XCTAssertTrue(app.staticTexts["reviewed-server-origin"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, "https://second.synthetic.example")
        XCTAssertFalse(app.buttons["Connect"].isEnabled)
    }

    @MainActor func testRetiringSessionBlocksRepeatedLogoutAndKeepsOutcome() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://logout-delay.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.buttons["Your library hold is ready"].waitForExistence(timeout: 8))
        selectWorkspaceTab(app, "Settings")
        let logout = app.buttons["Change server or sign out"]
        logout.tap()
        XCTAssertTrue(logout.waitForExistence(timeout: 2))
        XCTAssertFalse(logout.isEnabled, "Retirement remount must not allow duplicate logout")
        XCTAssertTrue(app.staticTexts["Signing out…"].exists)
        XCTAssertFalse(app.buttons["Connect"].exists)
        XCTAssertFalse(workspaceTab(app, "Mail").exists)
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Signed out locally. The server did not confirm logout."].exists)
        XCTAssertFalse(username.exists)
        XCTAssertFalse(password.exists)
        address.tap()
        address.typeText("https://second.synthetic.example")
        app.buttons["Review server address"].tap()
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.buttons["Your library hold is ready"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["mailbox-origin"].label, "https://second.synthetic.example")
    }

    /// Dedicated simulator must use the light system appearance. This
    /// exercises actual rendered pixels, not only the picker's stored label.
    @MainActor func testLocalAppearancePersistsAcrossLoginAndRelaunch() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        assertAppearancePicker(app, selection: "System")
        assertRenderedAppearance(app, dark: false)
        chooseAppearance(app, "Dark")
        assertAppearancePicker(app, selection: "Dark")
        assertRenderedAppearance(app, dark: true)
        app.terminate()
        app.launch()
        assertAppearancePicker(app, selection: "Dark")
        assertRenderedAppearance(app, dark: true)

        connectSyntheticAppearanceFixture(app)
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "The book is at the front desk through Sunday.")
        assertRenderedAppearance(app, dark: true)
        keepSyntheticScreenshot(app, name: "Local appearance dark reader")
        selectWorkspaceTab(app, "Settings")
        assertAppearancePicker(app, selection: "Dark")
        chooseAppearance(app, "Light")
        assertAppearancePicker(app, selection: "Light")
        assertRenderedAppearance(app, dark: false)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "The book is at the front desk through Sunday.")
        assertRenderedAppearance(app, dark: false)
        keepSyntheticScreenshot(app, name: "Local appearance light reader")
        selectWorkspaceTab(app, "Settings")
        app.buttons["Change server or sign out"].tap()
        XCTAssertTrue(app.textFields["HTTPS service address"].waitForExistence(timeout: 10))
        XCTAssertFalse(body.exists)
        assertAppearancePicker(app, selection: "Light")
        app.terminate()
        app.launch()
        assertAppearancePicker(app, selection: "Light")
        assertRenderedAppearance(app, dark: false)
        chooseAppearance(app, "System")
        assertAppearancePicker(app, selection: "System")
        assertRenderedAppearance(app, dark: false)
        #else
        throw XCTSkip("Appearance screenshot verification requires a dedicated simulator.")
        #endif
    }

    /// Dedicated iPad simulator must use the dark system appearance.
    @MainActor func testLocalAppearanceFollowsDarkSystemOnIPad() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        assertAppearancePicker(app, selection: "System")
        assertRenderedAppearance(app, dark: true)
        chooseAppearance(app, "Light")
        assertAppearancePicker(app, selection: "Light")
        assertRenderedAppearance(app, dark: false)
        chooseAppearance(app, "System")
        assertRenderedAppearance(app, dark: true)

        connectSyntheticAppearanceFixture(app)
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        let content = body.label
        XCTAssertEqual(content, "The book is at the front desk through Sunday.")
        assertRenderedAppearance(app, dark: true)
        keepSyntheticScreenshot(app, name: "System dark iPad reader")
        selectWorkspaceTab(app, "Settings")
        chooseAppearance(app, "Light")
        assertRenderedAppearance(app, dark: false)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, content)
        assertRenderedAppearance(app, dark: false)
        keepSyntheticScreenshot(app, name: "Explicit light iPad reader")
        selectWorkspaceTab(app, "Settings")
        chooseAppearance(app, "System")
        assertAppearancePicker(app, selection: "System")
        assertRenderedAppearance(app, dark: true)
        #else
        throw XCTSkip("Appearance screenshot verification requires a dedicated simulator.")
        #endif
    }

    /// Use the ordinary unsigned offline demo build, not a self-hosted
    /// profile. The same local choice is reachable through its native menu.
    @MainActor func testOrdinaryDemoAppearanceMenu() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Mailbox"].firstMatch.waitForExistence(timeout: 8))
        assertRenderedAppearance(app, dark: false)
        chooseOrdinaryAppearance(app, "Dark")
        assertRenderedAppearance(app, dark: true)
        app.terminate()
        app.launch()
        assertRenderedAppearance(app, dark: true)
        chooseOrdinaryAppearance(app, "System")
        assertRenderedAppearance(app, dark: false)
        #else
        throw XCTSkip("Appearance screenshot verification requires a dedicated simulator.")
        #endif
    }

    @MainActor private func chooseOrdinaryAppearance(_ app: XCUIApplication, _ selection: String) {
        app.buttons["Mailbox"].firstMatch.tap()
        let choice = app.buttons[selection].firstMatch
        if !choice.exists {
            let submenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Theme")).firstMatch
            XCTAssertTrue(submenu.waitForExistence(timeout: 8))
            submenu.tap()
        }
        XCTAssertTrue(choice.waitForExistence(timeout: 8))
        choice.tap()
    }

    @MainActor private func connectSyntheticAppearanceFixture(_ app: XCUIApplication) {
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://first.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
    }

    @MainActor private func appearancePicker(_ app: XCUIApplication) -> XCUIElement {
        let picker = app.buttons["appearance-picker"].firstMatch
        if picker.exists { return picker }
        return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Theme,")).firstMatch
    }

    @MainActor private func assertAppearancePicker(_ app: XCUIApplication, selection: String) {
        let picker = appearancePicker(app)
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        let displayed = picker.label + " " + (picker.value as? String ?? "")
        XCTAssertTrue(displayed.contains(selection), "Expected selected appearance: \(selection)")
    }

    @MainActor private func chooseAppearance(_ app: XCUIApplication, _ selection: String) {
        let picker = appearancePicker(app)
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        picker.tap()
        let option = app.buttons[selection].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 8))
        option.tap()
    }

    #if targetEnvironment(simulator)
    @MainActor private func renderedLuminance(_ app: XCUIApplication) -> Double? {
        guard let source = app.screenshot().image.cgImage else { return nil }
        let side = 24
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let success = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard success else { return nil }
        let total = stride(from: 0, to: rgba.count, by: 4).reduce(0.0) { sum, i in
            sum + (Double(rgba[i]) * 0.2126 + Double(rgba[i + 1]) * 0.7152 + Double(rgba[i + 2]) * 0.0722) / 255
        }
        return total / Double(side * side)
    }

    @MainActor private func assertRenderedAppearance(_ app: XCUIApplication, dark: Bool) {
        // Sample the actual rendered screen, dominated by the app's semantic
        // background. Do not infer appearance from a settings string alone.
        var last: Double?
        for _ in 0..<8 {
            last = renderedLuminance(app)
            if let value = last, dark ? value < 0.4 : value > 0.65 { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        XCTFail("Expected \(dark ? "dark" : "light") rendered app; sampled luminance: \(String(describing: last))")
    }
    #endif

    @MainActor func testSetupSettingsAndDraftLandingHonestStates() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertFalse(app.textFields["Username"].exists)
        XCTAssertFalse(app.buttons["Connect"].exists)
        XCTAssertFalse(app.staticTexts["Signed in"].exists)
        XCTAssertTrue(app.staticTexts["Enter the HTTPS address of your own FlareMail server."].exists)
        address.tap()
        address.typeText("https://first.synthetic.example")
        app.buttons["Review server address"].tap()
        let reviewed = app.staticTexts["reviewed-server-origin"]
        XCTAssertTrue(reviewed.waitForExistence(timeout: 8))
        XCTAssertEqual(reviewed.label, "https://first.synthetic.example")
        XCTAssertTrue(app.staticTexts["Address reviewed. This session is not authenticated yet."].exists)
        XCTAssertTrue(app.staticTexts["Only sign in if this is your server."].exists)
        XCTAssertFalse(app.staticTexts["Signed in"].exists)
        XCTAssertFalse(app.buttons["Connect"].isEnabled)
        keepSyntheticLandingScreenshot(app, name: "Reviewed setup, no credentials entered")

        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))

        selectWorkspaceTab(app, "Settings")
        XCTAssertTrue(app.staticTexts["Signed in"].waitForExistence(timeout: 8))
        XCTAssertEqual(reviewed.label, "https://first.synthetic.example")
        XCTAssertFalse(app.staticTexts["Address reviewed. This session is not authenticated yet."].exists)
        XCTAssertTrue(app.buttons["Change server or sign out"].isEnabled)
        XCTAssertTrue(appearancePicker(app).exists)
        XCTAssertTrue(app.staticTexts["Synthetic test connection"].exists)
        XCTAssertFalse(app.switches["Allow mailbox changes for this session"].exists)
        keepSyntheticLandingScreenshot(app, name: "Authenticated synthetic settings")

        selectWorkspaceTab(app, "Drafts")
        XCTAssertTrue(app.staticTexts["Draft practice"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Synthetic draft practice. No real mailbox is modified."].exists)
        XCTAssertTrue(app.buttons["Practice drafting"].isEnabled)
        XCTAssertFalse(app.buttons["New plain-text draft"].exists)
        XCTAssertFalse(app.buttons["Send confirmed message"].exists)
        keepSyntheticLandingScreenshot(app, name: "Synthetic draft landing")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["mailbox-origin"].label, "https://first.synthetic.example")
    }

    @MainActor func testSettingsDoesNotClaimSignedInAfterDelayedReadExpiry() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://read-expiry-delay.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.waitForExistence(timeout: 3))
        selectWorkspaceTab(app, "Settings")
        let signedIn = app.staticTexts["Signed in"]
        XCTAssertTrue(signedIn.waitForExistence(timeout: 3),
                      "A genuine in-flight read does not retire a live session")
        let disconnected = app.staticTexts["Disconnected"]
        XCTAssertTrue(disconnected.waitForExistence(timeout: 15))
        XCTAssertFalse(signedIn.exists, "An expired session cannot retain a signed-in label")
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists)
        XCTAssertFalse(workspaceTab(app, "Mail").exists)
        XCTAssertFalse(app.buttons["Connect"].exists)
        XCTAssertTrue(app.staticTexts["No active authenticated local session."].exists)
        app.buttons["Change server or sign out"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 8))
    }

    @MainActor private func keepSyntheticLandingScreenshot(_ app: XCUIApplication, name: String) {
        #if targetEnvironment(simulator)
        let origin = app.staticTexts["reviewed-server-origin"]
        let syntheticPractice = app.staticTexts["Synthetic draft practice. No real mailbox is modified."]
        guard (origin.exists && origin.label == "https://first.synthetic.example") ||
                syntheticPractice.exists else {
            XCTFail("Landing screenshot needs an explicit synthetic fixture")
            return
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        #endif
    }

    @MainActor func testLargeMailboxHierarchyAndScrollScope() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://large-list.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let first = app.buttons["Synthetic message 001"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        let splitPlaceholder = app.descendants(matching: .any)["mail-reader-placeholder"].firstMatch
        let startsSplit = UIDevice.current.userInterfaceIdiom == .pad && app.frame.width >= 760
        if startsSplit {
            XCTAssertTrue(splitPlaceholder.waitForExistence(timeout: 8))
        }
        let firstValue = first.value as? String ?? ""
        XCTAssertTrue(firstValue.contains("Synthetic Sender 001"))
        XCTAssertTrue(firstValue.contains("sender-001@mailbox.example"))
        XCTAssertTrue(firstValue.contains("Unread"))
        XCTAssertTrue(firstValue.contains("A synthetic preview"))
        let previousYear = app.buttons["Synthetic message 002"]
        XCTAssertTrue(previousYear.waitForExistence(timeout: 8))
        XCTAssertTrue((previousYear.value as? String ?? "").contains("2025"))
        keepSyntheticScreenshot(app, name: "Large mailbox initial")

        let target = app.buttons["Synthetic message 020"]
        XCTAssertFalse(target.isHittable, "Large-mailbox anchor must require actual scrolling")
        for _ in 0..<12 {
            if target.isHittable { break }
            if startsSplit {
                let list = app.descendants(matching: .any)["mail-list"].firstMatch
                XCTAssertTrue(list.exists)
                list.swipeUp(velocity: .slow)
            } else {
                app.swipeUp(velocity: .slow)
            }
        }
        XCTAssertTrue(target.isHittable)
        let originalY = target.frame.midY
        selectWorkspaceTab(app, "Settings")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertTrue(target.isHittable, "Tab switch must preserve the visible mail anchor")
        XCTAssertEqual(target.frame.midY, originalY, accuracy: 20)
        target.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.waitForExistence(timeout: 3),
                      "Explicit feedback must be visible while a selected message loads")
        XCTAssertTrue(app.navigationBars["Message"].waitForExistence(timeout: 8))
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTAssertEqual(app.staticTexts["mail-reader-subject"].label, "Synthetic message 020")
        XCTAssertEqual(app.staticTexts["reader-origin"].label, "https://large-list.synthetic.example")
        if startsSplit {
            XCTAssertTrue(target.isHittable, "Regular iPad keeps the list available with the reader")
            XCTAssertTrue(app.navigationBars["Mail"].exists)
            XCTAssertTrue(app.buttons["close-split-reader"].isHittable)
            XCTAssertLessThan(target.frame.maxX, body.frame.minX)
            target.tap()
            XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        } else {
            XCTAssertFalse(app.buttons["close-split-reader"].exists)
        }
        keepSyntheticScreenshot(app, name: "Dedicated synthetic reader")
        selectWorkspaceTab(app, "Settings")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTAssertFalse(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.exists)
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
            wait(for: [landscape], timeout: 10)
            XCTAssertTrue(body.waitForExistence(timeout: 12))
            XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
            if app.frame.width >= 760 {
                XCTAssertTrue(app.buttons["close-split-reader"].isHittable)
                XCTAssertTrue(target.isHittable, "Selected row must remain visible in the resized split list")
                assertWorkspaceTabPlacement(app, top: true)
            }
            keepSyntheticScreenshot(app, name: "Dedicated synthetic reader iPad landscape")
            XCUIDevice.shared.orientation = .portrait
            let portrait = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.height > app.frame.width }, object: nil)
            wait(for: [portrait], timeout: 10)
            XCTAssertTrue(body.waitForExistence(timeout: 12))
            XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        }
        XCTAssertTrue(target.isHittable || !startsSplit)
        let closeAnchorY = startsSplit ? target.frame.midY : originalY
        returnToMail(app)
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertTrue(target.isHittable, "Back or Close must preserve the selected row")
        XCTAssertEqual(target.frame.midY, closeAnchorY, accuracy: 20)
        XCTAssertEqual((target.value as? String ?? "").contains("Selected"), !startsSplit)

        // The fixture counts exact opens. Neither tab switching nor rotation
        // may issue another request before this explicit second open.
        target.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(body.exists)
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 2.")
        returnToMail(app)

        // Leave a newly delayed request before completion. A new nearby
        // row must not display the old retained or late body.
        target.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(body.exists)
        if !startsSplit { returnToMail(app) }
        let nearby = app.buttons["Synthetic message 019"]
        XCTAssertTrue(nearby.waitForExistence(timeout: 8))
        XCTAssertTrue(nearby.isHittable)
        nearby.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 019.")
        let oldBody = app.staticTexts.matching(identifier: "mail-reader-body")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Synthetic body for message 020.")).firstMatch
        let stale = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: oldBody)
        stale.isInverted = true
        wait(for: [stale], timeout: 7)
        XCTAssertEqual(body.label, "Synthetic body for message 019.")
        if startsSplit {
            // A visible scope control can now retire an active reader. The
            // old body must disappear even before the new scope has loaded.
            let list = app.descendants(matching: .any)["mail-list"].firstMatch
            let search = app.textFields["Search this mailbox"]
            for _ in 0..<12 {
                if search.isHittable { break }
                list.swipeDown(velocity: .slow)
            }
            XCTAssertTrue(search.isHittable)
            search.tap()
            search.typeText("Synthetic message 001")
            app.buttons["Search"].tap()
            XCTAssertTrue(splitPlaceholder.waitForExistence(timeout: 8))
            XCTAssertFalse(body.exists)
        } else {
            returnToMail(app)
        }
    }

    /// Run on a dedicated native iPad mini simulator whose regular-width
    /// portrait is below the Mail split threshold, and landscape above it.
    @MainActor func testIPadCrossThresholdReaderPreservesSelection() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        try XCTSkipUnless(app.frame.width < 760 && app.frame.height > app.frame.width,
                          "Use the dedicated cross-threshold iPad simulator")
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://large-list.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let first = app.buttons["Synthetic message 001"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["mail-reader-placeholder"].firstMatch.exists)
        let target = app.buttons["Synthetic message 020"]
        let list = app.descendants(matching: .any)["mail-list"].firstMatch
        for _ in 0..<12 {
            if target.isHittable { break }
            list.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(target.isHittable)
        target.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTAssertFalse(app.buttons["close-split-reader"].exists)
        keepSyntheticScreenshot(app, name: "Cross-threshold iPad compact reader")
        let close = app.buttons["close-split-reader"]
        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width >= 760 }, object: nil)
        wait(for: [wide], timeout: 10)
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        XCTAssertTrue(close.isHittable)
        XCTAssertGreaterThanOrEqual(close.frame.width, 44)
        XCTAssertGreaterThanOrEqual(close.frame.height, 44)
        for title in ["Mail", "Drafts", "Settings"] {
            let tab = workspaceTab(app, title)
            XCTAssertTrue(tab.exists)
            XCTAssertFalse(close.frame.intersects(tab.frame),
                           "Close must not overlap global tab navigation")
        }
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTAssertTrue(target.isHittable)
        keepSyntheticScreenshot(app, name: "Cross-threshold iPad split reader")
        XCUIDevice.shared.orientation = .portrait
        let narrow = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width < 760 }, object: nil)
        wait(for: [narrow], timeout: 10)
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTAssertFalse(close.exists)
        returnToMail(app)
        XCTAssertTrue(target.isHittable)
        target.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 2.")
        returnToMail(app)
    }

    @MainActor func testLargeMailboxAccessibilityLayout() {
        XCTAssertTrue(UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory,
                      "Use a dedicated simulator configured with an accessibility text size")
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://large-list.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let first = app.buttons["Synthetic message 001"]
        for _ in 0..<8 {
            if first.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(first.isHittable, "Summary row must remain reachable with accessibility text size")
        let value = first.value as? String ?? ""
        XCTAssertTrue(value.contains("Synthetic Sender 001"))
        XCTAssertTrue(value.contains("Unread"))
        XCTAssertTrue(value.contains("A synthetic preview"))
        keepSyntheticScreenshot(app, name: "Large mailbox accessibility size")
        first.tap()
        XCTAssertTrue(app.navigationBars["Message"].waitForExistence(timeout: 8))
        let subject = app.staticTexts["mail-reader-subject"]
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        let body = app.staticTexts["mail-reader-body"]
        for _ in 0..<12 {
            if body.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(body.isHittable, "Readable body must remain reachable at maximum accessibility size")
        XCTAssertEqual(body.label, "Synthetic body for message 001.")
        keepSyntheticScreenshot(app, name: "Dedicated reader accessibility size")
        returnToMail(app)
    }

    @MainActor func testNativeWorkspaceTabsAdaptAndPreserveScope() {
        exerciseNativeWorkspaceTabs(expectedPad: false)
    }

    @MainActor func testNativeIPadWorkspaceTabsAdaptAndPreserveScope() {
        exerciseNativeWorkspaceTabs(expectedPad: true)
    }

    @MainActor private func exerciseNativeWorkspaceTabs(expectedPad: Bool) {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        XCTAssertEqual(isPad, expectedPad, "Native device family must match the selected simulator, not compatibility mode")
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://first.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        if expectedPad {
            XCTAssertGreaterThan(app.frame.width, 600)
            XCTAssertGreaterThan(app.frame.height, 600)
            XCTAssertGreaterThan(app.frame.width, app.frame.height, "Expected true iPad landscape")
        } else {
            XCTAssertLessThan(app.frame.width, 600)
        }
        assertWorkspaceTabPlacement(app, top: expectedPad)
        keepSyntheticScreenshot(app, name: isPad ? "Workspace iPad landscape" : "Workspace iPhone portrait")
        app.buttons["Load more messages"].tap()
        let second = app.buttons["Second test message"]
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Message filter,", option: "Starred")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        selectWorkspaceTab(app, "Settings")
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, "https://first.synthetic.example")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        if isPad {
            XCUIDevice.shared.orientation = .portrait
            let upright = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.height > app.frame.width },
                object: nil
            )
            wait(for: [upright], timeout: 10)
            XCTAssertGreaterThan(app.frame.width, 600, "Expected native full-width iPad portrait")
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            XCTAssertFalse(second.exists)
            assertWorkspaceTabPlacement(app, top: true)
            keepSyntheticScreenshot(app, name: "Workspace iPad portrait")
        }
        selectWorkspaceTab(app, "Drafts")
        XCTAssertTrue(app.buttons["Practice drafting"].waitForExistence(timeout: 8))
        selectWorkspaceTab(app, "Mail")
        XCTAssertEqual(app.staticTexts["mailbox-origin"].label, "https://first.synthetic.example")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
    }

    @MainActor private func chooseMailOption(_ app: XCUIApplication, prefix: String, option: String) {
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        if menu.exists, menu.isHittable { menu.tap() }
        let choice = app.buttons[option]
        XCTAssertTrue(choice.waitForExistence(timeout: 8))
        choice.tap()
    }

    @MainActor private func returnToMail(_ app: XCUIApplication) {
        let bar = app.navigationBars["Message"]
        XCTAssertTrue(bar.waitForExistence(timeout: 8))
        let close = app.buttons["close-split-reader"]
        if close.exists, close.isHittable {
            close.tap()
            XCTAssertTrue(app.descendants(matching: .any)["mail-reader-placeholder"].firstMatch.waitForExistence(timeout: 8))
            XCTAssertFalse(app.staticTexts["mail-reader-body"].exists)
            return
        }
        let titledBack = bar.buttons["Mail"]
        let back = titledBack.exists ? titledBack : bar.buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 8), "Native reader back button must be available")
        back.tap()
        XCTAssertTrue(app.navigationBars["Mail"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars["Message"].exists)
    }

    @MainActor private func workspaceTab(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons[title].firstMatch
    }

    @MainActor private func selectWorkspaceTab(_ app: XCUIApplication, _ title: String) {
        let tab = workspaceTab(app, title)
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "Missing workspace tab: \(title)")
        XCTAssertTrue(tab.isHittable, "Workspace tab is not hittable: \(title)")
        tab.tap()
    }

    @MainActor private func assertWorkspaceTabPlacement(_ app: XCUIApplication, top: Bool) {
        for title in ["Mail", "Drafts", "Settings"] {
            let tab = workspaceTab(app, title)
            XCTAssertTrue(tab.waitForExistence(timeout: 8), "Missing workspace tab: \(title)")
            let relativeY = (tab.frame.midY - app.frame.minY) / app.frame.height
            if top {
                XCTAssertLessThan(relativeY, 0.25, "Regular iPad tabs must be at the top")
            } else {
                XCTAssertGreaterThan(relativeY, 0.75, "Compact iPhone tabs must be at the bottom")
            }
        }
    }

    @MainActor private func assertDraftByteCount(_ app: XCUIApplication, identifier: String, used: Int, limit: Int) {
        let label = app.staticTexts[identifier].label
        // SwiftUI formats integers using the active locale's grouping
        // separators; verify the numbers without requiring a separator style.
        let normalized = label.filter { !$0.isWhitespace && $0 != "," }
        XCTAssertEqual(normalized, "\(used)/\(limit)bytes")
    }

    @MainActor private func revealDraftAction(_ app: XCUIApplication, _ button: XCUIElement) {
        let done = app.buttons["draft-keyboard-done"]
        if done.exists, done.isHittable { done.tap() }
        for _ in 0..<4 where !button.isHittable {
            let collection = app.collectionViews.containing(.button, identifier: button.label).firstMatch
            let scroll = app.scrollViews.containing(.button, identifier: button.label).firstMatch
            let form = collection.exists ? collection : scroll
            guard form.exists else {
                XCTFail("The draft action must belong to a scrollable native form")
                break
            }
            // Use the modal's actual scroll bounds, not the full iPad window.
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.76))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.26))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(button.isHittable, "Draft action must be reachable while editing")
    }

    @MainActor private func attachDraftScreenshot(_ app: XCUIApplication, name: String, origin: String) {
        #if targetEnvironment(simulator)
        let reviewed = app.staticTexts["draft-editor-origin"]
        guard origin == "https://draft-expiry.synthetic.example", reviewed.exists, reviewed.label == origin else { return }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        #endif
    }

    @MainActor private func keepSyntheticScreenshot(_ app: XCUIApplication, name: String) {
        #if targetEnvironment(simulator)
        // Only on a dedicated synthetic simulator, capture the whole iPad
        // screen to avoid the rotated-window crop in XCTest app screenshots.
        let screenshot: XCUIScreenshot
        if UIDevice.current.userInterfaceIdiom == .pad {
            let listOrigin = app.staticTexts["mailbox-origin"]
            let readerOrigin = app.staticTexts["reader-origin"]
            let visibleOrigin = readerOrigin.exists ? readerOrigin : listOrigin
            guard visibleOrigin.exists,
                  ["https://first.synthetic.example", "https://large-list.synthetic.example"].contains(visibleOrigin.label)
            else { return }
            screenshot = XCUIScreen.main.screenshot()
        } else {
            screenshot = app.screenshot()
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        #endif
    }
}
