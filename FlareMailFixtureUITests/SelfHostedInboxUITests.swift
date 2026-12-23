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
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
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
        selectWorkspaceTab(app, "Settings")
        let enable = app.switches["Allow mailbox changes for this session"]
        XCTAssertTrue(enable.waitForExistence(timeout: 8))
        enable.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(app, "Drafts")
        let start = app.buttons["New plain-text draft"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        let subject = app.textFields["Subject"]
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        subject.tap()
        subject.typeText("Unsaved subject")
        let body = app.textViews["Draft body"]
        body.tap()
        body.typeText("Unsaved body must remain")
        let save = app.buttons["Save draft"]
        save.tap()
        app.alerts.buttons["Save to this server"].tap()
        let retiredSubject = app.staticTexts["retired-draft-subject"]
        XCTAssertTrue(retiredSubject.waitForExistence(timeout: 8))
        XCTAssertEqual(retiredSubject.label, "Unsaved subject")
        XCTAssertEqual(app.staticTexts["retired-draft-body"].label, "Unsaved body must remain")
        XCTAssertTrue(app.buttons["Copy draft text"].exists)
        XCTAssertFalse(save.isEnabled)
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
        readerMenu.tap()
        app.alerts.buttons["Mark test message unread"].tap()
        XCTAssertTrue(app.navigationBars["Mail"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists)
        XCTAssertTrue(app.staticTexts["Test message updated."].waitForExistence(timeout: 8))
        menu.tap()
        XCTAssertTrue(app.alerts.buttons["Mark test message read"].exists)
        app.alerts.buttons["Unstar test message"].tap()
        XCTAssertTrue(app.staticTexts["Test message updated."].waitForExistence(timeout: 8))
        app.buttons["Starred"].tap()
        XCTAssertTrue(app.staticTexts["No messages"].waitForExistence(timeout: 8))
        app.buttons["All messages"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        menu.tap()
        app.alerts.buttons["Star test message"].tap()
        XCTAssertTrue(app.staticTexts["Test message updated."].waitForExistence(timeout: 8))
        menu.tap()
        app.alerts.buttons["Archive test message"].tap()
        XCTAssertTrue(app.staticTexts["No messages"].waitForExistence(timeout: 8))
        app.buttons["Archive"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(menu.exists)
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
        save.tap()
        XCTAssertTrue(app.staticTexts["Test draft saved in memory."].waitForExistence(timeout: 8))
        body.tap()
        body.typeText(" updated")
        save.tap()
        XCTAssertTrue(app.staticTexts["A newer test draft exists. Your text is still here."].waitForExistence(timeout: 8))
        XCTAssertEqual(body.value as? String, "my local note updated")
        XCTAssertFalse(save.isEnabled)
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
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(target.isHittable)
        let originalY = target.frame.midY
        selectWorkspaceTab(app, "Settings")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertTrue(target.isHittable, "Tab switch must preserve the visible mail anchor")
        XCTAssertEqual(target.frame.midY, originalY, accuracy: 20)
        target.tap()
        XCTAssertTrue(app.navigationBars["Message"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.waitForExistence(timeout: 2),
                      "Explicit feedback must be visible while a selected message loads")
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTAssertEqual(app.staticTexts["mail-reader-subject"].label, "Synthetic message 020")
        XCTAssertEqual(app.staticTexts["reader-origin"].label, "https://large-list.synthetic.example")
        keepSyntheticScreenshot(app, name: "Dedicated synthetic reader")
        selectWorkspaceTab(app, "Settings")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTAssertFalse(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.exists)
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
            wait(for: [landscape], timeout: 10)
            XCTAssertTrue(body.waitForExistence(timeout: 8))
            XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
            keepSyntheticScreenshot(app, name: "Dedicated synthetic reader iPad landscape")
            XCUIDevice.shared.orientation = .portrait
            let portrait = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.height > app.frame.width }, object: nil)
            wait(for: [portrait], timeout: 10)
            XCTAssertTrue(body.waitForExistence(timeout: 8))
            XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        }
        returnToMail(app)
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertTrue(target.isHittable, "Back must restore the selected row, not jump to the end of the list")
        XCTAssertEqual(target.frame.midY, originalY, accuracy: 20)
        XCTAssertTrue((target.value as? String ?? "").contains("Selected"))

        // The fixture counts exact opens. Neither tab switching nor rotation
        // may issue another request before this explicit second open.
        target.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(body.exists)
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 2.")
        returnToMail(app)

        // Leave a newly delayed request before completion. A new nearby
        // row must not display the old retained or late body.
        target.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(body.exists)
        returnToMail(app)
        let nearby = app.buttons["Synthetic message 019"]
        XCTAssertTrue(nearby.waitForExistence(timeout: 8))
        XCTAssertTrue(nearby.isHittable)
        nearby.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "Synthetic body for message 019.")
        let oldBody = app.staticTexts.matching(identifier: "mail-reader-body")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Synthetic body for message 020.")).firstMatch
        let stale = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: oldBody)
        stale.isInverted = true
        wait(for: [stale], timeout: 4)
        XCTAssertEqual(body.label, "Synthetic body for message 019.")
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
        app.buttons["Starred"].tap()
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

    @MainActor private func returnToMail(_ app: XCUIApplication) {
        let bar = app.navigationBars["Message"]
        XCTAssertTrue(bar.waitForExistence(timeout: 8))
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
