import XCTest
import UIKit

final class SelfHostedInboxUITests: XCTestCase {
    #if FLAREMAIL_OUTBOUND_EDITOR_UI_TEST && DEBUG && targetEnvironment(simulator)
    @MainActor private func launchEditorProbe() -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "com.knowsky404.flaremail.editorprobe")
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    @MainActor func testNewMessageReviewsAllRecipientsSeparately() {
        let app = launchEditorProbe()
        let picker = app.buttons["outbound-sender"]
        XCTAssertTrue(picker.waitForExistence(timeout: 12))
        picker.tap()
        app.buttons["sender@example.invalid"].tap()
        for (id, value) in [("outbound-to", "a@example.invalid,b@example.invalid"),
                            ("outbound-cc", "copy@example.invalid"),
                            ("outbound-bcc", "private@example.invalid"),
                            ("Subject", "Test subject")] {
            let field = app.textFields[id]
            guard revealFormElement(app, field) else { return }
            field.tap()
            field.typeText(value)
        }
        let body = app.textViews["Message body"]
        guard revealFormElement(app, body) else { return }
        body.tap()
        body.typeText("Review only")
        if app.buttons["Done"].isHittable { app.buttons["Done"].tap() }
        let review = app.buttons["Review message before sending"]
        guard revealFormElement(app, review) else { return }
        XCTAssertTrue(review.isEnabled)
        XCTAssertFalse(app.buttons["Send confirmed message"].exists)
        review.tap()
        let ready = app.staticTexts["reviewed-outbound-from"]
        XCTAssertTrue(ready.waitForExistence(timeout: 8))
        XCTAssertEqual(ready.label, "sender@example.invalid")
        XCTAssertEqual(app.staticTexts["reviewed-outbound-to"].label, "a@example.invalid\nb@example.invalid")
        XCTAssertEqual(app.staticTexts["reviewed-outbound-cc"].label, "copy@example.invalid")
        XCTAssertEqual(app.staticTexts["reviewed-outbound-bcc"].label, "private@example.invalid")
        XCTAssertEqual(app.staticTexts["reviewed-outbound-subject"].label, "Test subject")
        XCTAssertEqual(app.staticTexts["reviewed-outbound-body"].label, "Review only")
        XCTAssertTrue(app.buttons["Send confirmed message"].exists)
        app.buttons["Back to editing"].tap()
        let blind = app.textFields["outbound-bcc"]
        XCTAssertTrue(blind.waitForExistence(timeout: 8))
        XCTAssertEqual(blind.value as? String, "private@example.invalid")
        XCTAssertFalse(app.buttons["Send confirmed message"].exists)
    }

    @MainActor func testBlindRecipientCannotAlsoBeVisible() {
        let app = launchEditorProbe()
        let to = app.textFields["outbound-to"]
        XCTAssertTrue(to.waitForExistence(timeout: 12))
        to.tap()
        to.typeText("a@example.invalid")
        let error = app.staticTexts["outbound-recipient-error"]
        XCTAssertFalse(error.exists)
        let blind = app.textFields["outbound-bcc"]
        blind.tap()
        blind.typeText("A@example.invalid")
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertEqual(error.label, "Check for missing, invalid or repeated addresses across To, Cc and Bcc.")
        XCTAssertEqual(to.value as? String, "a@example.invalid")
        XCTAssertEqual(blind.value as? String, "A@example.invalid")
        XCTAssertFalse(app.buttons["Send confirmed message"].exists)
        XCTAssertFalse(app.staticTexts["reviewed-outbound-bcc"].exists)
    }
    #endif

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

    @MainActor private func launchReadOnlyFixture(messageLabels: Bool = false, typedSent: Bool = false, versionedDraft: Bool = false, unavailableSearch: Bool = false, identityProof: Bool = false,
                                                 inboundFile: Bool = false, tamper: Bool = false,
                                                 unavailableFile: Bool = false, layoutAudit: Bool = false, restore: Bool = false,
                                                 binary: Bool = false, structured: Bool = false, inlineReading: Bool = false, denseMailbox: Bool = false, swipeAudit: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        if swipeAudit { app.launchArguments.append("--fixture-read-audit") }
        if denseMailbox { app.launchArguments.append("--fixture-dense-mailbox") }
        if structured { app.launchArguments.append("--fixture-structured-reading") }
        if inlineReading { app.launchArguments.append("--fixture-inline-reading") }
        if restore { app.launchArguments.append("--fixture-trash-restore") }
        if layoutAudit { app.launchArguments.append("--fixture-layout-audit") }
        if inboundFile { app.launchArguments += ["--fixture-inbound-file"] }
        if binary { app.launchArguments.append("--fixture-binary-export") }
        if tamper { app.launchArguments += ["--fixture-file-tamper"] }
        if unavailableFile { app.launchArguments += ["--fixture-file-unavailable"] }
        if identityProof { app.launchArguments += ["--fixture-identity-proof"] }
        if typedSent { app.launchArguments += ["--fixture-typed-sent"] }
        if unavailableSearch { app.launchArguments += ["--fixture-search-unavailable"] }
        if versionedDraft { app.launchArguments += ["--fixture-versioned-draft"] }
        if messageLabels { app.launchArguments += ["--fixture-message-labels", "--fixture-read-audit"] }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        if denseMailbox {
            XCTAssertTrue(revealFormElement(app, address))
        } else {
            XCTAssertTrue(address.waitForExistence(timeout: 8))
        }
        address.tap()
        address.typeText("https://draft-expiry.synthetic.example")
        let review = app.buttons["Review server address"]
        if denseMailbox { _ = revealFormElement(app, review) }
        review.tap()
        let username = app.textFields["Username"]
        if denseMailbox {
            XCTAssertTrue(revealFormElement(app, username))
        } else {
            XCTAssertTrue(username.waitForExistence(timeout: 8))
        }
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        if denseMailbox { _ = revealFormElement(app, password) }
        password.tap()
        password.typeText("synthetic-only")
        let connect = app.buttons["Connect"]
        if denseMailbox {
            let done = app.buttons["connection-keyboard-done"]
            if done.isHittable { done.tap() }
            _ = revealFormElement(app, connect)
        }
        connect.tap()
        return app
    }

    #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && DEBUG && targetEnvironment(simulator)
    @MainActor private func swipeSettings(_ app: XCUIApplication) {
        selectWorkspaceTab(app, "Settings")
        if app.navigationBars["Swipe actions"].exists { return }
        let entry = app.buttons["mail-swipe-settings"]
        XCTAssertTrue(revealFormElement(app, entry))
        entry.tap()
        XCTAssertTrue(app.navigationBars["Swipe actions"].waitForExistence(timeout: 8))
    }

    @MainActor private func chooseSwipe(_ app: XCUIApplication, direction: String, label: String) {
        let picker = app.buttons["mail-swipe-" + direction]
        XCTAssertTrue(revealFormElement(app, picker))
        picker.tap()
        let item = app.buttons[label]
        XCTAssertTrue(revealFormElement(app, item))
        item.tap()
        if !app.navigationBars["Swipe actions"].exists {
            app.navigationBars.buttons.firstMatch.tap()
        }
        XCTAssertTrue(app.navigationBars["Swipe actions"].waitForExistence(timeout: 8))
    }

    @MainActor private func goBackFromSwipeSettings(_ app: XCUIApplication) {
        app.navigationBars["Swipe actions"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
    }

    @MainActor private func dragSwipe(_ row: XCUIElement, right: Bool) {
        // Start and finish within the row, not from the screen's back edge.
        // This is the native List's actual pan gesture, not a test hook.
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.18 : 0.82, dy: 0.50))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.79 : 0.21, dy: 0.50))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor private func revealSwipe(_ app: XCUIApplication, row: XCUIElement, right: Bool,
                                        actionID: String, label: String) -> XCUIElement {
        XCTAssertTrue(row.waitForExistence(timeout: 8) && row.isHittable)
        dragSwipe(row, right: right)
        let identified = app.buttons[actionID]
        if identified.waitForExistence(timeout: 3) { return identified }
        let labeled = app.buttons[label]
        XCTAssertTrue(labeled.waitForExistence(timeout: 6), "Swipe did not reveal \(label)")
        return labeled
    }

    @MainActor func testNativeSwipeDefaultsConsentAndExactMailboxMutation() throws {
        let app = launchReadOnlyFixture(denseMailbox: true, swipeAudit: true)
        swipeSettings(app)
        let reset = app.buttons["mail-swipe-reset"]
        if reset.isEnabled { reset.tap() }
        XCTAssertFalse(reset.isEnabled)
        goBackFromSwipeSettings(app)
        let permit = app.switches["Allow mailbox changes for this session"]
        XCTAssertTrue(revealFormElement(app, permit))
        XCTAssertEqual(permit.value as? String, "0")
        selectWorkspaceTab(app, "Mail")
        let first = app.buttons["Synthetic message 001"]
        let second = app.buttons["Synthetic message 002"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        dragSwipe(first, right: true)
        XCTAssertFalse(app.buttons["mail-swipe-markRead"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists, "An unavailable swipe must not open the reader")
        if app.staticTexts["mail-reader-body"].exists { returnToMail(app) }
        selectWorkspaceTab(app, "Settings")
        XCTAssertTrue(revealFormElement(app, permit))
        permit.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        // Do not open a reader: isolate the gesture from delayed auto-read.
        selectWorkspaceTab(app, "Mail")
        let read = revealSwipe(app, row: first, right: true, actionID: "mail-swipe-markRead", label: "Mark as read")
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
        XCTAssertFalse(app.alerts.firstMatch.exists, "A full swipe must not commit or open confirmation")
        read.tap()
        let alert = app.alerts["Change this Inbox message?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Synthetic message 001")).firstMatch.exists)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
        revealSwipe(app, row: first, right: true, actionID: "mail-swipe-markRead", label: "Mark as read").tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        alert.buttons["Mark as read"].tap()
        let readState = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            first.exists && !(first.value as? String ?? "").contains("Unread")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [readState], timeout: 8), .completed,
                       "Verify the actual refreshed row, not the offscreen status footer")
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["fixture-read-audit"].label.hasPrefix("1|"))
        dragSwipe(first, right: true)
        XCTAssertFalse(app.buttons["mail-swipe-markRead"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["fixture-read-audit"].label.hasPrefix("1|"))
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists, "Mark as read is a no-op on an already read row")
        if app.staticTexts["mail-reader-body"].exists { returnToMail(app) }
        let archive = revealSwipe(app, row: first, right: false, actionID: "mail-swipe-archive", label: "Archive message")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "Native archive swipe"
        shot.lifetime = .keepAlways; add(shot)
        archive.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        alert.buttons["Archive message"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue(first.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["fixture-read-audit"].label.hasPrefix("2|"))
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists)
        // Restore remains available via the existing accessible action menu.
        app.buttons["open-mailbox-drawer"].tap()
        app.buttons["Archive"].firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        let menu = app.buttons["triage-menu-email:dense-mail-001"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let archived = app.alerts["Change this archived message?"]
        XCTAssertTrue(archived.buttons["Move to Inbox"].waitForExistence(timeout: 8))
        archived.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["fixture-read-audit"].label.hasPrefix("2|"))
    }

    @MainActor func testUnsupportedSwipeDoesNotOpenOrAutoReadAuthorizedUnreadMail() throws {
        let app = launchReadOnlyFixture(denseMailbox: true, swipeAudit: true)
        swipeSettings(app)
        chooseSwipe(app, direction: "right", label: "Forward")
        chooseSwipe(app, direction: "left", label: "Archive message")
        goBackFromSwipeSettings(app)
        let permit = app.switches["Allow mailbox changes for this session"]
        XCTAssertTrue(revealFormElement(app, permit))
        permit.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(app, "Mail")
        let row = app.buttons["Synthetic message 001"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
        dragSwipe(row, right: true)
        XCTAssertFalse(app.buttons["mail-swipe-forward"].exists)
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists,
                       "Unsupported swipe direction must not activate the ordinary reader")
        // The original automatic read dwell is two seconds. Observe no
        // mutation after that dwell rather than relying on immediate state.
        let change = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.staticTexts["fixture-read-audit"].label != "0"
        }, object: nil)
        change.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 3), .completed)
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
        if app.staticTexts["mail-reader-body"].exists { returnToMail(app) }
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
        let list = app.descendants(matching: .any)["mail-list"].firstMatch
        let later = app.buttons["Synthetic message 010"]
        for _ in 0..<3 where !later.exists || !later.isHittable { list.swipeUp() }
        XCTAssertTrue(later.exists && later.isHittable, "Vertical native list scrolling must remain available")
        for _ in 0..<3 where !row.exists || !row.isHittable { list.swipeDown() }
        XCTAssertTrue(row.exists && row.isHittable)
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists)
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
        swipeSettings(app)
        app.buttons["mail-swipe-reset"].tap()
        XCTAssertFalse(app.buttons["mail-swipe-reset"].isEnabled)
    }

    @MainActor func testNativeSwipePreferencesPersistResetAndPrepareVerifiedForward() throws {
        let app = try launchEditableFixture(audit: true, composition: true)
        swipeSettings(app)
        let reset = app.buttons["mail-swipe-reset"]
        if reset.isEnabled { reset.tap() }
        chooseSwipe(app, direction: "right", label: "Reply all")
        chooseSwipe(app, direction: "left", label: "Forward")
        XCTAssertTrue(reset.isEnabled)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "Custom swipe choices"
        shot.lifetime = .keepAlways; add(shot)
        // A second launch uses the same preference store while its editable
        // session is recreated explicitly, not inherited from the preference.
        app.terminate()
        let reopened = try launchEditableFixture(audit: true, composition: true, enableChanges: false)
        swipeSettings(reopened)
        let right = reopened.buttons["mail-swipe-right"]
        let left = reopened.buttons["mail-swipe-left"]
        XCTAssertTrue(right.waitForExistence(timeout: 8) && left.exists)
        XCTAssertTrue((right.value as? String ?? right.label).contains("Reply all"))
        XCTAssertTrue((left.value as? String ?? left.label).contains("Forward"))
        goBackFromSwipeSettings(reopened)
        let permit = reopened.switches["Allow mailbox changes for this session"]
        XCTAssertTrue(revealFormElement(reopened, permit))
        XCTAssertEqual(permit.value as? String, "0", "Stored gesture preferences must not authorize new sessions")
        permit.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(reopened, "Mail")
        let ordinary = reopened.buttons["Your library hold is ready"]
        if ordinary.exists && ordinary.isHittable {
            dragSwipe(ordinary, right: false)
            XCTAssertFalse(reopened.buttons["mail-swipe-forward"].exists)
            if reopened.staticTexts["mail-reader-body"].exists { returnToMail(reopened) }
        }
        for id in ["open-mailbox-drawer","drawer-counts","owner@example.test","identity-inbox"] {
            try compositionTap(reopened,id)
        }
        let source = reopened.cells.containing(.staticText, identifier: "Field notes").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        revealSwipe(reopened, row: source, right: false, actionID: "identity-swipe-forward", label: "Forward").tap()
        let preview = reopened.buttons["dc-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertFalse(preview.isEnabled, "Forward must start without recipients or an automatic quote")
        XCTAssertFalse(reopened.staticTexts["dc-local"].exists)
        XCTAssertFalse(reopened.buttons["Send"].exists)
        reopened.switches["dc-quote"].switches.firstMatch.tap()
        try compositionTap(reopened,"dc-preview")
        XCTAssertTrue(reopened.staticTexts["dc-local"].waitForExistence(timeout: 8))
        XCTAssertEqual(reopened.staticTexts["dc-result"].label, "Fwd: Field notes")
        XCTAssertFalse(reopened.staticTexts["sender@example.test"].exists)
        XCTAssertFalse(reopened.staticTexts["copy@example.test"].exists)
        XCTAssertFalse(reopened.buttons["Send"].exists)
        try compositionTap(reopened,"dc-close")
        revealSwipe(reopened, row: source, right: true, actionID: "identity-swipe-replyAll", label: "Reply all").tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(preview.isEnabled)
        XCTAssertFalse(reopened.staticTexts["dc-local"].exists)
        try compositionTap(reopened,"dc-preview")
        XCTAssertTrue(reopened.staticTexts["dc-local"].waitForExistence(timeout: 8))
        XCTAssertEqual(reopened.staticTexts["dc-result"].label, "Re: Field notes")
        XCTAssertTrue(reopened.staticTexts["sender@example.test"].exists)
        XCTAssertFalse(reopened.buttons["Send"].exists)
        try compositionTap(reopened,"dc-close")
        // Return to main workspace and reset without retaining test settings.
        let done = reopened.buttons["Done"]
        if done.exists && done.isHittable { done.tap() }
        if reopened.buttons["Done"].exists && reopened.buttons["Done"].isHittable { reopened.buttons["Done"].tap() }
        swipeSettings(reopened)
        reopened.buttons["mail-swipe-reset"].tap()
        XCTAssertFalse(reopened.buttons["mail-swipe-reset"].isEnabled)
    }

    @MainActor func testInternalFeatureDenseMailboxHeaderUsesIntrinsicHeight() throws {
        try XCTSkipIf(UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory,
                      "Default text-size geometry regression; use the accessibility test for larger type")
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchReadOnlyFixture(denseMailbox: true)
        let first = app.buttons["Synthetic message 001"]
        XCTAssertTrue(app.buttons["inbox-category"].waitForExistence(timeout: 12),
                      "Requires InternalFeatureDraftUITest, not the read-only UI fixture")
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        let account = app.staticTexts["mailbox-account"]
        XCTAssertEqual(account.value as? String, "https://draft-expiry.synthetic.example")
        let filter = app.buttons["mailbox-filter"]
        let category = app.buttons["inbox-category"]
        let tab = workspaceTab(app, "Mail")
        func verify(_ row: XCUIElement, _ phase: String, filterValue: String = "All messages", categoryValue: String = "All categories") {
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            XCTAssertTrue(row.isHittable && account.isHittable && filter.isHittable && category.isHittable)
            XCTAssertEqual(filter.label, "Message filter")
            XCTAssertEqual(filter.value as? String, filterValue)
            XCTAssertEqual(category.label, "Category")
            XCTAssertEqual(category.value as? String, categoryValue)
            XCTAssertGreaterThanOrEqual(filter.frame.height + 0.01, 44)
            XCTAssertGreaterThanOrEqual(filter.frame.width + 0.01, 44)
            XCTAssertGreaterThanOrEqual(category.frame.height + 0.01, 44)
            XCTAssertGreaterThanOrEqual(category.frame.width + 0.01, 44)
            let lower = max(account.frame.maxY, filter.frame.maxY, category.frame.maxY)
            let top = row.frame.minY
            let visible = (1...20).compactMap { index -> Int? in
                let element = app.buttons[String(format: "Synthetic message %03d", index)]
                return element.exists && element.isHittable && element.frame.minY >= top
                    && element.frame.maxY <= (UIDevice.current.userInterfaceIdiom == .pad ? app.frame.maxY : tab.frame.minY)
                    ? index : nil
            }
            print("DENSE_HEADER \(phase): screen=\(app.frame) account=\(account.frame) filter=\(filter.frame) category=\(category.frame) first=\(row.frame) fullRows=\(visible)")
            #if targetEnvironment(simulator)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Dense Interior " + phase
            shot.lifetime = .keepAlways
            add(shot)
            #endif
            let tablet = UIDevice.current.userInterfaceIdiom == .pad
            // Bound application-controlled chrome independently of the
            // native top tab bar and navigation bar. Only short tablet
            // windows receive a proportional allowance for system chrome.
            let maximumRatio = tablet && app.frame.height < 800 ? 0.35 : 0.30
            XCTAssertLessThanOrEqual(top - app.frame.minY, app.frame.height * maximumRatio)
            XCTAssertLessThanOrEqual(top - account.frame.minY, 100, "Application header must remain intrinsically compact")
            XCTAssertLessThanOrEqual(top - lower, 24, "No unexplained blank area between native controls and mail")
            XCTAssertLessThanOrEqual(filter.frame.minY - account.frame.maxY, 24, "No unexplained blank area inside the header")
            if tablet {
                XCTAssertGreaterThanOrEqual(visible.count, app.frame.width > app.frame.height ? 5 : 7,
                                            "Regular iPad must retain mail space in both orientations")
            } else if app.frame.height >= 800 {
                XCTAssertGreaterThanOrEqual(visible.count, 5, "A default-size iPhone should show at least five complete synthetic rows")
            }
        }
        verify(first, "initial")
        first.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout: 8))
        if app.buttons["close-split-reader"].exists {
            XCTAssertTrue((first.value as? String ?? "").contains("Selected"))
            verify(first, "selected")
        }
        returnToMail(app)
        verify(first, "returned")
        category.tap()
        app.buttons["Primary"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Message filter,", option: "Unread")
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        verify(first, "filtered", filterValue: "Unread", categoryValue: "Primary")
        revealMailboxSearch(app)
        XCTAssertTrue(app.textFields["Search this mailbox"].waitForExistence(timeout: 8))
        app.buttons["toggle-mail-search"].tap()
        XCTAssertFalse(app.textFields["Search this mailbox"].exists)
        verify(first, "search-collapsed", filterValue: "Unread", categoryValue: "Primary")
        category.tap()
        app.buttons["All categories"].tap()
        chooseMailOption(app, prefix: "Message filter,", option: "All messages")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
            wait(for: [landscape], timeout: 10)
            verify(first, "landscape")
        }
    }

    @MainActor func testInternalFeatureDenseMailboxAccessibilityHeaderScrolls() throws {
        try XCTSkipUnless(UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory,
                          "Requires a dedicated simulator at an accessibility text size")
        let app = launchReadOnlyFixture(denseMailbox: true)
        let account = app.staticTexts["mailbox-account"]
        XCTAssertTrue(account.waitForExistence(timeout: 12))
        XCTAssertEqual(account.value as? String, "https://draft-expiry.synthetic.example")
        let filter = app.buttons["mailbox-filter"]
        let category = app.buttons["inbox-category"]
        XCTAssertTrue(revealFormElement(app, filter))
        XCTAssertEqual(filter.label, "Message filter")
        XCTAssertEqual(filter.value as? String, "All messages")
        XCTAssertGreaterThanOrEqual(filter.frame.height + 0.01, 44)
        XCTAssertGreaterThanOrEqual(filter.frame.width + 0.01, 44)
        XCTAssertTrue(revealFormElement(app, category))
        XCTAssertEqual(category.label, "Category")
        XCTAssertEqual(category.value as? String, "All categories")
        XCTAssertGreaterThanOrEqual(category.frame.height + 0.01, 44)
        XCTAssertGreaterThanOrEqual(category.frame.width + 0.01, 44)
        let first = app.buttons["Synthetic message 001"]
        XCTAssertTrue(revealFormElement(app, first), "Even maximum text can scroll to the first mail")
        let list = app.descendants(matching: .any)["mail-list"].firstMatch
        XCTAssertTrue(list.exists && list.frame.height > app.frame.height * 0.45)
        print("DENSE_HEADER accessibility: screen=\(app.frame) list=\(list.frame) first=\(first.frame)")
        #if targetEnvironment(simulator)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Dense Accessibility Maximum"
        shot.lifetime = .keepAlways
        add(shot)
        #endif
        first.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout: 8))
        returnToMail(app)
        XCTAssertTrue(revealFormElement(app, first))
        app.buttons["toggle-mail-search"].tap()
        let searchField = app.textFields["Search this mailbox"]
        XCTAssertTrue(revealFormElement(app, searchField))
        app.buttons["toggle-mail-search"].tap()
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 8))
        XCTAssertTrue(revealFormElement(app, first), "Closing contextual search restores mail access")
    }

    #endif

    @MainActor func testLoadedConversationsExpandIndividualRowsAndRestoreOrder() {
        let app = launchReadOnlyFixture()
        let category = app.buttons["inbox-category"]
        XCTAssertTrue(category.waitForExistence(timeout: 10))
        category.tap()
        app.buttons["Subscriptions"].tap()
        let toggle = app.buttons["conversation-mode"]
        let header = app.buttons["conversation-disclosure"]
        let reply = app.buttons["Pickup reminder"]
        let other = app.buttons["Separate notice"]
        let root = app.buttons["Library reservation"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        XCTAssertTrue(reply.exists && other.exists && root.exists)
        toggle.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(header.label.contains("Pickup reminder"))
        XCTAssertTrue(header.label.contains("2") && header.label.contains("1"))
        XCTAssertTrue(other.exists && !reply.exists && !root.exists)
        XCTAssertFalse(app.staticTexts["mail-reader-body"].exists)
        header.tap()
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        XCTAssertTrue(reply.exists && other.exists)
        root.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "Reservation confirmed.")
        if !header.isHittable { returnToMail(app) }
        header.tap()
        XCTAssertTrue(root.waitForNonExistence(timeout: 5))
        XCTAssertFalse(body.exists)
        toggle.tap()
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        XCTAssertLessThan(reply.frame.minY, other.frame.minY)
        XCTAssertLessThan(other.frame.minY, root.frame.minY)
        toggle.tap()
        category.tap()
        app.buttons["Updates"].tap()
        XCTAssertTrue(app.buttons["Second test message"].waitForExistence(timeout: 8))
        XCTAssertFalse(header.exists || toggle.exists || root.exists)
    }

    @MainActor func testInboxCategoryCombinesWithSubsetAndClosesStaleDetail() {
        let app = launchReadOnlyFixture()
        let first = app.buttons["Your library hold is ready"]
        let second = app.buttons["Second test message"]
        let category = app.buttons["inbox-category"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        category.tap()
        app.buttons["Updates"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertFalse(first.exists)
        chooseMailOption(app, prefix: "Message filter,", option: "Unread")
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        if !category.isHittable { returnToMail(app) }
        category.tap()
        app.buttons["Primary"].tap()
        XCTAssertTrue(app.staticTexts["No messages"].waitForExistence(timeout: 8))
        XCTAssertFalse(body.exists || first.exists || second.exists)
        chooseMailOption(app, prefix: "Message filter,", option: "Starred")
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        category.tap()
        app.buttons["All categories"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Message filter,", option: "Unread")
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertFalse(first.exists)
        chooseMailOption(app, prefix: "Mailbox,", option: "Archive")
        XCTAssertTrue(category.waitForNonExistence(timeout: 8))
    }

    @MainActor func testSentStatusFilterKeepsSelectionScoped() {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        app.buttons["Sent"].tap()
        let submitted = app.buttons["Thanks for holding the book"]
        let issue = app.buttons["Delivery needs attention"]
        XCTAssertTrue(submitted.waitForExistence(timeout: 8))
        XCTAssertTrue(issue.waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Message filter,", option: "Submitted")
        XCTAssertTrue(issue.waitForNonExistence(timeout: 8))
        XCTAssertTrue(submitted.waitForExistence(timeout: 8))
        submitted.tap()
        XCTAssertTrue(app.staticTexts["Delivery status, Submitted"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["blind@example.invalid"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(submitted.waitForExistence(timeout: 8))
        XCTAssertFalse(issue.exists)
        chooseMailOption(app, prefix: "Message filter,", option: "Needs attention")
        XCTAssertTrue(issue.waitForExistence(timeout: 8))
        XCTAssertFalse(submitted.exists)
        chooseMailOption(app, prefix: "Message filter,", option: "All messages")
        XCTAssertTrue(submitted.waitForExistence(timeout: 8))
        XCTAssertTrue(issue.exists)
    }

    @MainActor func testSentTimelineIsIndependentAndResetsOnDismissal() {
        let app = launchReadOnlyFixture(typedSent: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        app.buttons["Sent"].tap()
        let row = app.buttons["Thanks for holding the book"]
        let timeline = app.buttons["show-sent-timeline"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.buttons["Show Bcc"].waitForExistence(timeout: 8))
        XCTAssertFalse(timeline.exists)
        app.buttons["Done"].tap()
        chooseMailOption(app, prefix: "Message filter,", option: "Submitted")
        XCTAssertTrue(app.buttons["Delivery needs attention"].waitForNonExistence(timeout: 8))
        let event = app.staticTexts["Submission recorded"]
        for _ in 0..<2 {
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
            XCTAssertTrue(timeline.waitForExistence(timeout: 8))
            XCTAssertFalse(event.exists)
            timeline.tap()
            XCTAssertTrue(event.waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts["Sent by provider"].exists)
            XCTAssertTrue(app.buttons["sent-show-text"].exists)
            XCTAssertFalse(app.staticTexts["sent-plain-text"].exists)
            XCTAssertFalse(app.staticTexts["blind@example.invalid"].exists)
            XCTAssertFalse(app.staticTexts["Hidden provider text"].exists)
            app.buttons["Done"].tap()
            XCTAssertTrue(event.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor func testInboundSearchProofKeepsUnreadBeyondDwell() throws {
        try checkInboxProof(missingKey: false)
    }

    @MainActor func testInboundSearchMissingKeyKeepsSummary() throws {
        try checkInboxProof(missingKey: true)
    }

    @MainActor func testInboundSearchChecksSecondActivePage() throws {
        try checkInboxProof(missingKey: false, paging: true)
    }

    @MainActor func testWorkspaceInboxProofReadsTextWithoutMarkingRead() throws {
        try checkInboxProof(missingKey: false, workspace: true)
    }

    @MainActor func testWorkspaceInboxMissingKeyKeepsSummary() throws {
        try checkInboxProof(missingKey: true, workspace: true)
    }

    @MainActor private func checkInboxProof(missingKey: Bool, paging: Bool = false, workspace: Bool = false) throws {
        let app = try launchEditableFixture(audit: true, inboxSearch: true, missingKey: missingKey, paging: paging)
        selectWorkspaceTab(app, "Mail")
        revealMailboxSearch(app)
        let search = app.textFields["Search this mailbox"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        let term = workspace ? "Alpha" : "alert"
        search.typeText(term)
        app.buttons["Search"].tap()
        let row = app.buttons[workspace ? "Alpha incident" : "Inbound alert"]
        let probe = app.staticTexts["fixture-read-audit"]
        let show = app.buttons["inbox-search-verify"]
        let text = app.staticTexts["inbox-search-text"]
        let summary = app.staticTexts["inbox-search-summary-only"]
        for visit in 0..<2 {
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
            if workspace {
                let value = try XCTUnwrap(row.value as? String)
                XCTAssertTrue(value.hasPrefix("Zed, zed@example.test, "))
                XCTAssertTrue(value.contains("Starred"))
                XCTAssertFalse(value.contains("ada@example.test"))
            }
            row.tap()
            XCTAssertTrue(app.navigationBars["Review search result"].waitForExistence(timeout: 8))
            XCTAssertFalse(text.exists || app.staticTexts["mail-reader-body"].exists)
            if paging && visit == 0 {
                XCTAssertTrue(app.staticTexts["Check up to 120 active matches before reading. Requires server support."].exists)
            }
            if visit == 0 {
                XCTAssertTrue(show.waitForExistence(timeout: 8))
                if workspace {
                    XCTAssertTrue(app.staticTexts["Verification also checks the saved recipient address."].exists)
                }
                show.tap()
                if !missingKey {
                    XCTAssertTrue(text.waitForExistence(timeout: 8))
                    XCTAssertEqual(text.label, workspace ? "body z" : "incoming body")
                }
                let dwell = expectation(description: "Beyond the ordinary reader dwell")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { dwell.fulfill() }
                wait(for: [dwell], timeout: 8)
            } else if !missingKey {
                XCTAssertTrue(show.waitForExistence(timeout: 8))
            }
            if missingKey {
                XCTAssertTrue(summary.waitForExistence(timeout: 8))
                XCTAssertFalse(text.exists || show.exists)
            }
            XCTAssertFalse(app.webViews.firstMatch.exists || app.buttons["Review attachments"].exists)
            XCTAssertFalse(app.buttons["Reply"].exists || app.buttons["Edit locally"].exists)
            app.buttons["Done"].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            XCTAssertEqual(probe.label, "0")
            XCTAssertEqual(search.value as? String, term)
        }
    }

    @MainActor func testSentSearchReadsOnlyOnRequestAndRestoresResults() {
        let app = launchReadOnlyFixture(typedSent: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        app.buttons["Sent"].tap()
        let original = app.buttons["Thanks for holding the book"]
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        revealMailboxSearch(app)
        let search = app.textFields["Search this mailbox"]
        search.tap()
        search.typeText("book")
        app.buttons["Search"].tap()
        let result = app.buttons["Search book result"]
        let text = app.staticTexts["sent-plain-text"]
        let show = app.buttons["sent-show-text"]
        for _ in 0..<2 {
            XCTAssertTrue(result.waitForExistence(timeout: 8))
            let value = result.value as? String ?? ""
            XCTAssertTrue(value.hasPrefix("To: desk@juniper.example, "))
            XCTAssertFalse(value.contains("Unread"))
            XCTAssertFalse(original.exists)
            result.tap()
            XCTAssertTrue(show.waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts["Recipients and status are from this search."].exists)
            XCTAssertFalse(text.exists || app.buttons["show-sent-timeline"].exists)
            XCTAssertFalse(app.staticTexts["blind@example.invalid"].exists)
            show.tap()
            XCTAssertTrue(text.waitForExistence(timeout: 8))
            XCTAssertEqual(text.label, "Typed <b>literal</b> + 旅行")
            XCTAssertFalse(app.buttons["Review attachments"].exists || app.webViews.firstMatch.exists)
            app.buttons["Done"].tap()
            XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        }
        XCTAssertEqual(search.value as? String, "book")
    }

    @MainActor func testSentSearchWithoutProofRetainsOnlyTheSummary() {
        let app = launchReadOnlyFixture(typedSent: true, unavailableSearch: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        app.buttons["Sent"].tap()
        XCTAssertTrue(app.buttons["Thanks for holding the book"].waitForExistence(timeout: 8))
        revealMailboxSearch(app)
        let search = app.textFields["Search this mailbox"]
        search.tap()
        search.typeText("book")
        app.buttons["Search"].tap()
        let result = app.buttons["Search book result"]
        let show = app.buttons["sent-show-text"]
        for visit in 0..<2 {
            XCTAssertTrue(result.waitForExistence(timeout: 8))
            result.tap()
            if visit == 0 {
                XCTAssertTrue(show.waitForExistence(timeout: 8))
                XCTAssertEqual(show.label, "Verify and read text")
                show.tap()
            }
            XCTAssertTrue(app.staticTexts["sent-search-summary-only"].waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts["Recipients and status are from this search."].exists)
            XCTAssertFalse(show.exists || app.staticTexts["sent-plain-text"].exists)
            XCTAssertFalse(app.buttons["Review attachments"].exists || app.buttons["show-sent-timeline"].exists)
            XCTAssertFalse(app.staticTexts["blind@example.invalid"].exists)
            app.buttons["Done"].tap()
        }
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertEqual(search.value as? String, "book")
    }

    @MainActor private func checkInboxAttachment(tamper: Bool) throws -> XCUIApplication {
        let app = launchReadOnlyFixture(inboundFile: true, tamper: tamper)
        let row = app.buttons["Field notes"]
        _ = try XCTUnwrap(row.waitForExistence(timeout: 10) ? row : nil)
        row.tap()
        let check = app.buttons["Check text attachment"]
        let download = app.buttons["Download and read text"]
        let verified = app.staticTexts["inbound-verified-file"]
        _ = try XCTUnwrap(revealFormElement(app, check) ? check : nil)
        XCTAssertTrue(app.staticTexts["中文.txt"].exists)
        XCTAssertFalse(download.exists || verified.exists || app.staticTexts["合成 <b>text</b>✓"].exists)
        check.tap()
        _ = try XCTUnwrap(revealFormElement(app, download) ? download : nil)
        XCTAssertTrue(app.staticTexts["Reported SHA-256"].exists)
        XCTAssertFalse(verified.exists || app.staticTexts["合成 <b>text</b>✓"].exists)
        if !tamper {
            let cancel = app.buttons["Cancel"]
            _ = try XCTUnwrap(revealFormElement(app, cancel) ? cancel : nil)
            cancel.tap()
            XCTAssertTrue(check.waitForExistence(timeout: 5))
            XCTAssertFalse(download.exists || verified.exists)
            check.tap()
            _ = try XCTUnwrap(revealFormElement(app, download) ? download : nil)
        }
        download.tap()
        return app
    }

    @MainActor private func binaryExport(sent: Bool, tamper: Bool) throws {
        let app = launchReadOnlyFixture(tamper:tamper,binary:true)
        func tap(_ key: String) throws {
            let item = app.buttons[key]
            _ = try XCTUnwrap(item.waitForExistence(timeout:8) ? item : nil,key)
            _ = try XCTUnwrap(revealFormElement(app,item) ? item : nil,key)
            item.tap()
        }
        if sent {
            try tap("open-mailbox-drawer")
            try tap("Sent")
            try tap("Sent notes")
            try tap("sent-show-text")
            try tap("Review attachments")
        } else {
            try tap("Field notes")
        }
        XCTAssertFalse(app.buttons["export-download"].exists || app.buttons["export-save"].exists)
        try tap("export-review")
        XCTAssertTrue(app.buttons["export-download"].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts[sent ? "Proof (1).pdf" : "合成.png"].firstMatch.exists)
        XCTAssertFalse(app.buttons["export-save"].exists || app.buttons["Check text attachment"].exists)
        try tap("export-cancel")
        try tap("export-review")
        try tap("export-download")
        XCTAssertFalse(app.webViews.firstMatch.exists || app.links.firstMatch.exists)
        if tamper {
            XCTAssertTrue(app.staticTexts["export-unavailable"].waitForExistence(timeout:8))
            XCTAssertFalse(app.buttons["export-save"].exists || app.staticTexts["export-verified"].exists)
            try tap("export-cancel")
        } else {
            XCTAssertTrue(app.staticTexts["export-verified"].waitForExistence(timeout:8))
            XCTAssertFalse(app.buttons["export-download"].exists || app.buttons["export-cancel-fixture"].exists)
            try tap("export-save")
            try tap("export-cancel-fixture")
        }
        XCTAssertTrue(app.buttons["export-review"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["export-cancel"].waitForNonExistence(timeout:6))
        XCTAssertFalse(app.buttons["export-save"].exists || app.staticTexts["export-verified"].exists)
    }

    @MainActor func testInboxBinaryExportStagesOnlyAfterConsent() throws {
        try binaryExport(sent:false,tamper:false)
    }

    @MainActor func testSentBinaryExportStagesOnlyAfterConsent() throws {
        try binaryExport(sent:true,tamper:false)
    }

    @MainActor func testBinaryExportRejectsTampering() throws {
        try binaryExport(sent:false,tamper:true)
    }

    @MainActor func testInboxAttachmentRequiresConfirmationAndClearsText() throws {
        let app = try checkInboxAttachment(tamper: false)
        let verified = app.staticTexts["inbound-verified-file"]
        XCTAssertTrue(verified.waitForExistence(timeout: 5))
        XCTAssertEqual(verified.label, "合成 <b>text</b>✓")
        XCTAssertFalse(app.links.firstMatch.exists || app.webViews.firstMatch.exists)
        let hide = app.buttons["Hide attachment text"]
        _ = try XCTUnwrap(revealFormElement(app, hide) ? hide : nil)
        hide.tap()
        XCTAssertTrue(verified.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Check text attachment"].exists)
        XCTAssertFalse(app.buttons["Download and read text"].exists)
    }

    @MainActor func testInboxAttachmentRejectsTamperedBytes() throws {
        let app = try checkInboxAttachment(tamper: true)
        let error = app.staticTexts["Could not verify this attachment. Reopen the message to check for changes."]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["合成 <b>text</b>✗"].exists || app.staticTexts["inbound-verified-file"].exists)
        XCTAssertFalse(app.buttons["Download and read text"].exists || app.webViews.firstMatch.exists)
    }

    @MainActor func testInboxAttachmentUnavailableKeepsSummary() throws {
        let app = launchReadOnlyFixture(inboundFile: true, unavailableFile: true)
        let row = app.buttons["Field notes"]
        _ = try XCTUnwrap(row.waitForExistence(timeout: 10) ? row : nil)
        row.tap()
        let check = app.buttons["Check text attachment"]
        _ = try XCTUnwrap(revealFormElement(app, check) ? check : nil)
        check.tap()
        let error = app.staticTexts["Could not verify this attachment. Reopen the message to check for changes."]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["中文.txt"].exists)
        XCTAssertFalse(app.staticTexts["inbound-verified-file"].exists || app.buttons["Download and read text"].exists)
    }

    @MainActor func testSentFileChecksBeforeExplicitDownloadAndClearsText() throws {
        let app = launchReadOnlyFixture(typedSent: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        app.buttons["Sent"].tap()
        let row = app.buttons["Thanks for holding the book"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Message filter,", option: "Submitted")
        XCTAssertTrue(app.buttons["Delivery needs attention"].waitForNonExistence(timeout: 8))
        row.tap()
        let show = app.buttons["sent-show-text"]
        XCTAssertTrue(show.waitForExistence(timeout: 8))
        show.tap()
        let review = app.buttons["Review attachments"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        review.tap()
        let check = app.buttons["Check text attachment"]
        let download = app.buttons["Download and read text"]
        let verified = app.staticTexts["sent-verified-file"]
        _ = try XCTUnwrap(revealFormElement(app, check) ? check : nil)
        XCTAssertFalse(verified.exists || download.exists || app.staticTexts["abc"].exists)
        check.tap()
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertFalse(verified.exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertFalse(verified.exists || download.exists)
        check.tap()
        _ = try XCTUnwrap(revealFormElement(app, download) ? download : nil)
        download.tap()
        XCTAssertTrue(verified.waitForExistence(timeout: 8))
        XCTAssertEqual(verified.label, "abc")
        XCTAssertTrue(app.staticTexts["SHA-256 verified"].exists)
        XCTAssertFalse(app.links.firstMatch.exists || app.webViews.firstMatch.exists || app.staticTexts["blind@example.invalid"].exists)
        app.buttons["Hide attachment text"].tap()
        XCTAssertTrue(verified.waitForNonExistence(timeout: 5))
        XCTAssertTrue(check.exists && !download.exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 8))
        XCTAssertFalse(verified.exists || check.exists || download.exists || review.exists)
    }

    @MainActor func testSentFilesRequireDisclosureAndResetWithoutOpening() {
        let app = launchReadOnlyFixture(typedSent: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        app.buttons["Sent"].tap()
        let row = app.buttons["Thanks for holding the book"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Message filter,", option: "Submitted")
        XCTAssertTrue(app.buttons["Delivery needs attention"].waitForNonExistence(timeout: 8))
        let show = app.buttons["sent-show-text"]
        let review = app.buttons["Review attachments"]
        let file = app.staticTexts["旅行.txt"]
        for _ in 0..<2 {
            row.tap()
            XCTAssertTrue(show.waitForExistence(timeout: 8))
            XCTAssertFalse(review.exists || file.exists)
            show.tap()
            XCTAssertTrue(review.waitForExistence(timeout: 8))
            XCTAssertFalse(file.exists)
            review.tap()
            XCTAssertTrue(file.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["text/plain"].exists)
            XCTAssertTrue(app.staticTexts["ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"].exists)
            XCTAssertFalse(app.links.firstMatch.exists || app.webViews.firstMatch.exists)
            XCTAssertFalse(app.staticTexts["blind@example.invalid"].exists)
            app.buttons["Hide attachment details"].tap()
            XCTAssertTrue(file.waitForNonExistence(timeout: 5))
            app.buttons["Done"].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5))
        }
    }

    @MainActor func testTypedSentTextRequiresExplicitReadOnEveryVisit() {
        let app = launchReadOnlyFixture(typedSent: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        app.buttons["Sent"].tap()
        let row = app.buttons["Thanks for holding the book"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let show = app.buttons["sent-show-text"]
        row.tap()
        XCTAssertTrue(app.buttons["Show Bcc"].waitForExistence(timeout: 8))
        XCTAssertFalse(show.exists)
        app.buttons["Done"].tap()
        chooseMailOption(app, prefix: "Message filter,", option: "Submitted")
        XCTAssertTrue(app.buttons["Delivery needs attention"].waitForNonExistence(timeout: 8))
        let text = app.staticTexts["sent-plain-text"]
        for _ in 0..<2 {
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
            XCTAssertTrue(show.waitForExistence(timeout: 8))
            XCTAssertFalse(text.exists)
            show.tap()
            XCTAssertTrue(text.waitForExistence(timeout: 8))
            XCTAssertEqual(text.label, "Typed <b>literal</b> + 旅行")
            XCTAssertFalse(app.staticTexts["blind@example.invalid"].exists)
            XCTAssertFalse(app.webViews.firstMatch.exists)
            app.buttons["Done"].tap()
            XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor func testSentMetadataHidesBlindCopiesOnEachOpen() {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        app.buttons["Sent"].tap()
        let row = app.buttons["Thanks for holding the book"]
        let reveal = app.buttons["Show Bcc"]
        let blind = app.staticTexts["blind@example.invalid"]
        for _ in 0..<2 {
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
            let status = app.staticTexts["Delivery status, Submitted"]
            XCTAssertTrue(status.waitForExistence(timeout: 8))
            XCTAssertFalse(app.staticTexts["Delivery status, Delivered"].exists)
            XCTAssertTrue(app.staticTexts["Submission attempts, 1"].exists)
            // The split view's mail list is still mounted behind this sheet.
            let sheets = app.collectionViews.containing(.staticText, identifier: "second@example.invalid")
            XCTAssertEqual(sheets.count, 1)
            let sheet = sheets.element
            XCTAssertTrue(sheet.staticTexts["copy@example.invalid"].exists)
            if !reveal.isHittable { sheet.swipeUp() }
            guard reveal.isHittable else { XCTFail("Bcc disclosure not reachable in Sent details"); return }
            XCTAssertFalse(blind.exists)
            XCTAssertFalse(app.staticTexts["Hidden provider text"].exists)
            reveal.tap()
            XCTAssertTrue(blind.waitForExistence(timeout: 5))
            app.buttons["Done"].tap()
            XCTAssertTrue(blind.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    @MainActor func testTechnicalDetailsAreExplicitUntrustedAndScoped() {
        let app = launchReadOnlyFixture()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let body = app.staticTexts["mail-reader-body"]
        let result = app.staticTexts["mail-reported-results"]
        let toggle = app.buttons["Technical details"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertTrue(revealFormElement(app, toggle))
        XCTAssertFalse(result.exists || app.staticTexts["mail-technical-reply"].exists)
        toggle.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertEqual(result.label, "SPF=pass\nDKIM=fail\nDMARC=none")
        XCTAssertTrue(app.staticTexts["These results come from message headers and can be forged. FlareMail did not verify them."].exists)
        XCTAssertEqual(app.staticTexts["mail-technical-id"].label, "<hold.42@demo.example>")
        XCTAssertEqual(app.staticTexts["mail-technical-parent"].label, "<request@demo.example>")
        XCTAssertEqual(app.staticTexts["mail-technical-reply"].label, "desk@demo.example")
        XCTAssertEqual(app.staticTexts["mail-technical-size"].label, "8,321")
        XCTAssertTrue(app.staticTexts["mail-technical-date"].exists)
        XCTAssertFalse(app.staticTexts["never@hidden.invalid"].exists || app.links.firstMatch.exists || app.webViews.firstMatch.exists)
        XCTAssertEqual(app.staticTexts["mail-reader-recipient"].label, "Primary Reader <primary@demo.example>\nObserver <observer@demo.example>")
        toggle.tap()
        XCTAssertTrue(result.waitForNonExistence(timeout: 8))
        toggle.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        returnToMail(app)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        XCTAssertFalse(result.exists || app.staticTexts["mail-technical-id"].exists)
    }

    @MainActor func testInlineReadingRequiresSelectionAndClearsOnBackground() throws {
        let app = launchReadOnlyFixture(inlineReading: true)
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let plain = app.staticTexts["mail-reader-body"]
        let slot = app.buttons["mail-inline-slot-0"]
        let picture = app.descendants(matching: .any)["mail-inline-image"].firstMatch
        let check = app.buttons["Check embedded images"]
        XCTAssertTrue(plain.waitForExistence(timeout: 8))
        XCTAssertFalse(slot.exists || picture.exists)
        XCTAssertTrue(check.isHittable)
        check.tap()
        XCTAssertTrue(slot.waitForExistence(timeout: 8))
        XCTAssertEqual(slot.label, "View image 1 · PNG")
        XCTAssertEqual(app.staticTexts["mail-formatted-body"].label, "Library card\n[▧ 1]")
        XCTAssertFalse(plain.exists || picture.exists || app.links.firstMatch.exists || app.webViews.firstMatch.exists)
        XCTAssertTrue(slot.isHittable)
        slot.tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 8))
        XCTAssertEqual(picture.label, "Embedded image 1")
        XCTAssertFalse(slot.exists || app.links.firstMatch.exists || app.webViews.firstMatch.exists)
        app.buttons["Show plain text"].tap()
        XCTAssertTrue(plain.waitForExistence(timeout: 5))
        XCTAssertFalse(picture.exists || slot.exists)
        check.tap()
        XCTAssertTrue(slot.waitForExistence(timeout: 5))
        slot.tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(plain.waitForExistence(timeout: 8))
        XCTAssertFalse(picture.exists || slot.exists || app.staticTexts["mail-formatted-body"].exists)
    }

    @MainActor func testInlineTamperKeepsPlainBody() {
        let app = launchReadOnlyFixture(tamper: true, inlineReading: true)
        let first = app.buttons["Your library hold is ready"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        let check = app.buttons["Check embedded images"]
        XCTAssertTrue(check.waitForExistence(timeout: 8))
        check.tap()
        let slot = app.buttons["mail-inline-slot-0"]
        XCTAssertTrue(slot.waitForExistence(timeout: 8))
        slot.tap()
        XCTAssertTrue(app.staticTexts["Embedded images unavailable. Showing plain text."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["mail-inline-image"].firstMatch.exists || slot.exists)
        XCTAssertEqual(app.staticTexts["mail-reader-body"].label, "The book is at the front desk through Sunday.")
    }

    @MainActor func testStructuredReadingIsInertAndClearsOnBackground() throws {
        let app = launchReadOnlyFixture(structured: true)
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let plain = app.staticTexts["mail-reader-body"]
        let formatted = app.staticTexts["mail-formatted-body"]
        let show = app.buttons["Show formatted text"]
        XCTAssertTrue(plain.waitForExistence(timeout: 10))
        XCTAssertFalse(formatted.exists)
        XCTAssertTrue(show.isHittable)
        show.tap()
        XCTAssertTrue(formatted.waitForExistence(timeout: 10))
        XCTAssertEqual(formatted.label, "Weekly plan\n1. Draft\n  • Notes\n2. Review\n› Check\nlet x = 1\nDay │ Task\nMon │ Read\n[▧ Agenda]")
        XCTAssertFalse(plain.exists || app.links.firstMatch.exists || app.webViews.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Images and links are disabled."].exists)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(plain.waitForExistence(timeout: 10))
        XCTAssertEqual(plain.label, "The book is at the front desk through Sunday.")
        XCTAssertTrue(show.isHittable)
        XCTAssertFalse(formatted.exists)
    }

    @MainActor func testStructuredReadingDoesNotFollowSelection() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad split view")
        let app = launchReadOnlyFixture(structured: true)
        let more = app.buttons["Load more messages"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let second = app.buttons["Second test message"]
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        let first = app.buttons["Your library hold is ready"]
        first.tap()
        let show = app.buttons["Show formatted text"]
        XCTAssertTrue(show.waitForExistence(timeout: 10))
        show.tap()
        let formatted = app.staticTexts["mail-formatted-body"]
        XCTAssertTrue(formatted.waitForExistence(timeout: 8))
        XCTAssertTrue(second.isHittable)
        second.tap()
        let plain = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(plain.waitForExistence(timeout: 10))
        XCTAssertEqual(plain.label, "Your second test message is ready.")
        XCTAssertFalse(formatted.exists || show.exists)
        first.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 10))
        XCTAssertEqual(plain.label, "The book is at the front desk through Sunday.")
        XCTAssertFalse(formatted.exists)
    }

    @MainActor func testExplicitFormattedInboundAndAttachmentMetadata() {
        let app = launchReadOnlyFixture()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let plain = app.staticTexts["mail-reader-body"]
        let formatted = app.staticTexts["mail-formatted-body"]
        XCTAssertTrue(plain.waitForExistence(timeout: 8))
        XCTAssertFalse(formatted.exists)
        XCTAssertEqual(plain.label, "The book is at the front desk through Sunday.")
        let show = app.buttons["Show formatted text"]
        XCTAssertTrue(show.isHittable)
        show.tap()
        XCTAssertTrue(formatted.waitForExistence(timeout: 8))
        XCTAssertEqual(formatted.label, "Pickup & hours")
        XCTAssertFalse(plain.exists || app.links.firstMatch.exists || app.webViews.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Images and links are disabled."].exists)
        XCTAssertEqual(app.staticTexts["attachment-media-type"].label, "text/plain")
        XCTAssertTrue(app.staticTexts["Inline attachment"].exists)
        XCTAssertTrue(app.staticTexts["library-note.txt"].exists)
        app.buttons["Show plain text"].tap()
        XCTAssertTrue(plain.waitForExistence(timeout: 8))
        XCTAssertEqual(plain.label, "The book is at the front desk through Sunday.")
        XCTAssertFalse(formatted.exists)
        XCTAssertTrue(show.isHittable)
    }

    @MainActor func testIdentityCountsPreserveGlobalUnread() {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        let inbox = app.buttons["Inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 8))
        XCTAssertEqual(inbox.value as? String, "1 unread")
        let counts = app.buttons["drawer-counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 8))
        if !counts.isHittable { app.swipeUp() }
        counts.tap()
        let domain = app.buttons["books.invalid"]
        XCTAssertTrue(domain.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        let unread = app.descendants(matching: .any)["identity-unread"]
        XCTAssertFalse(unread.exists)
        domain.tap()
        XCTAssertTrue(unread.waitForExistence(timeout: 8))
        XCTAssertEqual(unread.label, "Unread")
        XCTAssertEqual(unread.value as? String, "7")
        XCTAssertEqual(app.descendants(matching: .any)["identity-inbox"].value as? String, "16")
        app.buttons["Back to identities"].tap()
        let address = app.buttons["desk@books.invalid"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertFalse(unread.exists)
        address.tap()
        XCTAssertTrue(unread.waitForExistence(timeout: 8))
        XCTAssertEqual(unread.value as? String, "0")
        app.buttons["Refresh counts"].tap()
        XCTAssertTrue(unread.waitForExistence(timeout: 8))
        XCTAssertEqual(unread.value as? String, "0")
        XCTAssertTrue(app.staticTexts["desk@books.invalid"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Load more messages"].exists)
        drawer.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 8))
        XCTAssertEqual(inbox.value as? String, "1 unread")
    }

    @MainActor func testIdentityLabelsKeepMembershipAndFilterAcrossSearch() throws {
        let app = launchReadOnlyFixture(identityProof: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        let counts = app.buttons["drawer-counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 8))
        if !counts.isHittable { app.swipeUp() }
        counts.tap()
        let domain = app.buttons["example.test"]
        XCTAssertTrue(domain.waitForExistence(timeout: 8))
        domain.tap()
        let labels = app.buttons["identity-labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 8))
        labels.tap()
        let travel = app.buttons["Travel"]
        XCTAssertTrue(travel.waitForExistence(timeout: 8))
        travel.tap()
        let subject = app.staticTexts["Alpha incident"]
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        let name = app.staticTexts["identity-label-name"]
        XCTAssertEqual(name.label, "Travel")
        XCTAssertTrue(app.staticTexts["example.test"].exists)
        XCTAssertFalse(app.buttons["identity-read-text"].exists || app.buttons["identity-search-verify"].exists)
        let filter = app.buttons["identity-label-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 8))
        filter.tap()
        app.buttons["Starred"].tap()
        let draft = app.staticTexts["Draft alert"]
        XCTAssertTrue(app.staticTexts["Inbound alert"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        app.buttons["identity-search"].tap()
        let field = app.textFields["search-criterion-subject"]
        _ = try XCTUnwrap(revealFormElement(app, field) ? field : nil)
        field.tap()
        field.typeText("alert")
        app.buttons["identity-search-apply"].tap()
        let applied = app.staticTexts["identity-applied-query"]
        XCTAssertTrue(applied.waitForExistence(timeout: 8))
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertEqual(applied.label, #"subject:"alert""#)
        XCTAssertEqual(app.staticTexts.matching(identifier: "starred-origin").allElementsBoundByIndex.map(\.label), ["Drafts"])
        XCTAssertFalse(subject.exists || app.buttons["identity-read-text"].exists || app.buttons["identity-search-verify"].exists)
        app.buttons["identity-search-clear"].tap()
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        XCTAssertTrue(draft.exists)
        XCTAssertFalse(applied.exists || app.staticTexts["Inbound alert"].exists)
        XCTAssertEqual(name.label, "Travel")
        app.buttons["Back to labels"].tap()
        XCTAssertTrue(travel.waitForExistence(timeout: 8))
        app.buttons["Back to counts"].tap()
        XCTAssertTrue(labels.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["example.test"].exists)
    }

    @MainActor func testIdentityStarredPreservesScopeAcrossSearchAndClear() throws {
        let app = launchReadOnlyFixture(identityProof: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        let counts = app.buttons["drawer-counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 8))
        if !counts.isHittable { app.swipeUp() }
        counts.tap()
        let domain = app.buttons["example.test"]
        XCTAssertTrue(domain.waitForExistence(timeout: 8))
        domain.tap()
        let star = app.buttons["identity-starred"]
        XCTAssertTrue(star.waitForExistence(timeout: 8))
        XCTAssertEqual(star.value as? String, "5")
        if !star.isHittable { app.swipeUp() }
        star.tap()
        let original = app.staticTexts["Alpha incident"]
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Starred messages across folders. Summaries only."].exists)
        XCTAssertTrue(app.navigationBars["Starred"].exists)
        XCTAssertTrue(app.staticTexts["example.test"].exists)
        XCTAssertFalse(app.buttons["identity-read-text"].exists || app.buttons["identity-search-verify"].exists)
        app.buttons["identity-search"].tap()
        let field = app.textFields["search-criterion-subject"]
        _ = try XCTUnwrap(revealFormElement(app, field) ? field : nil)
        field.tap()
        field.typeText("alert")
        app.buttons["identity-search-apply"].tap()
        let applied = app.staticTexts["identity-applied-query"]
        XCTAssertTrue(applied.waitForExistence(timeout: 8))
        XCTAssertEqual(applied.label, #"subject:"alert""#)
        XCTAssertTrue(app.staticTexts["Draft alert"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Inbound alert"].exists)
        XCTAssertEqual(app.staticTexts.matching(identifier: "starred-origin").allElementsBoundByIndex.map(\.label),
                       ["Inbox", "Drafts"])
        XCTAssertFalse(original.exists || app.buttons["identity-read-text"].exists || app.buttons["identity-search-verify"].exists)
        app.buttons["identity-search-clear"].tap()
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        XCTAssertFalse(applied.exists)
        XCTAssertTrue(app.staticTexts["example.test"].exists)
        app.buttons["Back to counts"].tap()
        XCTAssertTrue(star.waitForExistence(timeout: 8))
        XCTAssertEqual(star.value as? String, "5")
    }

    @MainActor func testIdentitySearchVerifiesTextInSavedDomain() throws {
        try checkIdentitySearch(missing: false)
    }

    @MainActor func testIdentitySearchMissingProofKeepsScope() throws {
        try checkIdentitySearch(missing: true)
    }

    @MainActor private func checkIdentitySearch(missing: Bool) throws {
        let app = launchReadOnlyFixture(unavailableSearch: missing, identityProof: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        let counts = app.buttons["drawer-counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 8))
        if !counts.isHittable { app.swipeUp() }
        counts.tap()
        let domain = app.buttons["example.test"]
        XCTAssertTrue(domain.waitForExistence(timeout: 8))
        domain.tap()
        let inbox = app.buttons["identity-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 8))
        inbox.tap()
        let search = app.buttons["identity-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        let field = app.textFields["search-criterion-subject"]
        _ = try XCTUnwrap(revealFormElement(app, field) ? field : nil)
        field.tap()
        field.typeText("alert")
        app.buttons["identity-search-apply"].tap()
        let verify = app.buttons["identity-search-verify"]
        let applied = app.staticTexts["identity-applied-query"]
        let text = app.staticTexts["identity-plain-text"]
        XCTAssertTrue(verify.waitForExistence(timeout: 8))
        XCTAssertEqual(applied.label, #"subject:"alert""#)
        XCTAssertFalse(text.exists || app.buttons["identity-read-text"].exists)
        verify.tap()
        if missing {
            XCTAssertTrue(app.staticTexts["identity-search-summary-only"].waitForExistence(timeout: 8))
            XCTAssertFalse(text.exists)
        } else {
            XCTAssertTrue(text.waitForExistence(timeout: 8))
            XCTAssertEqual(text.label, "incoming body")
        }
        XCTAssertTrue(app.staticTexts["example.test"].exists)
        XCTAssertFalse(app.buttons["Reply"].exists || app.buttons["Edit locally"].exists || app.webViews.firstMatch.exists)
        app.buttons["Back to messages"].tap()
        XCTAssertTrue(applied.waitForExistence(timeout: 8))
        XCTAssertEqual(applied.label, #"subject:"alert""#)
        XCTAssertTrue(app.staticTexts["Inbound alert"].exists)
        XCTAssertFalse(text.exists || app.buttons["identity-read-text"].exists)
        XCTAssertEqual(verify.exists, !missing)
        app.buttons["identity-search-clear"].tap()
        XCTAssertTrue(applied.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["example.test"].exists)
    }

    @MainActor func testIdentityLabelSearchRetainsCategoryAndClearsOnlyQuery() throws {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        let counts = app.buttons["drawer-counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 8))
        if !counts.isHittable { app.swipeUp() }
        counts.tap()
        app.buttons["books.invalid"].tap()
        let inbox = app.buttons["identity-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 8))
        inbox.tap()
        XCTAssertTrue(app.staticTexts["Rail tickets"].waitForExistence(timeout: 8))
        app.buttons["identity-category"].tap()
        app.buttons["Updates"].tap()
        let original = app.staticTexts["Schedule change"]
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        let search = app.buttons["identity-search"]
        search.tap()
        let apply = app.buttons["identity-search-apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 6))
        XCTAssertFalse(apply.isEnabled)
        let label = app.textFields["search-criterion-label"]
        _ = try XCTUnwrap(revealFormElement(app, label) ? label : nil)
        label.tap()
        label.typeText("Travel")
        let match = app.staticTexts["Gate changed"]
        XCTAssertFalse(match.exists)
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        let query = app.staticTexts["identity-applied-query"]
        XCTAssertEqual(query.label, #"label:"Travel""#)
        XCTAssertTrue(app.staticTexts["books.invalid"].exists && app.staticTexts["Travel"].exists)
        XCTAssertFalse(original.exists || app.buttons["identity-read-text"].exists)
        app.buttons["Refresh messages"].tap()
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        XCTAssertEqual(query.label, #"label:"Travel""#)
        app.buttons["identity-search-clear"].tap()
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        XCTAssertFalse(query.exists || match.exists || app.staticTexts["Rail tickets"].exists)
    }

    @MainActor func testIdentityMailPagesStayInSelectedScope() {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        let counts = app.buttons["drawer-counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 8))
        if !counts.isHittable { app.swipeUp() }
        counts.tap()
        app.buttons["books.invalid"].tap()
        let inbox = app.buttons["identity-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Rail tickets"].exists)
        inbox.tap()
        let first = app.staticTexts["Rail tickets"]
        let second = app.staticTexts["Museum hours"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["books.invalid"].exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        // The background Owner mailbox has the same paging label on iPad.
        let lists = app.collectionViews.containing(.staticText, identifier: "Rail tickets")
        XCTAssertEqual(lists.count, 1)
        let more = lists.element.buttons["Load more messages"]
        XCTAssertTrue(more.isHittable)
        more.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        let action = app.buttons["identity-read-text"]
        let body = app.staticTexts["identity-plain-text"]
        XCTAssertFalse(body.exists)
        XCTAssertTrue(action.isHittable)
        action.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "<b>Admit two</b>")
        XCTAssertTrue(app.staticTexts["books.invalid"].exists && first.exists)
        XCTAssertFalse(second.exists || app.staticTexts["Hidden synthetic content"].exists)
        app.buttons["Back to messages"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue(first.exists && !body.exists)
        app.buttons["Refresh messages"].tap()
        XCTAssertTrue(second.waitForNonExistence(timeout: 8))
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        let category = app.buttons["identity-category"]
        category.tap()
        app.buttons["Updates"].tap()
        let update = app.staticTexts["Schedule change"]
        XCTAssertTrue(update.waitForExistence(timeout: 8))
        XCTAssertFalse(first.exists || second.exists)
        app.buttons["Refresh messages"].tap()
        XCTAssertTrue(update.waitForExistence(timeout: 8))
        category.tap()
        // On iPad the Inbox control can remain in the hierarchy underneath this menu.
        let all = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier != %@", "All categories", "inbox-category"
        ))
        XCTAssertTrue(all.element.waitForExistence(timeout: 5))
        XCTAssertEqual(all.count, 1)
        XCTAssertTrue(all.element.isHittable)
        all.element.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertFalse(update.exists || second.exists)
        app.buttons["Back to counts"].tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 8))
        XCTAssertEqual(inbox.value as? String, "16")
        app.buttons["Back to identities"].tap()
        app.buttons["desk@books.invalid"].tap()
        app.buttons["identity-sent"].tap()
        XCTAssertTrue(app.staticTexts["Sent itinerary"].waitForExistence(timeout: 8))
        XCTAssertFalse(category.exists)
        XCTAssertTrue(app.staticTexts["desk@books.invalid"].exists)
        XCTAssertFalse(first.exists || second.exists || app.staticTexts["Hidden synthetic content"].exists)
        XCTAssertFalse(action.exists || body.exists)
        app.buttons["Back to counts"].tap()
        app.buttons["identity-drafts"].tap()
        XCTAssertTrue(app.staticTexts["Arrival time"].waitForExistence(timeout: 8))
        XCTAssertFalse(body.exists)
        action.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "<i>Arriving at noon</i>")
        XCTAssertTrue(app.staticTexts["desk@books.invalid"].exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        app.buttons["Back to messages"].tap()
        XCTAssertTrue(action.waitForExistence(timeout: 8))
        XCTAssertFalse(body.exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Load more messages"].exists)
        drawer.tap()
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
    }

    @MainActor func testProtectionListsRemainSeparateAndReadOnly() throws {
        let app = try launchEditableFixture()
        let rules = app.buttons["Blocked senders"]
        XCTAssertTrue(revealFormElement(app, rules))
        let blocked = app.staticTexts["sample@updates.invalid"]
        let recent = app.staticTexts["Recent notice"]
        let older = app.staticTexts["Older notice"]
        XCTAssertFalse(blocked.exists || recent.exists)
        rules.tap()
        XCTAssertTrue(blocked.waitForExistence(timeout: 8))
        XCTAssertFalse(recent.exists || app.buttons["Unblock"].exists || app.buttons["Remove"].exists)
        app.buttons["Refresh list"].tap()
        XCTAssertTrue(blocked.waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        XCTAssertTrue(blocked.waitForNonExistence(timeout: 8))
        let quarantine = app.buttons["Quarantined mail"]
        XCTAssertTrue(revealFormElement(app, quarantine))
        quarantine.tap()
        XCTAssertTrue(recent.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Desk <desk@example.invalid>"].exists)
        XCTAssertFalse(app.staticTexts["Hidden quarantine text"].exists || app.buttons["Release"].exists)
        XCTAssertFalse(blocked.exists || older.exists)
        let next = app.buttons["Next page"]
        let previous = app.buttons["Previous page"]
        XCTAssertFalse(previous.isEnabled)
        next.tap()
        XCTAssertTrue(older.waitForExistence(timeout: 8))
        XCTAssertFalse(recent.exists || next.isEnabled)
        previous.tap()
        XCTAssertTrue(recent.waitForExistence(timeout: 8))
        XCTAssertFalse(older.exists)
        next.tap()
        XCTAssertTrue(older.waitForExistence(timeout: 8))
        app.buttons["Refresh list"].tap()
        XCTAssertTrue(recent.waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        XCTAssertTrue(recent.waitForNonExistence(timeout: 8))
        selectWorkspaceTab(app, "Mail")
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
    }

    @MainActor func testDeliveryIssueChangesRequireConfirmation() throws {
        let app = try launchEditableFixture()
        selectWorkspaceTab(app, "Mail")
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        app.buttons["drawer-notices"].tap()
        let acknowledge = app.buttons["Acknowledge"]
        XCTAssertTrue(acknowledge.waitForExistence(timeout: 8))
        acknowledge.tap()
        let alert = app.alerts["Change this delivery issue?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Book delivery")).count > 0)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(acknowledge.isHittable)
        XCTAssertFalse(app.buttons["Reopen"].exists)
        acknowledge.tap()
        alert.buttons["Confirm acknowledgement"].tap()
        XCTAssertTrue(app.staticTexts["Confirmed in History as acknowledged."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Book delivery"].exists)
        XCTAssertFalse(acknowledge.exists)
        app.buttons["Reopen"].tap()
        alert.buttons["Confirm reopening"].tap()
        XCTAssertTrue(app.staticTexts["Confirmed in Pending as open."].waitForExistence(timeout: 8))
        XCTAssertTrue(acknowledge.exists)
        XCTAssertFalse(app.buttons["Reopen"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
    }

    @MainActor func testOwnerAIOverviewRefreshAndPrivacy() throws {
        let app = launchReadOnlyFixture()
        let message = app.buttons["Your library hold is ready"]
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        selectWorkspaceTab(app, "Settings")
        let link = app.buttons["owner-ai-overview"]
        _ = try XCTUnwrap(revealFormElement(app, link) ? link : nil)
        link.tap()
        let on = app.staticTexts["AI switch is on"]
        XCTAssertTrue(on.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Workspace settings"].exists)
        XCTAssertTrue(app.staticTexts["Enabled providers, 2"].exists)
        XCTAssertTrue(app.staticTexts["Round robin"].exists)
        XCTAssertTrue(app.staticTexts["Largest input limit in characters, 800"].exists)
        let hidden = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Hidden synthetic content", "00000000-")
        XCTAssertFalse(app.descendants(matching: .any).matching(hidden).firstMatch.exists)
        XCTAssertFalse(app.buttons["Save"].exists || app.buttons["Test connection"].exists)
        app.buttons["Refresh AI overview"].tap()
        XCTAssertTrue(app.staticTexts["AI switch is off"].waitForExistence(timeout: 8))
        XCTAssertFalse(on.exists || app.staticTexts["Round robin"].exists)
        XCTAssertTrue(app.staticTexts["Server settings"].exists)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        app.buttons["open-mailbox-drawer"].tap()
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
    }

    @MainActor func testOwnerAuditShowsOnlySummariesAndKeepsMailbox() throws {
        let app = launchReadOnlyFixture()
        let message = app.buttons["Your library hold is ready"]
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        selectWorkspaceTab(app, "Settings")
        let link = app.buttons["owner-audit"]
        _ = try XCTUnwrap(revealFormElement(app, link) ? link : nil)
        link.tap()
        XCTAssertTrue(app.staticTexts["MCP enabled"].waitForExistence(timeout: 8))
        let successful = app.staticTexts["Successful calls, 20"]
        XCTAssertTrue(successful.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Access denied, 0"].exists)
        let older = app.buttons["Older activity"]
        _ = try XCTUnwrap(revealFormElement(app, older) ? older : nil)
        older.tap()
        XCTAssertTrue(app.staticTexts["Access denied, 1"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Successful calls, 0"].exists)
        XCTAssertFalse(older.exists || successful.exists)
        let active = app.staticTexts["Active grants, 1"]
        _ = try XCTUnwrap(revealFormElement(app, active, requireHittable: false) ? active : nil)
        let scope = app.staticTexts["Mail metadata"]
        _ = try XCTUnwrap(revealFormElement(app, scope, requireHittable: false) ? scope : nil)
        let privateText = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Hidden synthetic content", "00000000-")
        XCTAssertFalse(app.descendants(matching: .any).matching(privateText).firstMatch.exists)
        XCTAssertFalse(app.buttons["Revoke"].exists || app.buttons["Connect"].exists)
        app.buttons["Latest activity"].tap()
        XCTAssertTrue(revealFormElement(app, successful, towardBottom: false, requireHittable: false))
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        app.buttons["open-mailbox-drawer"].tap()
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
    }

    @MainActor func testSavedSenderDisclosureStaysWithOneAddress() throws {
        let app = launchReadOnlyFixture()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        selectWorkspaceTab(app, "Settings")
        let link = app.buttons["routing-status"]
        _ = try XCTUnwrap(revealFormElement(app, link) ? link : nil)
        link.tap()
        XCTAssertTrue(app.staticTexts["books.invalid"].waitForExistence(timeout: 8))
        app.buttons["Addresses"].tap()
        let details = app.buttons["saved-sender-details"]
        let show = app.buttons["saved-sender-signature"]
        let name = app.staticTexts["Library team"]
        let signature = app.staticTexts["<b>Library hours</b>"]
        _ = try XCTUnwrap(revealFormElement(app, details) ? details : nil)
        XCTAssertFalse(name.exists || signature.exists || show.exists)
        details.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        let flag = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ AND value == %@", "Default sender", "No")
        ).firstMatch
        XCTAssertTrue(flag.exists)
        _ = try XCTUnwrap(revealFormElement(app, show) ? show : nil)
        XCTAssertFalse(signature.exists || app.staticTexts["Hidden synthetic content"].exists)
        show.tap()
        XCTAssertTrue(signature.waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists || app.staticTexts["Former team"].exists)
        show.tap()
        XCTAssertTrue(signature.waitForNonExistence(timeout: 5))
        XCTAssertTrue(name.exists)
        show.tap()
        XCTAssertTrue(signature.waitForExistence(timeout: 5))
        app.buttons["Refresh saved status"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertFalse(signature.exists || show.exists)
        XCTAssertTrue(details.waitForExistence(timeout: 8))
        details.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertFalse(signature.exists)
        details.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        app.buttons["address-state-filter"].tap()
        app.buttons["Deleted"].tap()
        XCTAssertTrue(app.staticTexts["old@books.invalid"].waitForExistence(timeout: 5))
        XCTAssertFalse(details.exists || name.exists || signature.exists || app.staticTexts["Former team"].exists)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
    }

    @MainActor func testSavedRoutingFiltersAndRefreshWithoutMailboxChanges() throws {
        let app = launchReadOnlyFixture()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        selectWorkspaceTab(app, "Settings")
        let link = app.buttons["routing-status"]
        _ = try XCTUnwrap(revealFormElement(app, link) ? link : nil)
        link.tap()
        func status(_ title: String, _ value: String) -> XCUIElement {
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@ AND value == %@", title, value)
            ).firstMatch
        }
        XCTAssertTrue(app.staticTexts["books.invalid"].waitForExistence(timeout: 8))
        XCTAssertTrue(status("Catch-all target", "External").exists)
        XCTAssertTrue(status("Resend sending", "Disabled").exists)
        app.buttons["Refresh saved status"].tap()
        XCTAssertTrue(status("Resend sending", "Enabled").waitForExistence(timeout: 8))
        XCTAssertFalse(status("Resend sending", "Disabled").exists)
        app.buttons["Addresses"].tap()
        let desk = app.staticTexts["desk@books.invalid"]
        let old = app.staticTexts["old@books.invalid"]
        XCTAssertTrue(desk.waitForExistence(timeout: 5))
        XCTAssertFalse(old.exists)
        XCTAssertTrue(status("Route", "Imported").exists)
        XCTAssertTrue(status("Sending switch", "Disabled").exists)
        app.buttons["address-state-filter"].tap()
        app.buttons["Deleted"].tap()
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        XCTAssertFalse(desk.exists)
        XCTAssertTrue(status("Route", "Deleted").exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists || app.buttons["Delete"].exists)
        let find = app.textFields["Find a domain or email"]
        find.tap()
        find.typeText("desk")
        XCTAssertTrue(app.staticTexts["No matching addresses."].waitForExistence(timeout: 5))
        app.buttons["Clear search"].tap()
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        find.tap()
        find.typeText("\n")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.buttons["open-mailbox-drawer"].tap()
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
    }

    @MainActor func testDeliveryStatisticsReuseSnapshotAndRefresh() {
        let app = launchReadOnlyFixture()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        selectWorkspaceTab(app, "Settings")
        let link = app.buttons["delivery-statistics"]
        guard revealFormElement(app, link) else { return }
        link.tap()
        let failed = app.staticTexts["Failed or suppressed, 4"]
        XCTAssertTrue(failed.waitForExistence(timeout: 8))
        for label in ["Queued or submitting, 5", "Submitting without updates for 15+ min, 2",
                      "Delayed, 3", "Bounced, 1", "Complaint reported, 0"] {
            XCTAssertTrue(app.staticTexts[label].exists, label)
        }
        XCTAssertFalse(app.buttons["Retry"].exists)
        let refresh = app.buttons["Refresh statistics"]
        guard revealFormElement(app, refresh) else { return }
        refresh.tap()
        XCTAssertTrue(app.staticTexts["Failed or suppressed, 2"].waitForExistence(timeout: 8))
        XCTAssertFalse(failed.exists)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        app.buttons["open-mailbox-drawer"].tap()
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
    }

    @MainActor func testDeliveryIssueViewsAreExplicitAndReadOnly() {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        drawer.tap()
        let notices = app.buttons["drawer-notices"]
        XCTAssertTrue(notices.waitForExistence(timeout: 8))
        let first = app.staticTexts["Book delivery"]
        XCTAssertFalse(first.exists)
        notices.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Hidden provider text"].exists)
        app.buttons["Load more issues"].tap()
        let second = app.staticTexts["Desk delivery"]
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue(first.exists)
        app.buttons["History"].tap()
        let earlier = app.staticTexts["Earlier delivery"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 8))
        XCTAssertFalse(first.exists || second.exists)
        app.buttons["issue-kind"].tap()
        app.buttons["Bounced"].tap()
        let bounced = app.staticTexts["Earlier bounce"]
        XCTAssertTrue(bounced.waitForExistence(timeout: 8))
        XCTAssertFalse(earlier.exists)
        XCTAssertTrue(app.staticTexts["All pending issues, 2"].exists)
        XCTAssertFalse(app.buttons["Retry"].exists || app.buttons["Acknowledge"].exists)
        app.buttons["Refresh issues"].tap()
        XCTAssertTrue(bounced.waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        XCTAssertTrue(bounced.waitForNonExistence(timeout: 8))
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Load more messages"].exists)
        drawer.tap()
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
    }

    @MainActor func testTrashFiltersLoadedPagesAndDiscardsOldDetails() throws {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        app.buttons["drawer-trash"].tap()
        let first = app.staticTexts["Library return"]
        let sent = app.staticTexts["Ticket order"]
        let draft = app.staticTexts["Museum proposal"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(sent.exists)
        let folder = app.buttons["trash-folder"]
        // The iPad tab bar also exposes Drafts while the picker menu is open.
        let choices = app.collectionViews.cells.buttons
        folder.tap()
        choices["Drafts"].tap()
        let empty = app.staticTexts["No matches in loaded Trash."]
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertFalse(first.exists || sent.exists || draft.exists || app.staticTexts["Trash is empty."].exists)
        let more = app.buttons["Load more deleted mail"]
        _ = try XCTUnwrap(revealFormElement(app, more) ? more : nil)
        more.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertFalse(sent.exists || first.exists || more.exists)
        app.buttons["trash-flag"].tap()
        choices["Unread"].tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        app.buttons["trash-flag"].tap()
        choices["Starred"].tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        let details = app.buttons["trash-item-details"]
        details.tap()
        XCTAssertTrue(app.staticTexts["Draft"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["private@example.invalid"].exists || app.staticTexts["Hidden synthetic content"].exists)
        app.buttons["trash-reset"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(sent.exists && draft.exists)
        let subject = app.textFields["trash-subject"]
        subject.tap()
        subject.typeText("library\n")
        XCTAssertTrue(sent.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.exists && !draft.exists)
        details.tap()
        let inbound = app.staticTexts["Inbound message"]
        XCTAssertTrue(inbound.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Restore"].exists || app.buttons["Delete"].exists)
        app.buttons["Refresh Trash"].tap()
        XCTAssertTrue(inbound.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(more.exists && !sent.exists && !draft.exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 8))
        drawer.tap()
        app.buttons["drawer-trash"].tap()
        XCTAssertTrue(sent.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["trash-reset"].exists || inbound.exists)
    }

    @MainActor private func openEligibleTrash(_ app: XCUIApplication) {
        for name in ["open-mailbox-drawer", "drawer-trash", "Restorable items"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            if name == "Restorable items" { XCTAssertTrue(app.staticTexts["Library return"].waitForExistence(timeout: 8)) }
            button.tap()
        }
        XCTAssertTrue(app.staticTexts["Field notes"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["owner@example.test"].exists)
        XCTAssertTrue(app.staticTexts["Archive"].exists)
    }

    @MainActor func testEligibleTrashIsReadOnlyByDefault() {
        let app = launchReadOnlyFixture(restore: true)
        openEligibleTrash(app)
        XCTAssertTrue(app.staticTexts["Enable mailbox changes in Settings for this session to restore mail."].exists)
        XCTAssertFalse(app.buttons["Review restore"].exists || app.buttons["Confirm restore"].exists)
        app.buttons["Back to Trash"].tap()
        XCTAssertTrue(app.staticTexts["Library return"].waitForExistence(timeout: 8))
    }

    @MainActor func testSingleTrashRestoreCancelAndLostReceipt() throws {
        let app = try launchEditableFixture(restore: true)
        selectWorkspaceTab(app, "Mail")
        openEligibleTrash(app)
        let review = app.buttons["Review restore"]
        XCTAssertTrue(revealFormElement(app, review))
        review.tap()
        let confirm = app.buttons["Confirm restore"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Archive"].exists && app.staticTexts["Field notes"].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        review.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.tap()
        let lookup = app.buttons["Check restore receipt"]
        XCTAssertTrue(lookup.waitForExistence(timeout: 8))
        XCTAssertFalse(confirm.exists || review.exists)
        app.buttons["Back to Trash"].tap()
        XCTAssertTrue(app.staticTexts["Library return"].waitForExistence(timeout: 8))
        app.buttons["Restorable items"].tap()
        XCTAssertTrue(lookup.waitForExistence(timeout: 8))
        lookup.tap()
        XCTAssertTrue(app.staticTexts["Restore confirmed. Refresh the destination to see the current status."].waitForExistence(timeout: 8))
        XCTAssertFalse(confirm.exists || lookup.exists)
        app.buttons["Back to Trash"].tap()
        XCTAssertTrue(app.staticTexts["Library return"].waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["open-mailbox-drawer"].waitForExistence(timeout: 8))
    }

    @MainActor func testExplicitReadOnlyTrashPreservesMailbox() {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        let trash = app.buttons["drawer-trash"]
        XCTAssertTrue(trash.waitForExistence(timeout: 8))
        XCTAssertTrue(trash.isHittable)
        XCTAssertFalse(app.staticTexts["Library return"].exists)
        trash.tap()
        let item = app.staticTexts["Library return"]
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Archive"].exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        XCTAssertFalse(app.buttons["Delete"].exists || app.buttons["Restore"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 8))
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Load more messages"].exists)
    }

    @MainActor func testDraftTextSaveConfirmsAndReconcilesOnlyByLookup() throws {
        let app = launchReadOnlyFixture(versionedDraft: true)
        selectWorkspaceTab(app, "Settings")
        let allow = app.switches["Allow mailbox changes for this session"]
        _ = try XCTUnwrap(revealFormElement(app, allow) ? allow : nil)
        XCTAssertEqual(allow.value as? String, "0")
        allow.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(app, "Drafts")
        let browse = app.buttons["View server drafts"]
        _ = try XCTUnwrap(revealFormElement(app, browse) ? browse : nil)
        browse.tap()
        let row = app.buttons["server-draft-row"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let edit = app.buttons["Edit locally"]
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        edit.tap()
        let subject = app.textFields["local-draft-subject"]
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        subject.tap()
        subject.typeText("[revised]")
        let frozen = try XCTUnwrap(subject.value as? String)
        XCTAssertTrue(frozen.contains("revised"))
        app.buttons["Preview changes"].tap()
        let review = app.buttons["Review server save"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        review.tap()
        let confirm = app.alerts.buttons["Confirm save"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts[frozen].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Check save receipt"].exists || app.staticTexts["blind@example.invalid"].exists)
        review.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.tap()
        let lookup = app.buttons["Check save receipt"]
        XCTAssertTrue(lookup.waitForExistence(timeout: 8))
        XCTAssertFalse(review.exists || app.buttons["Send"].exists)
        XCTAssertTrue(app.staticTexts[frozen].exists)
        lookup.tap()
        XCTAssertTrue(app.staticTexts["The submitted version was saved. Refresh drafts before editing again."].waitForExistence(timeout: 8))
        XCTAssertFalse(review.exists || lookup.exists || app.staticTexts["blind@example.invalid"].exists)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Refresh drafts"].waitForExistence(timeout: 8))
    }

    @MainActor func testStageDraftPreviewReturnsToEditsAndConfirmsDiscard() throws {
        let app = launchReadOnlyFixture(versionedDraft: true)
        selectWorkspaceTab(app, "Drafts")
        let browse = app.buttons["View server drafts"]
        _ = try XCTUnwrap(revealFormElement(app, browse) ? browse : nil)
        browse.tap()
        let row = app.buttons["server-draft-row"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let edit = app.buttons["Edit locally"]
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        edit.tap()
        let preview = app.buttons["Preview changes"]
        let subject = app.textFields["local-draft-subject"]
        let blind = app.staticTexts["blind@example.invalid"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertFalse(preview.isEnabled || blind.exists)
        XCTAssertTrue(app.staticTexts["library@example.invalid"].exists)
        XCTAssertTrue(app.staticTexts["<prev@example.invalid>"].exists)
        app.buttons["Show Bcc"].tap()
        XCTAssertTrue(blind.waitForExistence(timeout: 5))
        subject.tap()
        subject.typeText("[revised]")
        let updated = try XCTUnwrap(subject.value as? String)
        XCTAssertEqual(updated.components(separatedBy: "[revised]").count, 2)
        XCTAssertEqual(updated.replacingOccurrences(of: "[revised]", with: ""), "Library request")
        XCTAssertTrue(preview.isEnabled)
        preview.tap()
        XCTAssertTrue(app.staticTexts[updated].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Opened draft text"].exists)
        XCTAssertFalse(app.buttons["Review server save"].exists)
        app.buttons["Check for conflicts"].tap()
        XCTAssertTrue(app.staticTexts["A newer draft was found."].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Both versions changed the subject differently."].exists)
        XCTAssertTrue(app.staticTexts["Only the server body changed."].exists)
        XCTAssertTrue(app.staticTexts[updated].exists && app.staticTexts["Opened draft text"].exists)
        XCTAssertFalse(app.staticTexts["New draft text"].exists)
        XCTAssertFalse(blind.exists || app.buttons["Send"].exists || app.buttons["Save"].exists)
        app.buttons["Continue editing"].tap()
        XCTAssertTrue(subject.waitForExistence(timeout: 5))
        XCTAssertEqual(subject.value as? String, updated)
        app.buttons["Close"].tap()
        app.buttons["Keep editing"].tap()
        XCTAssertEqual(subject.value as? String, updated)
        app.buttons["Close"].tap()
        app.buttons["Discard local changes"].tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Library request"].exists)
        XCTAssertFalse(app.staticTexts[updated].exists || blind.exists)
    }

    @MainActor func testActiveDraftChecksAndSwitchesWithoutSaving() throws {
        let app = launchReadOnlyFixture(versionedDraft: true)
        selectWorkspaceTab(app, "Drafts")
        let browse = app.buttons["View server drafts"]
        _ = try XCTUnwrap(revealFormElement(app, browse) ? browse : nil)
        browse.tap()
        let row = app.buttons["server-draft-row"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let original = app.staticTexts["Opened draft text"]
        let changed = app.staticTexts["New draft text"]
        let blind = app.staticTexts["blind@example.invalid"]
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        XCTAssertFalse(changed.exists || blind.exists)
        app.buttons["Check for draft updates"].tap()
        let newer = app.buttons["View newer version"]
        XCTAssertTrue(newer.waitForExistence(timeout: 8))
        XCTAssertTrue(original.exists)
        XCTAssertFalse(changed.exists)
        app.buttons["Show Bcc"].tap()
        XCTAssertTrue(blind.waitForExistence(timeout: 5))
        newer.tap()
        XCTAssertTrue(changed.waitForExistence(timeout: 5))
        XCTAssertFalse(original.exists || blind.exists)
        XCTAssertTrue(app.staticTexts["New request"].exists)
        app.buttons["Show Bcc"].tap()
        XCTAssertTrue(blind.waitForExistence(timeout: 5))
        app.buttons["Return to opened version"].tap()
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        XCTAssertFalse(changed.exists || blind.exists || app.buttons["Save"].exists || app.buttons["Send"].exists)
        app.buttons["Back to drafts"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(original.exists || changed.exists || blind.exists)
    }

    @MainActor func testDraftRecipientsConcealBlindCopiesOnEachVisit() throws {
        let app = launchReadOnlyFixture()
        selectWorkspaceTab(app, "Drafts")
        let browse = app.buttons["View server drafts"]
        _ = try XCTUnwrap(revealFormElement(app, browse) ? browse : nil)
        browse.tap()
        let row = app.buttons["server-draft-row"]
        let blind = "private-copy@example.invalid"
        let leak = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@ OR identifier CONTAINS %@", blind, blind, blind)
        let exposed = app.descendants(matching: .any).matching(leak)
        for index in 0..<2 {
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            XCTAssertFalse(exposed.firstMatch.exists)
            row.tap()
            let body = app.staticTexts["<b>Reserve the book</b>"]
            XCTAssertTrue(body.waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts["desk@example.invalid"].exists)
            XCTAssertTrue(app.staticTexts["next@example.invalid"].exists)
            XCTAssertTrue(app.staticTexts["team@example.invalid"].exists)
            let show = app.buttons["Show Bcc"]
            XCTAssertTrue(show.isHittable)
            XCTAssertFalse(exposed.firstMatch.exists)
            XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists || app.webViews.firstMatch.exists)
            show.tap()
            XCTAssertTrue(app.staticTexts[blind].waitForExistence(timeout: 5))
            if index == 0 {
                app.buttons["Hide Bcc"].tap()
                XCTAssertTrue(show.waitForExistence(timeout: 5))
                XCTAssertFalse(exposed.firstMatch.exists)
                show.tap()
                XCTAssertTrue(app.staticTexts[blind].waitForExistence(timeout: 5))
            }
            app.buttons["Back to drafts"].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            XCTAssertFalse(exposed.firstMatch.exists)
        }
        app.buttons["Done"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["New plain-text draft"].exists)
    }

    @MainActor func testDraftSearchBySubjectAndStarKeepsReadOnlyScope() throws {
        try checkDraftSearch(missing: false)
    }

    @MainActor func testDraftSearchWithoutProofKeepsSummary() throws {
        try checkDraftSearch(missing: true)
    }

    @MainActor private func checkDraftSearch(missing: Bool) throws {
        let app = launchReadOnlyFixture(unavailableSearch: missing)
        selectWorkspaceTab(app, "Drafts")
        let browse = app.buttons["View server drafts"]
        _ = try XCTUnwrap(revealFormElement(app, browse) ? browse : nil)
        browse.tap()
        let search = app.buttons["draft-search"]
        let row = app.buttons["server-draft-row"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        search.tap()
        let star = app.switches["draft-search-starred"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 8))
        star.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let subject = app.textFields["search-criterion-subject"]
        XCTAssertTrue(subject.isHittable)
        subject.tap()
        subject.typeText("Library")
        app.buttons["draft-search-apply"].tap()
        let applied = app.staticTexts["draft-applied-query"]
        XCTAssertTrue(applied.waitForExistence(timeout: 8))
        XCTAssertEqual(applied.label, #"subject:"Library""#)
        XCTAssertTrue(app.staticTexts["draft-applied-star"].exists)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let blind = "blind@example.invalid"
        let leak = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@ OR identifier CONTAINS %@", blind, blind, blind)
        let exposed = app.descendants(matching: .any).matching(leak)
        let verify = app.buttons["draft-search-verify"]
        let text = app.staticTexts["draft-search-text"]
        XCTAssertTrue(verify.waitForExistence(timeout: 8))
        XCTAssertFalse(text.exists)
        XCTAssertFalse(app.staticTexts["<b>Reserve the book</b>"].exists)
        XCTAssertFalse(app.buttons["Show Bcc"].exists)
        XCTAssertFalse(exposed.firstMatch.exists)
        verify.tap()
        if missing {
            XCTAssertTrue(app.staticTexts["draft-search-summary-only"].waitForExistence(timeout: 8))
            XCTAssertFalse(text.exists)
            XCTAssertFalse(app.staticTexts["<b>Reserve the book</b>"].exists)
        } else {
            XCTAssertTrue(text.waitForExistence(timeout: 8))
            XCTAssertEqual(text.label, "<b>Reserve the book</b>")
        }
        XCTAssertFalse(verify.exists)
        XCTAssertFalse(app.buttons["Show Bcc"].exists)
        XCTAssertFalse(exposed.firstMatch.exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.buttons["Edit locally"].exists)
        XCTAssertFalse(app.buttons["Check for draft updates"].exists)
        app.buttons["Back to drafts"].tap()
        XCTAssertTrue(applied.waitForExistence(timeout: 8))
        XCTAssertFalse(text.exists)
        search.tap()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(applied.waitForExistence(timeout: 8))
        app.buttons["draft-search-clear"].tap()
        XCTAssertTrue(applied.waitForNonExistence(timeout: 8))
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["draft-applied-star"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["New plain-text draft"].exists)
    }

    @MainActor func testExplicitActiveDraftReaderWithoutEdits() {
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
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText("synthetic-only")
        app.buttons["Connect"].tap()
        selectWorkspaceTab(app, "Drafts")
        let browse = app.buttons["View server drafts"]
        guard revealFormElement(app, browse) else { return }
        XCTAssertFalse(app.buttons["server-draft-row"].exists)
        browse.tap()
        let row = app.buttons["server-draft-row"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("Library request"))
        XCTAssertTrue(row.isHittable)
        row.tap()
        let text = app.staticTexts["<b>Reserve the book</b>"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["hidden HTML"].exists || app.webViews.firstMatch.exists)
        app.buttons["Back to drafts"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(text.exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["New plain-text draft"].exists)
    }

    @MainActor private func launchEditableFixture(audit: Bool = false, inboxSearch: Bool = false, missingKey: Bool = false,
                                                  paging: Bool = false, restore: Bool = false,
                                                  verified: Bool = false, organize: Bool = false,
                                                  composition: Bool = false, createExpiry: UUID? = nil, draftFiles: Bool = false,
                                                  enableChanges: Bool = true, singleReply: Bool = false, readerReply: Bool = false, historicalReply: Bool = false,
                                                  draftPreview: Bool = false, unifiedCompose: Bool = false, forwardCopy: Bool = false, realSend: String? = nil, adoptedFiles: Bool = false, failedRecovery: Bool = false) throws -> XCUIApplication {
        let app = XCUIApplication()
        if singleReply { app.launchArguments.append("--fixture-single-reply") }
        if readerReply { app.launchArguments.append("--fixture-reader-reply") }
        if historicalReply { app.launchArguments.append("--fixture-historical-reply") }
        if unifiedCompose { app.launchArguments.append("--fixture-unified-compose") }
        if forwardCopy { app.launchArguments.append("--fixture-forward-copy") }
        if adoptedFiles { app.launchArguments.append("--fixture-adopted-draft-files") }
        if failedRecovery { app.launchArguments.append("--fixture-failed-recovery") }
        if let realSend {
            app.launchArguments += ["--fixture-real-send-v2",UUID().uuidString]
            if !realSend.isEmpty { app.launchArguments.append(realSend) }
        }
        if composition { app.launchArguments.append("--fixture-composition") }
        if draftFiles { app.launchArguments.append("--fixture-draft-files") }
        if draftPreview { app.launchArguments.append("--fixture-draft-files-preview") }
        if let createExpiry { app.launchArguments += ["--fixture-create-401",createExpiry.uuidString] }
        if organize { app.launchArguments.append("--fixture-organization") }
        if verified { app.launchArguments.append("--fixture-verified-collection") }
        if restore { app.launchArguments.append("--fixture-trash-restore") }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if audit { app.launchArguments.append("--fixture-read-audit") }
        if inboxSearch { app.launchArguments.append("--fixture-inbound-search") }
        if paging { app.launchArguments.append("--fixture-search-page-two") }
        if missingKey { app.launchArguments.append("--fixture-search-unavailable") }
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
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText("synthetic-only")
        app.buttons["Connect"].tap()
        if !enableChanges { return app }
        selectWorkspaceTab(app, "Settings")
        let allow = app.switches["Allow mailbox changes for this session"]
        _ = try XCTUnwrap(revealFormElement(app, allow) ? allow : nil)
        allow.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        return app
    }

    @MainActor private func compositionTap(_ app: XCUIApplication, _ id: String) throws {
        let item = app.buttons[id]
        if id == "dc-back" || id == "dc-confirm" {
            // The iPad sheet can defer creation of the offscreen action cell.
            // Find its list via the frozen review, never the split reader.
            let anchor = app.staticTexts["dc-bcc-kept"]
            _ = try XCTUnwrap(anchor.waitForExistence(timeout: 8) ? anchor : nil)
            let lists = app.collectionViews.containing(.staticText, identifier: "dc-bcc-kept")
            let list = try XCTUnwrap(lists.count == 1 ? lists.element : nil, id)
            for _ in 0..<4 {
                if item.exists && item.isHittable { break }
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.26, dy: 0.72))
                let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.26, dy: 0.30))
                start.press(forDuration: 0.05, thenDragTo: end)
            }
            _ = try XCTUnwrap(item.exists && item.isHittable ? item : nil, id)
        } else if id == "dc-review" {
            // Recipient-first form may virtualize the review action below
            // the body editor. Reveal it rather than requiring it to already
            // exist in the initial accessibility tree.
            _ = try XCTUnwrap(revealFormElement(app,item) ? item : nil,id)
        } else {
            _ = try XCTUnwrap(item.waitForExistence(timeout: 8) ? item : nil, id)
            _ = try XCTUnwrap(revealFormElement(app, item) ? item : nil, id)
        }
        item.tap()
    }

    @MainActor private func compositionApp(_ folder: String, singleReply: Bool = false, unifiedCompose: Bool = false,
                                           forwardCopy: Bool = false, realSend: String? = nil) throws -> XCUIApplication {
        let app = try launchEditableFixture(audit: true, composition: true, singleReply: singleReply,
                                            unifiedCompose:unifiedCompose,forwardCopy:forwardCopy,realSend:realSend)
        selectWorkspaceTab(app, "Mail")
        for id in ["open-mailbox-drawer","drawer-counts","owner@example.test","identity-" + folder,"dc-open"] {
            try compositionTap(app,id)
        }
        return app
    }

    @MainActor func testNewDraftExplicitReviewAndLostReceipt() throws {
        let app = try launchEditableFixture(composition:true)
        selectWorkspaceTab(app,"Drafts")
        let start = app.buttons["New plain-text draft"]
        XCTAssertTrue(revealFormElement(app,start))
        start.tap()
        let sender = app.buttons["create-from-addr"]
        XCTAssertTrue(sender.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["create-review"].isEnabled)
        sender.tap()
        let subject = app.textFields["create-subject"]
        subject.tap()
        subject.typeText("probe")
        app.buttons["create-review"].tap()
        let edit = app.buttons["create-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout:6))
        edit.tap()
        XCTAssertTrue(subject.waitForExistence(timeout:6))
        XCTAssertTrue((subject.value as? String)?.contains("probe") == true)
        app.buttons["create-review"].tap()
        let confirm = app.buttons["create-confirm"]
        XCTAssertTrue(revealFormElement(app,confirm))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["create-unknown"].waitForExistence(timeout:8))
        XCTAssertFalse(confirm.exists)
        app.buttons["create-check"].tap()
        XCTAssertTrue(app.staticTexts["create-saved"].waitForExistence(timeout:8))
        XCTAssertFalse(confirm.exists)
    }

    @MainActor func testNewDraft401DiscardKeepsReceiptLock() throws {
        let run = UUID()
        let app = try launchEditableFixture(composition:true,createExpiry:run)
        selectWorkspaceTab(app,"Drafts")
        let start = app.buttons["New plain-text draft"]
        guard revealFormElement(app,start) else { return }
        start.tap()
        let sender = app.buttons["create-from-addr"]
        XCTAssertTrue(sender.waitForExistence(timeout:8))
        sender.tap()
        let subject = app.textFields["create-subject"]
        subject.tap()
        subject.typeText("probe")
        // The last collection may belong to the background tab on iPad.
        // Drag inside this editor, above the keyboard, and recheck the exact control.
        func revealInEditor(_ element: XCUIElement) throws {
            if element.exists && element.isHittable { return }
            let bar = app.navigationBars["New plain-text draft"]
            _ = try XCTUnwrap(bar.waitForExistence(timeout:3) ? bar : nil)
            for _ in 0..<8 {
                let bounds = bar.frame
                let keyboard = app.keyboards.firstMatch
                let bottom = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
                let offset = min(345,bottom - bounds.maxY - 32)
                _ = try XCTUnwrap(offset > 90 ? true : nil)
                let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.12,dy:1))
                anchor.withOffset(CGVector(dx:0,dy:offset)).press(forDuration:0.08,
                    thenDragTo:anchor.withOffset(CGVector(dx:0,dy:36)))
                if element.exists && element.isHittable { return }
            }
            XCTFail("New draft control not reachable: \(element)")
            throw NSError(domain:"DraftFixture",code:1)
        }
        let body = app.textViews["create-body"]
        try revealInEditor(body)
        body.tap()
        body.typeText("Retained text")
        let toggle = app.switches["Show Bcc"]
        try revealInEditor(toggle)
        toggle.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.5)).tap()
        let add = app.buttons["create-bcc-add"]
        try revealInEditor(add)
        add.tap()
        let email = app.textFields["Email address"]
        try revealInEditor(email)
        email.tap()
        email.typeText("hidden@example.test")
        app.buttons["create-review"].tap()
        let blind = app.staticTexts["hidden@example.test"]
        XCTAssertTrue(app.buttons["create-edit"].waitForExistence(timeout:6))
        XCTAssertFalse(blind.exists)
        let confirm = app.buttons["create-confirm"]
        try revealInEditor(confirm)
        confirm.tap()
        let retained = app.staticTexts["create-retired-body"]
        let title = app.staticTexts["create-retired-subject"]
        XCTAssertTrue(retained.waitForExistence(timeout:8))
        XCTAssertEqual(retained.label,"Retained text")
        XCTAssertEqual(title.label,"probe")
        XCTAssertFalse(blind.exists)
        app.buttons["Close"].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(retained.label,"Retained text")
        XCTAssertEqual(title.label,"probe")
        try revealInEditor(toggle)
        toggle.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.5)).tap()
        XCTAssertTrue(blind.waitForExistence(timeout:5))
        app.buttons["Close"].tap()
        app.alerts.buttons["Discard"].tap()
        XCTAssertTrue(app.buttons["Change server or sign out"].waitForExistence(timeout:8))
        XCTAssertFalse(retained.exists)
        XCTAssertFalse(title.exists)
        XCTAssertFalse(blind.exists)
        XCTAssertFalse(subject.exists)
        XCTAssertFalse(body.exists)
        XCTAssertFalse(email.exists)
        app.terminate()
        let reopened = try launchEditableFixture(composition:true,createExpiry:run)
        selectWorkspaceTab(reopened,"Drafts")
        let next = reopened.buttons["New plain-text draft"]
        guard revealFormElement(reopened,next) else { return }
        next.tap()
        XCTAssertTrue(reopened.staticTexts["create-unknown"].waitForExistence(timeout:8))
        XCTAssertTrue(reopened.buttons["create-check"].exists)
        XCTAssertFalse(reopened.buttons["create-review"].exists)
        XCTAssertFalse(reopened.staticTexts["hidden@example.test"].exists)
        XCTAssertFalse(reopened.staticTexts["probe"].exists)
        XCTAssertFalse(reopened.staticTexts["Retained text"].exists)
    }

    @MainActor func testSourceDraftReviewAndRecovery() throws {
        let app = try compositionApp("inbox")
        func savePreview(cancelFirst: Bool) throws {
            let button = app.buttons["dc-create"]
            let bar = app.navigationBars["Draft preparation"]
            _ = try XCTUnwrap(bar.waitForExistence(timeout:8) ? bar : nil)
            for _ in 0..<6 {
                if button.exists && button.isHittable { break }
                let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:1))
                anchor.withOffset(CGVector(dx:0,dy:330)).press(forDuration:0.08,
                    thenDragTo:anchor.withOffset(CGVector(dx:0,dy:32)))
            }
            _ = try XCTUnwrap(button.exists && button.isHittable ? button : nil)
            if !cancelFirst {
                let quote = app.staticTexts["dc-quote-text"]
                XCTAssertTrue(quote.waitForExistence(timeout:6))
                XCTAssertEqual(quote.label,"\n\n---------- Forwarded message ----------\nSample body")
            }
            button.tap()
            if cancelFirst {
                app.alerts.buttons["Cancel"].tap()
                XCTAssertTrue(button.isHittable)
                XCTAssertFalse(app.staticTexts["dc-create-unknown"].exists)
                button.tap()
            }
            app.alerts.buttons["Create draft"].tap()
        }
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        XCTAssertEqual(app.staticTexts["dc-result"].label,"Re: Field notes")
        XCTAssertTrue(app.staticTexts["sender@example.test"].exists)
        XCTAssertTrue(app.staticTexts["copy@example.test"].exists)
        try savePreview(cancelFirst:true)
        XCTAssertTrue(app.staticTexts["dc-create-unknown"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["dc-create"].exists)
        try compositionTap(app,"dc-create-check")
        XCTAssertTrue(app.staticTexts["dc-created"].waitForExistence(timeout:8))
        try compositionTap(app,"dc-close")
        try compositionTap(app,"dc-open")
        try compositionTap(app,"Forward")
        app.switches["dc-quote"].switches.firstMatch.tap()
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        XCTAssertEqual(app.staticTexts["dc-result"].label,"Fwd: Field notes")
        XCTAssertFalse(app.staticTexts["sender@example.test"].exists)
        XCTAssertFalse(app.staticTexts["copy@example.test"].exists)
        try savePreview(cancelFirst:false)
        XCTAssertTrue(app.staticTexts["dc-created"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Send"].exists)
        try compositionTap(app,"dc-close")
        XCTAssertFalse(app.staticTexts["dc-quote-text"].exists)
    }

    @MainActor func testDraftAttachmentReviewAndReceipts() throws {
        let app = try launchEditableFixture(audit:true,composition:true,draftFiles:true)
        selectWorkspaceTab(app,"Mail")
        for id in ["open-mailbox-drawer","drawer-counts","owner@example.test","identity-drafts","df-open"] {
            try compositionTap(app,id)
        }
        func tap(_ id: String) throws {
            let item = app.buttons[id]
            if !item.waitForExistence(timeout:3) || !item.isHittable {
                let bar = app.navigationBars["Draft attachments"]
                _ = try XCTUnwrap(bar.waitForExistence(timeout:5) ? bar : nil)
                for _ in 0..<5 {
                    if item.exists && item.isHittable { break }
                    let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.18,dy:1))
                    anchor.withOffset(CGVector(dx:0,dy:275)).press(forDuration:0.08,
                        thenDragTo:anchor.withOffset(CGVector(dx:0,dy:36)))
                }
            }
            _ = try XCTUnwrap(item.exists && item.isHittable ? item : nil,id)
            item.tap()
        }
        func finish() throws {
            XCTAssertTrue(app.staticTexts["df-confirmed"].waitForExistence(timeout:7))
            XCTAssertFalse(app.buttons["df-confirm"].exists)
            XCTAssertFalse(app.buttons["Send"].exists)
            try tap("df-reselect")
            XCTAssertTrue(app.staticTexts["df-current"].waitForExistence(timeout:7))
            try tap("df-close")
            try compositionTap(app,"Refresh messages")
            try compositionTap(app,"df-open")
        }
        try tap("df-add")
        XCTAssertEqual(app.staticTexts["df-review-file"].label,"sample.bin")
        try tap("df-cancel")
        XCTAssertFalse(app.staticTexts["df-name"].exists)
        try tap("df-add")
        try tap("df-confirm")
        XCTAssertTrue(app.staticTexts["df-unknown"].waitForExistence(timeout:7))
        XCTAssertFalse(app.buttons["df-add"].exists)
        try tap("df-lookup")
        try finish()
        XCTAssertTrue(app.staticTexts["df-name"].waitForExistence(timeout:7))
        XCTAssertEqual(app.staticTexts["df-name"].label,"sample.bin")
        XCTAssertFalse(app.buttons["df-export-save"].exists)
        try tap("df-preview")
        XCTAssertTrue(app.staticTexts["df-verified-file"].waitForExistence(timeout:7))
        try tap("df-export-save")
        XCTAssertTrue(app.buttons["df-export-cancel-fixture"].waitForExistence(timeout:7))
        app.buttons["df-export-cancel-fixture"].tap()
        XCTAssertFalse(app.buttons["df-export-save"].exists)
        try tap("df-rename")
        let field = app.textFields["df-filename"]
        field.tap()
        field.typeText("revised.bin")
        try tap("df-review-name")
        XCTAssertEqual(app.staticTexts["df-review-file"].label,"revised.bin")
        try tap("df-confirm")
        try finish()
        XCTAssertTrue(app.staticTexts["df-name"].waitForExistence(timeout:7))
        XCTAssertEqual(app.staticTexts["df-name"].label,"revised.bin")
        try tap("df-remove")
        XCTAssertEqual(app.staticTexts["df-review-file"].label,"revised.bin")
        try tap("df-confirm")
        try finish()
        XCTAssertTrue(app.buttons["df-add"].waitForExistence(timeout:7))
        XCTAssertFalse(app.staticTexts["df-name"].exists)
        try tap("df-close")
    }

    @MainActor func testDraftAttachmentNativeTextAndImagePreview() throws {
        let app = try launchEditableFixture(audit:true,composition:true,draftFiles:true,draftPreview:true)
        selectWorkspaceTab(app,"Mail")
        for id in ["open-mailbox-drawer","drawer-counts","owner@example.test","identity-drafts","df-open"] {
            try compositionTap(app,id)
        }
        let previews = app.buttons.matching(identifier:"df-preview")
        let text = app.staticTexts["Synthetic verified text."]
        let image = app.descendants(matching:.any).matching(identifier:"df-verified-image").firstMatch
        XCTAssertFalse(text.exists || image.exists || app.buttons["df-export-save"].exists)
        // The iPad leaves its underlying mailbox collection visible in the
        // accessibility tree. Scope the scroll to the modal's own file list.
        func revealInDraftSheet(_ element: XCUIElement,requireHit: Bool = true) -> Bool {
            let bar = app.navigationBars["Draft attachments"]
            guard bar.waitForExistence(timeout:5) else { return false }
            let fileLists = app.collectionViews.containing(.button, identifier:"df-preview")
            func ready() -> Bool {
                guard element.exists else { return false }
                if requireHit { return element.isHittable }
                guard fileLists.count == 1 else { return false }
                return !element.frame.isEmpty && element.frame.intersects(fileLists.element.frame)
            }
            if ready() { return true }
            _ = element.waitForExistence(timeout:2)
            for downward in [true,false] {
                for _ in 0..<6 {
                    if ready() { return true }
                    if fileLists.count == 1 {
                        let list = fileLists.element
                        let start = list.coordinate(withNormalizedOffset:CGVector(dx:0.18,dy:downward ? 0.78 : 0.24))
                        let end = list.coordinate(withNormalizedOffset:CGVector(dx:0.18,dy:downward ? 0.24 : 0.78))
                        start.press(forDuration:0.08,thenDragTo:end)
                    } else {
                        // Lazy cells can temporarily omit all identifying
                        // rows. The navigation bar identifies the same sheet.
                        let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.18,dy:1))
                        let lower = anchor.withOffset(CGVector(dx:0,dy:275))
                        let upper = anchor.withOffset(CGVector(dx:0,dy:36))
                        (downward ? lower : upper).press(forDuration:0.08,thenDragTo:downward ? upper : lower)
                    }
                }
            }
            return ready()
        }
        func tapPreview(_ index: Int) throws {
            let button = previews.element(boundBy:index)
            _ = try XCTUnwrap(revealInDraftSheet(button) ? button : nil)
            button.tap()
        }
        func stageAndCancel() throws {
            let save = app.buttons["df-export-save"]
            _ = try XCTUnwrap(revealInDraftSheet(save) ? save : nil)
            save.tap()
            let cancel = app.buttons["df-export-cancel-fixture"]
            _ = try XCTUnwrap(cancel.waitForExistence(timeout:8) ? cancel : nil)
            cancel.tap()
            XCTAssertTrue(app.buttons["df-export-save"].waitForNonExistence(timeout:8))
            XCTAssertFalse(app.buttons["Send"].exists || app.webViews.firstMatch.exists)
        }
        try tapPreview(0)
        XCTAssertTrue(text.waitForExistence(timeout:8))
        XCTAssertTrue(revealInDraftSheet(text,requireHit:false))
        XCTAssertFalse(image.exists || app.buttons["Send"].exists || app.webViews.firstMatch.exists)
        try stageAndCancel()
        XCTAssertFalse(text.exists)
        try tapPreview(1)
        // The inline preview row may be lazily loaded below the sheet fold.
        // Reveal it before requiring the actual rendered accessibility node.
        XCTAssertTrue(revealInDraftSheet(image,requireHit:false))
        XCTAssertTrue(image.exists)
        XCTAssertFalse(text.exists || app.buttons["Send"].exists || app.webViews.firstMatch.exists)
        try stageAndCancel()
        XCTAssertFalse(image.exists)
        try compositionTap(app,"df-close")
    }

    /// An iPad split reader keeps the background mailbox List in the AX tree.
    /// Scroll only the Edit draft sheet, even if the target lazy cell is absent.
    @MainActor @discardableResult
    private func revealEditDraftControl(_ app: XCUIApplication, _ item: XCUIElement,
                                        towardBottom: Bool = true,
                                        requireVisibleCenter: Bool = false) -> Bool {
        let bar = app.navigationBars["Edit draft"]
        func genuinelyVisible() -> Bool {
            guard item.exists && item.isHittable else { return false }
            guard requireVisibleCenter else { return true }
            // On iPad, AX can report a scrolled text field as hittable even
            // when its center is hidden behind the sheet's pinned title bar.
            guard bar.exists else { return false }
            let keyboard = app.keyboards.firstMatch
            let bottom = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
            let field = item.frame, title = bar.frame
            return field.midY > title.maxY + 12 && field.midY < bottom - 12 &&
                   field.midX > title.minX && field.midX < title.maxX
        }
        if genuinelyVisible() { return true }
        guard bar.waitForExistence(timeout:5) else { return false }
        let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.19,dy:1))
        for downward in [towardBottom,!towardBottom] {
            for _ in 0..<8 {
                if genuinelyVisible() { return true }
                let keyboard = app.keyboards.firstMatch
                let visibleBottom = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
                // Pin a collection via controls unique to the current editor.
                // Without a realized lazy control, the sheet navigation bar
                // is still an exact foreground anchor, never the mailbox list.
                let lists = app.collectionViews.containing(NSPredicate(format:
                    "identifier IN %@", ["dc-current-sender","dc-subject","dc-replace-to","dc-email-to","dc-review","rs-preview-subject","rs-preview-body","rs-confirm","rs-bcc-email"]))
                let lower: XCUICoordinate, upper: XCUICoordinate
                if lists.count == 1, !lists.element.frame.isEmpty {
                    let list = lists.element, frame = list.frame
                    let top = max(frame.minY + 24,bar.frame.maxY + 18)
                    let bottom = min(frame.maxY - 22,visibleBottom - 22,top + 300)
                    if bottom > top + 40 {
                        lower = list.coordinate(withNormalizedOffset:CGVector(dx:0.18,dy:(bottom-frame.minY)/frame.height))
                        upper = list.coordinate(withNormalizedOffset:CGVector(dx:0.18,dy:(top-frame.minY)/frame.height))
                    } else { return false }
                } else {
                    let travel = min(275,max(78,visibleBottom-bar.frame.maxY-30))
                    lower = anchor.withOffset(CGVector(dx:0,dy:travel))
                    upper = anchor.withOffset(CGVector(dx:0,dy:36))
                }
                (downward ? lower : upper).press(forDuration:0.08,thenDragTo:downward ? upper : lower)
            }
        }
        return genuinelyVisible()
    }

    @MainActor private func tapEditDraftReview(_ app: XCUIApplication) throws {
        let button = app.buttons["dc-review"]
        _ = try XCTUnwrap(revealEditDraftControl(app,button) ? button : nil)
        XCTAssertTrue(button.isEnabled)
        button.tap()
    }

    @MainActor func testFailedDraftAttachmentExplicitRecoveryAndReopen() throws {
        let app = try launchEditableFixture(audit:true,composition:true,failedRecovery:true)
        selectWorkspaceTab(app,"Mail")
        for id in ["open-mailbox-drawer","drawer-counts","owner@example.test","identity-drafts","dc-open"] {
            try compositionTap(app,id)
        }
        let choice = app.buttons["failed-file-choice-failed-fixture"]
        func choose() throws {
            XCTAssertTrue(choice.waitForExistence(timeout:8))
            _ = try XCTUnwrap(revealEditDraftControl(app,choice) ? choice : nil)
            choice.tap()
            XCTAssertFalse(app.textFields["dc-subject"].exists || app.buttons["Send"].exists)
        }
        func closeAndRefresh() throws {
            try compositionTap(app,"dc-close")
            let refresh = app.buttons["Refresh messages"]
            _ = try XCTUnwrap(refresh.waitForExistence(timeout:8) ? refresh : nil)
            refresh.tap()
            try compositionTap(app,"dc-open")
        }
        try choose()
        try compositionTap(app,"failed-file-cancel")
        XCTAssertTrue(app.staticTexts["failed-file-cancelled"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["failed-file-confirm"].exists)
        try closeAndRefresh()
        try choose()
        let review = XCTAttachment(screenshot:app.screenshot())
        review.name = "Failed attachment — explicit logical remove"
        review.lifetime = .keepAlways
        add(review)
        try compositionTap(app,"failed-file-confirm")
        let lookup = app.buttons["failed-file-lookup"]
        XCTAssertTrue(lookup.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["failed-file-confirm"].exists || app.textFields["dc-subject"].exists)
        try closeAndRefresh()
        XCTAssertTrue(lookup.waitForExistence(timeout:8))
        try compositionTap(app,"failed-file-lookup")
        XCTAssertTrue(app.staticTexts["failed-file-finished"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["failed-file-confirm"].exists || app.textFields["dc-subject"].exists || app.buttons["Send"].exists)
        let result = XCTAttachment(screenshot:app.screenshot())
        result.name = "Failed attachment — verified metadata-only result"
        result.lifetime = .keepAlways
        add(result)
        try closeAndRefresh()
        let subject = app.textFields["dc-subject"]
        _ = try XCTUnwrap(revealEditDraftControl(app,subject) ? subject : nil)
        XCTAssertEqual(subject.value as? String,"Draft")
        XCTAssertFalse(app.buttons["failed-file-confirm"].exists)
        try compositionTap(app,"dc-close")
    }

    @MainActor func testCompositionEditReviewAndSave() throws {
        let app = try compositionApp("drafts")
        let subject = app.textFields["dc-subject"]
        _ = try XCTUnwrap(revealEditDraftControl(app,subject) ? subject : nil)
        subject.tap()
        subject.typeText("plus")
        try tapEditDraftReview(app)
        XCTAssertTrue(app.staticTexts["dc-bcc-kept"].waitForExistence(timeout: 6))
        try compositionTap(app,"dc-back")
        _ = try XCTUnwrap(revealEditDraftControl(app,subject) ? subject : nil)
        XCTAssertTrue((subject.value as? String)?.contains("plus") == true)
        try tapEditDraftReview(app)
        try compositionTap(app,"dc-confirm")
        XCTAssertTrue(app.staticTexts["dc-saved"].waitForExistence(timeout: 8))
        try compositionTap(app,"dc-close")
        XCTAssertTrue(app.buttons["dc-open"].waitForExistence(timeout: 5))
    }

    @MainActor func testCompositionLocalOnlyModes() throws {
        let app = try compositionApp("inbox")
        XCTAssertFalse(app.buttons["Reply"].exists)
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["dc-result"].label, "Re: Field notes")
        XCTAssertTrue(app.staticTexts["sender@example.test"].exists)
        XCTAssertTrue(app.staticTexts["copy@example.test"].exists)
        XCTAssertFalse(app.buttons["Send"].exists)
        try compositionTap(app,"dc-close")
        try compositionTap(app,"dc-open")
        try compositionTap(app,"Forward")
        XCTAssertFalse(app.buttons["dc-preview"].isEnabled)
        app.switches["dc-quote"].switches.firstMatch.tap()
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["dc-result"].label, "Fwd: Field notes")
        XCTAssertFalse(app.staticTexts["sender@example.test"].exists)
        XCTAssertFalse(app.staticTexts["copy@example.test"].exists)
        XCTAssertFalse(app.buttons["Send"].exists)
    }

    @MainActor func testSingleReplyDraftPreviewAndExplicitCreation() throws {
        let app = try compositionApp("inbox",singleReply:true)
        try compositionTap(app,"Reply")
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        XCTAssertEqual(app.staticTexts["dc-result"].label,"Re: Field notes")
        XCTAssertTrue(app.staticTexts["answer@example.test"].exists)
        XCTAssertFalse(app.staticTexts["sender@example.test"].exists)
        XCTAssertFalse(app.staticTexts["copy@example.test"].exists)
        XCTAssertFalse(app.buttons["Send"].exists)
        let preview = XCTAttachment(screenshot:app.screenshot())
        preview.name = "Single reply — exact verified recipient"
        preview.lifetime = .keepAlways
        add(preview)
        // Like the existing source-draft tests, reveal virtualized actions
        // inside the current preparation sheet, not the underlying mailbox.
        let button = app.buttons["dc-create"]
        let bar = app.navigationBars["Draft preparation"]
        _ = try XCTUnwrap(bar.waitForExistence(timeout:8) ? bar : nil)
        for _ in 0..<6 {
            if button.exists && button.isHittable { break }
            let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:1))
            anchor.withOffset(CGVector(dx:0,dy:330)).press(forDuration:0.08,
                thenDragTo:anchor.withOffset(CGVector(dx:0,dy:32)))
        }
        _ = try XCTUnwrap(button.exists && button.isHittable ? button : nil)
        button.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(button.isHittable)
        XCTAssertFalse(app.staticTexts["dc-created"].exists)
        button.tap()
        app.alerts.buttons["Create draft"].tap()
        XCTAssertTrue(app.staticTexts["dc-created"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Send"].exists)
        let receipt = XCTAttachment(screenshot:app.screenshot())
        receipt.name = "Single reply — unsent draft confirmed"
        receipt.lifetime = .keepAlways
        add(receipt)
        try compositionTap(app,"dc-close")
    }

    @MainActor func testOrdinaryReaderHistoricalReplyAndCompactDraft() throws {
        let app = try launchEditableFixture(audit:true,composition:true,singleReply:true,readerReply:true,historicalReply:true)
        selectWorkspaceTab(app,"Mail")
        let row = app.staticTexts["Field notes"].firstMatch
        _ = try XCTUnwrap(row.waitForExistence(timeout:8) ? row : nil)
        row.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout:8))
        let reply = app.buttons["mail-reader-reply"]
        XCTAssertTrue(reply.waitForExistence(timeout:8))
        reply.tap()
        XCTAssertTrue(app.navigationBars["Reply"].waitForExistence(timeout:8))
        XCTAssertTrue(app.descendants(matching:.any)["dc-sending-identity"].waitForExistence(timeout:8))
        // The existing underlying reader may still be in the AX tree with
        // its own origin. Test the preparation panel's own disclosure.
        let details = app.buttons["Technical details"].firstMatch
        let origin = app.staticTexts["dc-technical-origin"]
        let source = app.staticTexts["dc-technical-reference"]
        XCTAssertTrue(details.waitForExistence(timeout:8))
        XCTAssertFalse(origin.exists && origin.isHittable)
        XCTAssertFalse(source.exists && source.isHittable)
        details.tap()
        XCTAssertTrue(origin.waitForExistence(timeout:8))
        XCTAssertEqual(origin.label,"https://draft-expiry.synthetic.example")
        XCTAssertEqual(source.label,"email:mail-1")
        details.tap()
        XCTAssertFalse(origin.exists && origin.isHittable)
        XCTAssertFalse(source.exists && source.isHittable)
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        XCTAssertEqual(app.staticTexts["dc-result"].label,"Re: Field notes")
        XCTAssertTrue(app.staticTexts["answer@example.test"].exists)
        XCTAssertFalse(app.staticTexts["sender@example.test"].exists)
        XCTAssertFalse(app.staticTexts["copy@example.test"].exists)
        XCTAssertFalse(app.buttons["Send"].exists)
        let preview = XCTAttachment(screenshot:app.screenshot())
        preview.name = "Ordinary Reader historical Reply — verified recipient"
        preview.lifetime = .keepAlways; add(preview)
        let button = app.buttons["dc-create"]
        let bar = app.navigationBars["Reply"]
        for _ in 0..<6 {
            if button.exists && button.isHittable { break }
            let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:1))
            anchor.withOffset(CGVector(dx:0,dy:330)).press(forDuration:0.08,
                thenDragTo:anchor.withOffset(CGVector(dx:0,dy:32)))
        }
        _ = try XCTUnwrap(button.exists && button.isHittable ? button : nil)
        button.tap()
        app.alerts.buttons["Create draft"].tap()
        XCTAssertTrue(app.staticTexts["dc-created"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Send"].exists)
        let receipt = app.staticTexts["dc-receipt-id"]
        let receiptDetails = app.buttons["Receipt details"].firstMatch
        XCTAssertTrue(receiptDetails.waitForExistence(timeout:8))
        XCTAssertFalse(receipt.exists && receipt.isHittable)
        receiptDetails.tap()
        XCTAssertTrue(receipt.waitForExistence(timeout:8))
        XCTAssertEqual(receipt.label,"c9f134cd-1329-4166-8819-1ca5a0b90560")
        receiptDetails.tap()
        XCTAssertFalse(receipt.exists && receipt.isHittable)
        let confirmed = XCTAttachment(screenshot:app.screenshot())
        confirmed.name = "Ordinary Reader historical Reply — receipt confirmed, diagnostics collapsed"
        confirmed.lifetime = .keepAlways; add(confirmed)
        try compositionTap(app,"dc-close")
    }

    @MainActor func testOrdinaryReplyUnavailableOffersEmptyManualCompose() throws {
        let app = try launchEditableFixture(audit:true,composition:true,readerReply:true)
        selectWorkspaceTab(app,"Mail")
        let row = app.staticTexts["Field notes"].firstMatch
        _ = try XCTUnwrap(row.waitForExistence(timeout:8) ? row : nil)
        row.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout:8))
        let reply = app.buttons["mail-reader-reply"]
        XCTAssertTrue(reply.waitForExistence(timeout:8))
        reply.tap()
        XCTAssertTrue(app.staticTexts["dc-unavailable"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["dc-preview"].exists)
        XCTAssertFalse(app.buttons["dc-create"].exists)
        try compositionTap(app,"dc-manual-compose")
        XCTAssertTrue(app.navigationBars["New plain-text draft"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["create-from-addr"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["answer@example.test"].exists)
        XCTAssertFalse(app.staticTexts["copy@example.test"].exists)
        XCTAssertFalse(app.buttons["Send"].exists)
    }

    @MainActor private func editUnifiedDraft(_ app: XCUIApplication, expected: String, forward: Bool = false, twice: Bool = false) throws {
        XCTAssertTrue(app.staticTexts["dc-adopted"].waitForExistence(timeout:8))
        XCTAssertTrue(app.navigationBars["Edit draft"].exists)
        let sender = app.descendants(matching:.any).matching(identifier:"dc-current-sender").firstMatch
        XCTAssertTrue(sender.waitForExistence(timeout:8))
        XCTAssertTrue(sender.label.contains("owner@example.test") || (sender.value as? String ?? "").contains("owner@example.test"))
        let subject = app.textFields["dc-subject"]
        _ = try XCTUnwrap(revealFormElement(app,subject) ? subject : nil)
        XCTAssertEqual(subject.value as? String,expected)
        XCTAssertFalse(app.buttons["Send"].exists)
        XCTAssertFalse(app.buttons["create-confirm"].exists)
        XCTAssertFalse(app.buttons["dc-create"].exists)
        let preview = XCTAttachment(screenshot:app.screenshot())
        preview.name = "Unified compose — adopted unsent draft: " + expected
        preview.lifetime = .keepAlways;add(preview)
        subject.tap();subject.typeText(" plus")
        if forward {
            let replace = app.buttons["dc-replace-to"]
            _ = try XCTUnwrap(revealFormElement(app,replace) ? replace : nil)
            replace.tap()
            let email = app.textFields["dc-email-to"].firstMatch
            _ = try XCTUnwrap(revealFormElement(app,email) ? email : nil)
            email.tap();email.typeText("forward@example.test")
        }
        if forward { try tapEditDraftReview(app) }
        else { try compositionTap(app,"dc-review") }
        XCTAssertTrue(app.staticTexts["dc-bcc-kept"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["dc-saved"].exists)
        try compositionTap(app,"dc-confirm")
        XCTAssertTrue(app.staticTexts["dc-saved"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Send"].exists)
        XCTAssertTrue(app.navigationBars["Edit draft"].exists)
        _ = try XCTUnwrap(revealFormElement(app,subject) ? subject : nil)
        XCTAssertTrue((subject.value as? String)?.contains("plus") == true)
        if twice {
            subject.tap();subject.typeText(" again")
            try compositionTap(app,"dc-review")
            try compositionTap(app,"dc-confirm")
            XCTAssertTrue(app.staticTexts["dc-saved"].waitForExistence(timeout:8))
            _ = try XCTUnwrap(revealFormElement(app,subject) ? subject : nil)
            XCTAssertTrue((subject.value as? String)?.contains("again") == true)
        }
        try compositionTap(app,"dc-close")
    }

    @MainActor func testUnifiedNewMailEntersSameEditableDraft() throws {
        let app = try launchEditableFixture(audit:true,composition:true,unifiedCompose:true)
        selectWorkspaceTab(app,"Mail")
        let start = app.buttons["mail-new-message"]
        XCTAssertTrue(start.waitForExistence(timeout:8));start.tap()
        let sender = app.buttons["create-from-addr"]
        XCTAssertTrue(sender.waitForExistence(timeout:8));sender.tap()
        let subject = app.textFields["create-subject"]
        subject.tap();subject.typeText("probe")
        app.buttons["create-review"].tap()
        let confirm = app.buttons["create-confirm"]
        _ = try XCTUnwrap(revealFormElement(app,confirm) ? confirm : nil)
        confirm.tap()
        try editUnifiedDraft(app,expected:"probe",twice:true)
    }

    @MainActor func testUnifiedDraftLocalAttachmentLifecycle() throws {
        let app = try launchEditableFixture(audit:true,composition:true,unifiedCompose:true,adoptedFiles:true)
        selectWorkspaceTab(app,"Mail")
        let start = app.buttons["mail-new-message"]
        if start.waitForExistence(timeout:3), start.isHittable { start.tap() }
        else {
            // In portrait split view, the native toolbar may put Compose
            // under More. Use that genuine toolbar control rather than
            // changing the iPad's orientation or substituting a draft path.
            let more = app.buttons["TopOverflowBarButtonItem"].firstMatch
            _ = try XCTUnwrap(more.waitForExistence(timeout:5) && more.isHittable ? more : nil)
            more.tap()
            let action = app.buttons.matching(NSPredicate(format:"identifier == %@ OR label == %@","mail-new-message","New message")).firstMatch
            if action.waitForExistence(timeout:4) && action.isHittable { action.tap() }
            else {
                let item = app.menuItems["New message"]
                _ = try XCTUnwrap(item.waitForExistence(timeout:4) && item.isHittable ? item : nil);item.tap()
            }
        }
        XCTAssertTrue(app.navigationBars["New plain-text draft"].waitForExistence(timeout:8))
        let sender = app.buttons["create-from-addr"]
        XCTAssertTrue(sender.waitForExistence(timeout:8));sender.tap()
        let initial = app.textFields["create-subject"]
        initial.tap();initial.typeText("probe")
        app.buttons["create-review"].tap()
        let create = app.buttons["create-confirm"]
        _ = try XCTUnwrap(revealFormElement(app,create) ? create : nil);create.tap()
        XCTAssertTrue(app.staticTexts["dc-adopted"].waitForExistence(timeout:8))
        let subject = app.textFields["dc-subject"], manager = app.buttons["dc-manage-attachments"]
        func revealEditor(_ item: XCUIElement, bottom: Bool = true) throws {
            _ = try XCTUnwrap(revealEditDraftControl(app,item,towardBottom:bottom) ? item : nil)
        }
        func editSubject(_ suffix: String) throws {
            _ = try XCTUnwrap(revealEditDraftControl(app,subject,towardBottom:false,requireVisibleCenter:true) ? subject : nil)
            let focused = app.textFields.matching(NSPredicate(format:"identifier == %@ AND hasKeyboardFocus == 1","dc-subject")).firstMatch
            for _ in 0..<3 {
                if focused.exists { break }
                subject.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.5)).tap()
                if focused.waitForExistence(timeout:1) { break }
            }
            XCTAssertTrue(focused.exists);subject.typeText(suffix)
        }
        func revealFile(_ item: XCUIElement) throws {
            let bar = app.navigationBars["Draft attachments"]
            _ = try XCTUnwrap(bar.waitForExistence(timeout:6) ? bar : nil)
            func visibleBottom() -> CGFloat {
                let keyboard = app.keyboards.firstMatch
                return keyboard.exists ? keyboard.frame.minY : app.frame.maxY
            }
            func visible() -> Bool {
                guard item.exists && item.isHittable else { return false }
                if item.identifier == "df-close" { return true }
                // AX may report lazy controls behind a pinned title as
                // hittable. Require their centers in the foreground sheet.
                return item.frame.midY > bar.frame.maxY + 10 &&
                    item.frame.midY < visibleBottom()-12 &&
                    item.frame.midX > bar.frame.minX && item.frame.midX < bar.frame.maxX
            }
            for downward in [true,false] {
                for _ in 0..<5 {
                    if visible() { break }
                    let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.18,dy:1))
                    let travel = min(260,max(75,visibleBottom()-bar.frame.maxY-26))
                    let lower = anchor.withOffset(CGVector(dx:0,dy:travel))
                    let upper = anchor.withOffset(CGVector(dx:0,dy:36))
                    (downward ? lower : upper).press(forDuration:0.08,thenDragTo:downward ? upper : lower)
                }
                if visible() { break }
            }
            _ = try XCTUnwrap(visible() ? item : nil)
        }
        func tapFile(_ id: String) throws {
            let item = app.buttons[id];try revealFile(item);XCTAssertTrue(item.isEnabled);item.tap()
        }
        func openFiles() throws {
            try revealEditor(manager);XCTAssertTrue(manager.isEnabled);manager.tap()
            XCTAssertTrue(app.navigationBars["Draft attachments"].waitForExistence(timeout:8))
            XCTAssertTrue(app.buttons["df-add"].waitForExistence(timeout:8))
            XCTAssertFalse(app.buttons["Send"].exists)
        }
        func savedFile(_ name: String) throws {
            let saved = app.descendants(matching:.any).matching(identifier:"df-adopted-saved").firstMatch
            XCTAssertTrue(saved.waitForExistence(timeout:8))
            let file = app.staticTexts["df-name"];try revealFile(file)
            XCTAssertEqual(file.label,name)
        }

        try editSubject(" plus")
        try revealEditor(app.staticTexts["dc-attachments-dirty"])
        XCTAssertTrue(manager.exists && !manager.isEnabled)
        try tapEditDraftReview(app);try compositionTap(app,"dc-confirm")
        XCTAssertTrue(app.staticTexts["dc-saved"].waitForExistence(timeout:8))
        try openFiles()
        try tapFile("df-add")
        XCTAssertEqual(app.staticTexts["df-review-file"].label,"picked.txt")
        try tapFile("df-cancel")
        XCTAssertFalse(app.staticTexts["df-name"].exists)
        try tapFile("df-add");try tapFile("df-confirm")
        XCTAssertTrue(app.staticTexts["df-unknown"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["df-add"].exists)
        try tapFile("df-lookup");try savedFile("picked.txt")
        try tapFile("df-preview")
        let text = app.staticTexts["Synthetic selected text."]
        try revealFile(text)
        let preview = XCTAttachment(screenshot:app.screenshot())
        preview.name = "Adopted draft — verified text attachment";preview.lifetime = .keepAlways;add(preview)
        try tapFile("df-export-save")
        let cancelExport = app.buttons["df-export-cancel-fixture"]
        XCTAssertTrue(cancelExport.waitForExistence(timeout:8));cancelExport.tap()
        XCTAssertTrue(app.buttons["df-export-save"].waitForNonExistence(timeout:8))
        try tapFile("df-rename")
        let name = app.textFields["df-filename"];try revealFile(name)
        name.tap();name.typeText("renamed.txt")
        try tapFile("df-review-name");try tapFile("df-confirm");try savedFile("renamed.txt")
        try tapFile("df-close")
        XCTAssertTrue(app.navigationBars["Edit draft"].waitForExistence(timeout:8))
        let retained = app.staticTexts["renamed.txt"].firstMatch
        try revealEditor(retained,bottom:false)
        let editor = XCTAttachment(screenshot:app.screenshot())
        editor.name = "Same editor — renamed attachment retained";editor.lifetime = .keepAlways;add(editor)
        try editSubject(" again")
        XCTAssertEqual(subject.value as? String,"probe plus again")
        try tapEditDraftReview(app);try compositionTap(app,"dc-confirm")
        XCTAssertTrue(app.staticTexts["dc-saved"].waitForExistence(timeout:8))
        try revealEditor(retained)
        try openFiles();try tapFile("df-remove")
        XCTAssertEqual(app.staticTexts["df-review-file"].label,"renamed.txt")
        try tapFile("df-confirm")
        XCTAssertTrue(app.buttons["df-add"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["df-name"].exists)
        try tapFile("df-close")
        XCTAssertTrue(app.navigationBars["Edit draft"].waitForExistence(timeout:8))
        try revealEditor(subject,bottom:false);XCTAssertEqual(subject.value as? String,"probe plus again")
        XCTAssertFalse(retained.exists)
        XCTAssertFalse(app.buttons["Send"].exists)
        try compositionTap(app,"dc-close")
    }

    @MainActor func testUnifiedOrdinaryReplyEntersSameEditableDraft() throws {
        let app = try launchEditableFixture(audit:true,composition:true,singleReply:true,readerReply:true,historicalReply:true,unifiedCompose:true)
        selectWorkspaceTab(app,"Mail")
        let row = app.staticTexts["Field notes"].firstMatch
        _ = try XCTUnwrap(row.waitForExistence(timeout:8) ? row : nil);row.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout:8))
        let reply = app.buttons["mail-reader-reply"]
        XCTAssertTrue(reply.waitForExistence(timeout:8));reply.tap()
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["answer@example.test"].exists)
        try compositionTap(app,"dc-create")
        app.alerts.buttons["Create draft"].tap()
        try editUnifiedDraft(app,expected:"Re: Field notes")
    }

    @MainActor func testUnifiedVerifiedForwardEntersSameEditableDraft() throws {
        let app = try compositionApp("inbox",unifiedCompose:true)
        try compositionTap(app,"Forward")
        let quote = app.switches["dc-quote"].switches.firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout:8));quote.tap()
        XCTAssertEqual(quote.value as? String,"1")
        XCTAssertTrue(app.buttons["dc-preview"].isEnabled)
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        XCTAssertEqual(app.staticTexts["dc-result"].label,"Fwd: Field notes")
        let button = app.buttons["dc-create"]
        let bar = app.navigationBars["Draft preparation"]
        for _ in 0..<6 {
            if button.exists && button.isHittable { break }
            let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:1))
            anchor.withOffset(CGVector(dx:0,dy:330)).press(forDuration:0.08,thenDragTo:anchor.withOffset(CGVector(dx:0,dy:32)))
        }
        _ = try XCTUnwrap(button.exists && button.isHittable ? button : nil)
        button.tap();app.alerts.buttons["Create draft"].tap()
        try editUnifiedDraft(app,expected:"Fwd: Field notes",forward:true)
    }

    @MainActor func testUnifiedForwardOriginalCopyExplicitAndReceiptRecovery() throws {
        _ = try forwardWithOriginalCopy()
    }

    @MainActor private func forwardWithOriginalCopy(realSend: String? = nil) throws -> XCUIApplication {
        let app = try compositionApp("inbox",unifiedCompose:true,forwardCopy:true,realSend:realSend)
        try compositionTap(app,"Forward")
        let quote = app.switches["dc-quote"].switches.firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout:8));quote.tap()
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        let create = app.buttons["dc-create"], bar = app.navigationBars["Draft preparation"]
        for _ in 0..<6 {
            if create.exists && create.isHittable { break }
            let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:1))
            anchor.withOffset(CGVector(dx:0,dy:330)).press(forDuration:0.08,thenDragTo:anchor.withOffset(CGVector(dx:0,dy:32)))
        }
        _ = try XCTUnwrap(create.exists && create.isHittable ? create : nil)
        create.tap();app.alerts.buttons["Create draft"].tap()
        XCTAssertTrue(app.staticTexts["dc-adopted"].waitForExistence(timeout:8))
        XCTAssertTrue(app.navigationBars["Edit draft"].exists)
        func reveal(_ item: XCUIElement, towardBottom: Bool = true) throws {
            _ = try XCTUnwrap(revealEditDraftControl(app,item,towardBottom:towardBottom) ? item : nil)
        }
        func tap(_ id: String, towardBottom: Bool = true) throws {
            let control = app.buttons[id]
            try reveal(control,towardBottom:towardBottom)
            XCTAssertTrue(control.isEnabled)
            control.tap()
        }
        let subject = app.textFields["dc-subject"], choose = app.buttons["dc-original-choose"]
        try reveal(subject)
        XCTAssertEqual(subject.value as? String,"Fwd: Field notes")
        subject.tap();subject.typeText(" plus")
        if realSend != nil {
            let replace = app.buttons["dc-replace-to"]
            try reveal(replace,towardBottom:false);replace.tap()
            let email = app.textFields["dc-email-to"].firstMatch
            _ = try XCTUnwrap(revealEditDraftControl(app,email,towardBottom:false,requireVisibleCenter:true) ? email : nil)
            email.tap();email.typeText("forward@example.test")
            XCTAssertEqual(email.value as? String,"forward@example.test")
        }
        let dirty = app.staticTexts["dc-original-dirty"]
        try reveal(dirty)
        XCTAssertTrue(choose.exists && !choose.isEnabled)
        XCTAssertFalse(app.buttons["dc-original-confirm"].exists)
        try tapEditDraftReview(app)
        try compositionTap(app,"dc-confirm")
        XCTAssertTrue(app.staticTexts["dc-saved"].waitForExistence(timeout:8))
        try tap("dc-original-choose")
        let original = app.buttons["dc-original-file-0"]
        try reveal(original)
        XCTAssertTrue(original.label.contains("diagram.png"))
        XCTAssertFalse(app.buttons["dc-original-confirm"].exists)
        try tap("dc-original-cancel")
        try tap("dc-original-choose")
        try tap("dc-original-file-0")
        let confirm = app.buttons["dc-original-confirm"]
        try reveal(confirm)
        XCTAssertTrue(confirm.isEnabled && !app.buttons["Send"].exists && !app.buttons["rs-start"].exists)
        let reviewed = XCTAttachment(screenshot:app.screenshot())
        reviewed.name = "One original attachment — explicit review"
        reviewed.lifetime = .keepAlways;add(reviewed)
        confirm.tap()
        let unknown = app.staticTexts["dc-original-unknown"]
        try reveal(unknown)
        XCTAssertFalse(app.buttons["dc-original-confirm"].exists || app.buttons["rs-start"].exists)
        try tap("dc-original-lookup")
        let copied = app.descendants(matching:.any).matching(identifier:"dc-original-copied").firstMatch
        try reveal(copied)
        let added = app.staticTexts["diagram.png"].firstMatch
        try reveal(added,towardBottom:false)
        XCTAssertTrue(app.navigationBars["Edit draft"].exists)
        if realSend == nil { XCTAssertFalse(app.buttons["Send"].exists || app.buttons["rs-start"].exists) }
        let visible = XCTAttachment(screenshot:app.screenshot())
        visible.name = "Same draft — verified copied attachment"
        visible.lifetime = .keepAlways;add(visible)
        _ = try XCTUnwrap(revealEditDraftControl(app,subject,towardBottom:false,
                                                requireVisibleCenter:true) ? subject : nil,
                          "Subject must be visible below the foreground title bar.")
        XCTAssertEqual(subject.value as? String,"Fwd: Field notes plus")
        XCTAssertTrue(subject.isEnabled && subject.isHittable)
        let fieldVisible = XCTAttachment(screenshot:app.screenshot())
        fieldVisible.name = "Same draft — subject visible before second edit"
        fieldVisible.lifetime = .keepAlways;add(fieldVisible)
        let focused = app.textFields.matching(NSPredicate(format:"identifier == %@ AND hasKeyboardFocus == 1","dc-subject")).firstMatch
        for _ in 0..<3 {
            if focused.exists { break }
            subject.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.5)).tap()
            if focused.waitForExistence(timeout:1) { break }
        }
        XCTAssertTrue(focused.exists)
        subject.typeText(" again")
        XCTAssertEqual(subject.value as? String,"Fwd: Field notes plus again")
        try tapEditDraftReview(app)
        try compositionTap(app,"dc-confirm")
        XCTAssertTrue(app.staticTexts["dc-saved"].waitForExistence(timeout:8))
        try reveal(subject)
        XCTAssertEqual(subject.value as? String,"Fwd: Field notes plus again")
        try reveal(added)
        if realSend == nil {
            XCTAssertFalse(app.buttons["Send"].exists || app.buttons["rs-start"].exists)
            try compositionTap(app,"dc-close")
        }
        return app
    }

    #if FLAREMAIL_REAL_V2
    @MainActor func testRealV2ForwardWithCopiedAttachmentAndReopenedSend() throws {
        let app = try forwardWithOriginalCopy(realSend:"")
        let start = app.buttons["rs-start"]
        func verifyFinalPreview() throws {
            let ready = try XCTUnwrap(start.waitForExistence(timeout:10) && start.isEnabled ? start : nil)
            ready.tap()
            let recipient = app.staticTexts["forward@example.test"]
            let title = app.staticTexts["rs-preview-subject"]
            let body = app.staticTexts["rs-preview-body"]
            for element in [recipient,title,body,app.staticTexts["diagram.png"].firstMatch] {
                _ = try XCTUnwrap(revealEditDraftControl(app,element) ? element : nil)
            }
            XCTAssertEqual(title.label,"Fwd: Field notes plus again")
            XCTAssertTrue(body.label.contains("Synthetic signature"))
            let shot = XCTAttachment(screenshot:app.screenshot())
            shot.name = "Verified forward review — exact copied attachment"
            shot.lifetime = .keepAlways;add(shot)
        }
        // Same-window server-authoritative Forward is eligible; canceling
        // the review never dispatches the mail. Closing drops adopted scope.
        try verifyFinalPreview()
        let cancel = app.buttons["rs-cancel"]
        _ = try XCTUnwrap(revealEditDraftControl(app,cancel) ? cancel : nil);cancel.tap()
        XCTAssertTrue(start.waitForExistence(timeout:8))
        try compositionTap(app,"dc-close")
        XCTAssertTrue(app.navigationBars["Edit draft"].waitForNonExistence(timeout:8))
        // Closing the adopted editor returns to the existing identity
        // mailbox, not the top-level Mail drawer. Reopen the actual saved
        // row through its current identity's counts and Drafts projection.
        let counts = app.buttons["Back to counts"]
        _ = try XCTUnwrap(counts.waitForExistence(timeout:8) && counts.isHittable ? counts : nil);counts.tap()
        try compositionTap(app,"identity-drafts")
        let savedRow = app.staticTexts["Fwd: Field notes plus again"]
        _ = try XCTUnwrap(savedRow.waitForExistence(timeout:8) ? savedRow : nil)
        let opens = app.buttons.matching(identifier:"dc-open")
        XCTAssertEqual(opens.count,1)
        try compositionTap(app,"dc-open")
        XCTAssertTrue(app.navigationBars["Edit draft"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["dc-adopted"].exists)
        // Reopened current managed row must independently classify and pin
        // the same saved file and recipients, with no inferred provenance.
        try verifyFinalPreview()
        let confirm = app.buttons["rs-confirm"]
        _ = try XCTUnwrap(revealEditDraftControl(app,confirm) ? confirm : nil);confirm.tap()
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"rs-submitted").firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(start.exists || confirm.exists)
    }

    @MainActor private func revealNewDraft(_ app: XCUIApplication,_ item: XCUIElement) throws {
        let bar = app.navigationBars["New plain-text draft"]
        _ = try XCTUnwrap(bar.waitForExistence(timeout:8) ? bar : nil)
        for downward in [true,false] {
            for _ in 0..<8 {
                if item.exists && item.isHittable { return }
                let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.20,dy:1))
                let keyboard = app.keyboards.firstMatch
                let bottom = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
                let lower = anchor.withOffset(CGVector(dx:0,dy:min(275,max(78,bottom-bar.frame.maxY-30))))
                let upper = anchor.withOffset(CGVector(dx:0,dy:36))
                (downward ? lower : upper).press(forDuration:0.08,thenDragTo:downward ? upper : lower)
            }
        }
        _ = try XCTUnwrap(item.exists && item.isHittable ? item : nil)
    }

    @MainActor private func newRealV2Draft(_ scenario: String, blind: Bool = false,
                                             expectAdopt: Bool = true) throws -> XCUIApplication {
        let app = try launchEditableFixture(audit:true,composition:true,unifiedCompose:true,realSend:scenario)
        selectWorkspaceTab(app,"Mail")
        // iPad's system navigation toolbar can collapse its New action
        // into More depending on adaptive width. Still invoke that exact
        // toolbar action, not the unrelated Drafts entry point.
        let start = app.buttons["mail-new-message"]
        if start.waitForExistence(timeout:2) && start.isHittable { start.tap() }
        else {
            let more = app.buttons["TopOverflowBarButtonItem"]
            _ = try XCTUnwrap(more.waitForExistence(timeout:8) && more.isHittable ? more : nil)
            more.tap()
            let action = app.buttons.matching(NSPredicate(format:"identifier == %@ OR label == %@","mail-new-message","New message")).firstMatch
            if action.waitForExistence(timeout:4) && action.isHittable { action.tap() }
            else {
                let item = app.menuItems["New message"]
                _ = try XCTUnwrap(item.waitForExistence(timeout:4) && item.isHittable ? item : nil);item.tap()
            }
        }
        XCTAssertTrue(app.navigationBars["New plain-text draft"].waitForExistence(timeout:8))
        let sender = app.buttons["create-from-addr"]
        XCTAssertTrue(sender.waitForExistence(timeout:8));sender.tap()
        let subject = app.textFields["create-subject"]
        try revealNewDraft(app,subject);subject.tap();subject.typeText("probe real send")
        let body = app.textViews["create-body"]
        try revealNewDraft(app,body);body.tap();body.typeText("Synthetic message body")
        let add = app.buttons.matching(identifier:"create-recipient-add").firstMatch
        try revealNewDraft(app,add);add.tap()
        let to = app.textFields["create-email"].firstMatch
        try revealNewDraft(app,to);to.tap();to.typeText("reader@example.test")
        if blind {
            let toggle = app.switches["Show Bcc"].switches.firstMatch
            try revealNewDraft(app,toggle);toggle.tap();XCTAssertEqual(toggle.value as? String,"1")
            let addBlind = app.buttons["create-bcc-add"]
            try revealNewDraft(app,addBlind);addBlind.tap()
            let email = app.textFields["create-bcc-email"].firstMatch
            try revealNewDraft(app,email);email.tap();email.typeText("blind@example.test")
        }
        app.buttons["create-review"].tap()
        let confirm = app.buttons["create-confirm"]
        try revealNewDraft(app,confirm);confirm.tap()
        if expectAdopt {
            XCTAssertTrue(app.staticTexts["dc-adopted"].waitForExistence(timeout:8))
        } else {
            XCTAssertTrue(app.staticTexts["create-unknown"].waitForExistence(timeout:8))
            XCTAssertFalse(app.staticTexts["dc-adopted"].exists || confirm.exists || app.buttons["rs-start"].exists)
        }
        return app
    }

    @MainActor func testDurableCreationActiveRecordRequiresFreshDraftOpen() throws {
        let app = try newRealV2Draft("--fixture-durable-create-active",expectAdopt:false)
        // Two distinct actions; a deliberately unsuccessful original V1
        // lookup must not automatically select durable correlation.
        let original = app.buttons["create-check"]
        try revealNewDraft(app,original);original.tap()
        XCTAssertTrue(app.staticTexts["create-unknown"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["create-durable-active"].exists || app.staticTexts["dc-adopted"].exists)
        let durable = app.buttons["create-durable-check"]
        try revealNewDraft(app,durable);durable.tap()
        let status = app.staticTexts["create-durable-active"]
        XCTAssertTrue(status.waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["dc-adopted"].exists || app.buttons["create-confirm"].exists || app.buttons["rs-start"].exists)
        XCTAssertFalse(app.buttons["Refresh senders"].exists)
        let screenshot = XCTAttachment(screenshot:app.screenshot())
        screenshot.name = "Durable creation confirmed — no automatic adoption"
        screenshot.lifetime = .keepAlways;add(screenshot)
        let close = app.navigationBars["New plain-text draft"].buttons["Close"]
        _ = try XCTUnwrap(close.waitForExistence(timeout:8) && close.isHittable ? close : nil);close.tap()
        XCTAssertTrue(app.navigationBars["New plain-text draft"].waitForNonExistence(timeout:8))
        XCTAssertFalse(app.alerts["Discard local changes?"].exists)
        // The recovered UUID alone cannot supply current sender/revision.
        // Follow the actual current identity list and exact unique row.
        for id in ["open-mailbox-drawer","drawer-counts","owner@example.test","identity-drafts"] {
            try compositionTap(app,id)
        }
        let row = app.staticTexts["probe real send"]
        _ = try XCTUnwrap(row.waitForExistence(timeout:8) ? row : nil)
        XCTAssertEqual(app.buttons.matching(identifier:"dc-open").count,1)
        try compositionTap(app,"dc-open")
        XCTAssertTrue(app.navigationBars["Edit draft"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["dc-adopted"].exists)
        let subject = app.textFields["dc-subject"]
        _ = try XCTUnwrap(revealEditDraftControl(app,subject) ? subject : nil)
        XCTAssertEqual(subject.value as? String,"probe real send")
        let receiver = app.staticTexts["reader@example.test"]
        _ = try XCTUnwrap(revealEditDraftControl(app,receiver,towardBottom:false) ? receiver : nil)
        XCTAssertTrue(app.buttons["rs-start"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["rs-confirm"].exists)
        try compositionTap(app,"dc-close")
    }

    @MainActor func testDurablePriorCreationPreservesUnsentEditor() throws {
        let app = try launchEditableFixture(audit:true,composition:true,unifiedCompose:true,realSend:"--fixture-durable-create-prior")
        selectWorkspaceTab(app,"Drafts")
        let start = app.buttons["New plain-text draft"]
        _ = try XCTUnwrap(revealFormElement(app,start) ? start : nil);start.tap()
        let sender = app.buttons["create-from-addr"]
        XCTAssertTrue(sender.waitForExistence(timeout:8));sender.tap()
        let subject = app.textFields["create-subject"], body = app.textViews["create-body"]
        try revealNewDraft(app,subject);subject.tap();subject.typeText("probe A local")
        try revealNewDraft(app,body);body.tap();body.typeText("A unsaved body")
        let names = app.textFields.matching(NSPredicate(format:"placeholderValue == %@ OR label == %@","Display name","Display name"))
        let recipientAdds = app.buttons.matching(identifier:"create-recipient-add")
        let emails = app.textFields.matching(identifier:"create-email")
        let toAdd = recipientAdds.element(boundBy:0), ccAdd = recipientAdds.element(boundBy:1)
        try revealNewDraft(app,toAdd);toAdd.tap()
        let toName = names.element(boundBy:0), to = emails.element(boundBy:0)
        try revealNewDraft(app,toName);toName.tap();toName.typeText("A To")
        try revealNewDraft(app,to);to.tap();to.typeText("a@example.test")
        try revealNewDraft(app,ccAdd);ccAdd.tap()
        let ccName = names.element(boundBy:1), cc = emails.element(boundBy:1)
        try revealNewDraft(app,ccName);ccName.tap();ccName.typeText("A Cc")
        try revealNewDraft(app,cc);cc.tap();cc.typeText("cc@example.test")
        let toggle = app.switches["Show Bcc"].switches.firstMatch
        try revealNewDraft(app,toggle);toggle.tap();XCTAssertEqual(toggle.value as? String,"1")
        let bccAdd = app.buttons["create-bcc-add"]
        try revealNewDraft(app,bccAdd);bccAdd.tap()
        let bccName = names.element(boundBy:2), bcc = app.textFields["create-bcc-email"]
        try revealNewDraft(app,bccName);bccName.tap();bccName.typeText("A Bcc")
        try revealNewDraft(app,bcc);bcc.tap();bcc.typeText("bcc@example.test")
        app.buttons["create-review"].tap()
        let confirm = app.buttons["create-confirm"]
        try revealNewDraft(app,confirm);confirm.tap()
        // Synthetic B committed a different exact local ledger proof while
        // A was rechecking its sender; the fixture rejects any A create.
        let blocked = app.staticTexts["Another window changed the pending operation. Check the original window. This text is still local."]
        XCTAssertTrue(blocked.waitForExistence(timeout:8))
        XCTAssertFalse(confirm.exists)
        let refresh = app.buttons["Refresh senders"]
        try revealNewDraft(app,refresh);refresh.tap()
        XCTAssertTrue(app.staticTexts["create-unknown"].waitForExistence(timeout:8))
        let durable = app.buttons["create-durable-check"]
        try revealNewDraft(app,durable);durable.tap()
        XCTAssertTrue(app.staticTexts["create-durable-active"].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["create-durable-local-preserved"].exists)
        XCTAssertFalse(app.staticTexts["dc-adopted"].exists || confirm.exists || app.buttons["rs-start"].exists)
        let shot = XCTAttachment(screenshot:app.screenshot())
        shot.name = "Separate prior creation — unsaved editor preserved"
        shot.lifetime = .keepAlways;add(shot)
        let close = app.navigationBars["New plain-text draft"].buttons["Close"]
        _ = try XCTUnwrap(close.waitForExistence(timeout:8) && close.isHittable ? close : nil);close.tap()
        let discard = app.alerts["Discard local changes?"]
        XCTAssertTrue(discard.waitForExistence(timeout:5));discard.buttons["Cancel"].tap()
        let resume = app.buttons["create-durable-resume"]
        try revealNewDraft(app,resume);resume.tap()
        try revealNewDraft(app,sender);sender.tap()
        for (element,expected) in [(subject,"probe A local"),(body,"A unsaved body"),(toName,"A To"),
                                   (to,"a@example.test"),(ccName,"A Cc"),(cc,"cc@example.test")] {
            try revealNewDraft(app,element);XCTAssertEqual(element.value as? String,expected)
        }
        try revealNewDraft(app,toggle);toggle.tap();XCTAssertEqual(toggle.value as? String,"1")
        try revealNewDraft(app,bccName);XCTAssertEqual(bccName.value as? String,"A Bcc")
        try revealNewDraft(app,bcc);XCTAssertEqual(bcc.value as? String,"bcc@example.test")
        // A may deliberately review its unsaved text as a new draft, but
        // no automatic submit/adoption or send has been authorized.
        app.buttons["create-review"].tap()
        try revealNewDraft(app,confirm);XCTAssertTrue(confirm.isEnabled)
        XCTAssertFalse(app.staticTexts["dc-adopted"].exists || app.buttons["rs-start"].exists)
        close.tap();XCTAssertTrue(discard.waitForExistence(timeout:5))
        discard.buttons["Discard"].tap()
        XCTAssertTrue(app.navigationBars["New plain-text draft"].waitForNonExistence(timeout:8))
    }

    @MainActor func testDurableCreationNotActiveDoesNotRecreate() throws {
        let app = try newRealV2Draft("--fixture-durable-create-inactive",expectAdopt:false)
        let durable = app.buttons["create-durable-check"]
        try revealNewDraft(app,durable);durable.tap()
        let status = app.staticTexts["create-durable-inactive"]
        XCTAssertTrue(status.waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["dc-adopted"].exists || app.buttons["create-confirm"].exists ||
                       app.buttons["rs-start"].exists || app.buttons["Refresh senders"].exists)
        let shot = XCTAttachment(screenshot:app.screenshot());shot.name = "Creation confirmed — original draft not active"
        shot.lifetime = .keepAlways;add(shot)
        let close = app.navigationBars["New plain-text draft"].buttons["Close"]
        _ = try XCTUnwrap(close.waitForExistence(timeout:8) && close.isHittable ? close : nil);close.tap()
        XCTAssertTrue(app.navigationBars["New plain-text draft"].waitForNonExistence(timeout:8))
        XCTAssertFalse(app.alerts["Discard local changes?"].exists)
    }

    @MainActor func testDurableCreationUnavailableRetainsPending() throws {
        let app = try newRealV2Draft("--fixture-durable-create-unavailable",expectAdopt:false)
        let durable = app.buttons["create-durable-check"]
        try revealNewDraft(app,durable);durable.tap()
        XCTAssertTrue(app.staticTexts["create-durable-unavailable"].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["create-unknown"].exists && app.buttons["create-check"].exists)
        XCTAssertFalse(app.buttons["create-confirm"].exists || app.buttons["rs-start"].exists)
        XCTAssertFalse(app.staticTexts["create-durable-active"].exists || app.staticTexts["create-durable-inactive"].exists)
    }

    @MainActor func testDurableSourceCreationRecoversWithoutAdoption() throws {
        let app = try compositionApp("inbox",unifiedCompose:true,realSend:"--fixture-durable-create-active")
        try compositionTap(app,"Forward")
        let quote = app.switches["dc-quote"].switches.firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout:8));quote.tap();XCTAssertEqual(quote.value as? String,"1")
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        let create = app.buttons["dc-create"], bar = app.navigationBars["Draft preparation"]
        for _ in 0..<6 {
            if create.exists && create.isHittable { break }
            let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:1))
            anchor.withOffset(CGVector(dx:0,dy:330)).press(forDuration:0.08,thenDragTo:anchor.withOffset(CGVector(dx:0,dy:32)))
        }
        _ = try XCTUnwrap(create.exists && create.isHittable ? create : nil);create.tap();app.alerts.buttons["Create draft"].tap()
        XCTAssertTrue(app.staticTexts["dc-create-unknown"].waitForExistence(timeout:8))
        let durable = app.buttons["dc-durable-check"]
        for _ in 0..<6 {
            if durable.exists && durable.isHittable { break }
            let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:1))
            anchor.withOffset(CGVector(dx:0,dy:275)).press(forDuration:0.08,thenDragTo:anchor.withOffset(CGVector(dx:0,dy:36)))
        }
        _ = try XCTUnwrap(durable.exists && durable.isHittable ? durable : nil);durable.tap()
        XCTAssertTrue(app.staticTexts["create-durable-active"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["dc-adopted"].exists || app.buttons["dc-create"].exists || app.buttons["rs-start"].exists)
        try compositionTap(app,"dc-close")
        XCTAssertTrue(bar.waitForNonExistence(timeout:8))
        let counts = app.buttons["Back to counts"]
        _ = try XCTUnwrap(counts.waitForExistence(timeout:8) && counts.isHittable ? counts : nil);counts.tap()
        try compositionTap(app,"identity-drafts")
        _ = try XCTUnwrap(app.staticTexts["Fwd: Field notes"].waitForExistence(timeout:8) ? true : nil)
        XCTAssertEqual(app.buttons.matching(identifier:"dc-open").count,1)
        try compositionTap(app,"dc-open")
        XCTAssertTrue(app.navigationBars["Edit draft"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["dc-adopted"].exists)
        let subject = app.textFields["dc-subject"]
        _ = try XCTUnwrap(revealEditDraftControl(app,subject) ? subject : nil)
        XCTAssertEqual(subject.value as? String,"Fwd: Field notes")
        XCTAssertTrue(app.buttons["rs-start"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["rs-start"].isEnabled || app.buttons["rs-confirm"].exists)
        try compositionTap(app,"dc-close")
    }

    @MainActor func testRealV2NewBlindReviewCancelAndSubmit() throws {
        let app = try newRealV2Draft("",blind:true)
        let send = app.buttons["rs-start"]
        XCTAssertTrue(send.waitForExistence(timeout:10));XCTAssertTrue(send.isEnabled);send.tap()
        let bcc = app.textFields["rs-bcc-email"]
        XCTAssertTrue(bcc.waitForExistence(timeout:8));bcc.tap();bcc.typeText("wrong@example.test")
        let preflight = app.buttons["rs-bcc-review"]
        _ = try XCTUnwrap(revealEditDraftControl(app,preflight) ? preflight : nil);preflight.tap()
        XCTAssertTrue(app.staticTexts["rs-bcc-rejected"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["rs-confirm"].exists)
        _ = try XCTUnwrap(revealEditDraftControl(app,bcc,towardBottom:false) ? bcc : nil)
        bcc.tap();bcc.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:"wrong@example.test".count));bcc.typeText("blind@example.test")
        _ = try XCTUnwrap(revealEditDraftControl(app,preflight) ? preflight : nil);preflight.tap()
        let title = app.staticTexts["rs-preview-subject"]
        let blind = app.staticTexts["blind@example.test"], to = app.staticTexts["reader@example.test"]
        _ = try XCTUnwrap(revealEditDraftControl(app,to) ? to : nil)
        _ = try XCTUnwrap(revealEditDraftControl(app,blind) ? blind : nil)
        _ = try XCTUnwrap(revealEditDraftControl(app,title) ? title : nil);XCTAssertEqual(title.label,"probe real send")
        let content = app.staticTexts["rs-preview-body"]
        _ = try XCTUnwrap(revealEditDraftControl(app,content) ? content : nil);XCTAssertTrue(content.label.contains("Synthetic signature"))
        let shot = XCTAttachment(screenshot:app.screenshot());shot.name = "Real v2 exact review (synthetic Bcc)";shot.lifetime = .keepAlways;add(shot)
        let cancel = app.buttons["rs-cancel"]
        _ = try XCTUnwrap(revealEditDraftControl(app,cancel) ? cancel : nil);cancel.tap()
        XCTAssertTrue(send.waitForExistence(timeout:8));XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"rs-submitted").firstMatch.exists)
        send.tap();XCTAssertTrue(bcc.waitForExistence(timeout:8));bcc.tap();bcc.typeText("blind@example.test")
        _ = try XCTUnwrap(revealEditDraftControl(app,preflight) ? preflight : nil);preflight.tap()
        let confirm = app.buttons["rs-confirm"]
        _ = try XCTUnwrap(revealEditDraftControl(app,confirm) ? confirm : nil);confirm.tap()
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"rs-submitted").firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(send.exists || confirm.exists)
        let result = XCTAttachment(screenshot:app.screenshot());result.name = "Provider submitted, not delivered (synthetic)";result.lifetime = .keepAlways;add(result)
    }

    @MainActor private func realV2ReplyDraft(_ scenario: String) throws -> XCUIApplication {
        let app = try launchEditableFixture(audit:true,composition:true,singleReply:true,readerReply:true,historicalReply:true,unifiedCompose:true,realSend:scenario)
        selectWorkspaceTab(app,"Mail")
        let row = app.staticTexts["Field notes"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:8));row.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout:8))
        let reply = app.buttons["mail-reader-reply"]
        XCTAssertTrue(reply.waitForExistence(timeout:8));reply.tap()
        let quote = app.switches["dc-quote"].switches.firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout:8));quote.tap();XCTAssertEqual(quote.value as? String,"1")
        try compositionTap(app,"dc-preview")
        XCTAssertTrue(app.staticTexts["dc-local"].waitForExistence(timeout:8))
        let create = app.buttons["dc-create"]
        let bar = app.navigationBars["Reply"]
        for _ in 0..<6 {
            if create.exists && create.isHittable { break }
            let anchor = bar.coordinate(withNormalizedOffset:CGVector(dx:0.20,dy:1))
            anchor.withOffset(CGVector(dx:0,dy:275)).press(forDuration:0.08,thenDragTo:anchor.withOffset(CGVector(dx:0,dy:36)))
        }
        _ = try XCTUnwrap(create.exists && create.isHittable ? create : nil);create.tap();app.alerts.buttons["Create draft"].tap()
        return app
    }

    @MainActor private func reviewRealV2Reply(_ app: XCUIApplication) throws {
        let start = app.buttons["rs-start"]
        XCTAssertTrue(start.waitForExistence(timeout:10));XCTAssertTrue(start.isEnabled);start.tap()
        let recipient = app.staticTexts["answer@example.test"], title = app.staticTexts["rs-preview-subject"]
        _ = try XCTUnwrap(revealEditDraftControl(app,recipient) ? recipient : nil)
        _ = try XCTUnwrap(revealEditDraftControl(app,title) ? title : nil)
        XCTAssertEqual(title.label,"Re: Field notes")
        XCTAssertFalse(app.staticTexts["sender@example.test"].exists || app.staticTexts["copy@example.test"].exists)
        let confirm = app.buttons["rs-confirm"]
        _ = try XCTUnwrap(revealEditDraftControl(app,confirm) ? confirm : nil);confirm.tap()
    }

    @MainActor func testRealV2HistoricalUnthreadedReplySend() throws {
        let app = try realV2ReplyDraft("--fixture-real-send-unthreaded-reply")
        try reviewRealV2Reply(app)
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"rs-submitted").firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["rs-start"].exists || app.buttons["rs-confirm"].exists)
    }

    @MainActor func testRealV2ReplyUnknownReceiptOnly() throws {
        let app = try realV2ReplyDraft("--fixture-real-send-unknown")
        try reviewRealV2Reply(app)
        let start = app.buttons["rs-start"], confirm = app.buttons["rs-confirm"]
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"rs-unknown").firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(start.exists || confirm.exists)
        try compositionTap(app,"dc-close")
        selectWorkspaceTab(app,"Drafts")
        let recover = app.buttons["rs-recover"]
        _ = try XCTUnwrap(revealFormElement(app,recover) ? recover : nil);recover.tap()
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"rs-submitted").firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["rs-confirm"].exists)
    }

    @MainActor func testRealV2UnknownLineageHasNoSend() throws {
        let app = try newRealV2Draft("--fixture-real-send-lineage-unknown")
        XCTAssertFalse(app.buttons["rs-start"].waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["Send"].exists || app.buttons["rs-confirm"].exists)
        XCTAssertTrue(app.navigationBars["Edit draft"].exists)
    }

    @MainActor func testRealV2OldServerHasNoSend() throws {
        let app = try newRealV2Draft("--fixture-real-send-unavailable")
        // Capability probe may complete asynchronously but an unavailable old
        // server must never show or fall back to a Send action.
        XCTAssertFalse(app.buttons["rs-start"].waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["Send"].exists || app.buttons["rs-confirm"].exists)
        XCTAssertTrue(app.navigationBars["Edit draft"].exists)
    }
    #endif

    // On iPad the short Organize sheet can virtualize the second row when the
    // review actions appear. The last collection can be the underlying Inbox.
    @MainActor private func revealOrganizationControl(_ app: XCUIApplication, _ item: XCUIElement) throws {
        if item.waitForExistence(timeout: 2) && item.isHittable { return }
        let lists = app.collectionViews.containing(NSPredicate(format: "identifier BEGINSWITH %@", "org-"))
        let list = try XCTUnwrap(lists.count == 1 ? lists.element : nil, "Expected one Organize list")
        for delta: CGFloat in [-0.3, 0.3] {
            for _ in 0..<5 {
                if item.exists && item.isHittable { return }
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5 - delta / 2))
                let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5 + delta / 2))
                start.press(forDuration: 0.1, thenDragTo: end)
            }
        }
        _ = try XCTUnwrap(item.exists && item.isHittable ? item : nil, "Organize action unreachable")
    }

    @MainActor func testOrganizationCategoryResetAndRecoverableTrash() throws {
        let app = try launchEditableFixture(audit: true, organize: true)
        selectWorkspaceTab(app, "Mail")
        func button(_ id: String, _ index: Int = 0) -> XCUIElement {
            app.buttons.matching(identifier: id).element(boundBy: index)
        }
        func tap(_ id: String, _ index: Int = 0) throws {
            let item = button(id, index)
            if id != "open-mailbox-drawer" && id != "drawer-organize" {
                try revealOrganizationControl(app, item)
            }
            XCTAssertTrue(item.waitForExistence(timeout: 8), id)
            _ = try XCTUnwrap(revealFormElement(app, item) ? item : nil, id)
            item.tap()
        }
        func selectBoth() throws {
            try tap("org-address")
            try tap("org-item")
            try tap("org-item", 1)
        }
        func refresh() throws {
            XCTAssertTrue(app.staticTexts["org-confirmed"].waitForExistence(timeout: 8))
            try tap("org-refresh")
        }
        try tap("open-mailbox-drawer")
        try tap("drawer-organize")
        try tap("org-address")
        XCTAssertTrue(button("org-item").waitForExistence(timeout: 8))
        XCTAssertFalse(button("org-trash").exists)
        try tap("org-item")
        try tap("org-item", 1)
        try tap("org-category")
        try tap("Security")
        XCTAssertTrue(app.descendants(matching: .any)["org-category-effect"].waitForExistence(timeout: 8))
        try tap("org-cancel")
        XCTAssertFalse(app.staticTexts["org-confirmed"].exists)
        try tap("org-category")
        try tap("Security")
        try tap("org-confirm")
        try refresh()
        try selectBoth()
        for index in 0...1 {
            XCTAssertTrue(button("org-item", index).label.contains("Security"))
            XCTAssertTrue(button("org-item", index).label.contains("Manual"))
        }
        try tap("org-category")
        try tap("Use automatic category")
        XCTAssertTrue(app.staticTexts["org-reset-effect"].waitForExistence(timeout: 8))
        try tap("org-confirm")
        try refresh()
        try tap("org-address")
        XCTAssertTrue(button("org-item").waitForExistence(timeout: 8))
        XCTAssertTrue(button("org-item").label.contains("Automatic"))
        XCTAssertTrue(button("org-item").label.contains("Updates"))
        try tap("org-item")
        try tap("org-trash")
        XCTAssertTrue(app.staticTexts["org-trash-effect"].waitForExistence(timeout: 8))
        try tap("org-cancel")
        XCTAssertFalse(app.staticTexts["org-confirmed"].exists)
        try tap("org-trash")
        try tap("org-confirm")
        try refresh()
        try tap("org-address")
        XCTAssertTrue(button("org-item").waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "org-item").count, 1)
        XCTAssertTrue(button("org-item").label.contains("Ticket email:two"))
        XCTAssertTrue(button("org-item").label.contains("Unread"))
        try tap("org-done")
    }

    @MainActor func testOrganizationRequiresExplicitReview() throws {
        let app = try launchEditableFixture(audit: true, organize: true)
        selectWorkspaceTab(app, "Mail")
        func tap(_ id: String, index: Int = 0) throws {
            let item = app.buttons.matching(identifier: id).element(boundBy: index)
            if id.hasPrefix("org-") { try revealOrganizationControl(app, item) }
            XCTAssertTrue(item.waitForExistence(timeout: 8), id)
            _ = try XCTUnwrap(revealFormElement(app, item) ? item : nil, id)
            item.tap()
        }
        try tap("open-mailbox-drawer")
        try tap("drawer-organize")
        try tap("org-address")
        XCTAssertTrue(app.buttons["org-preview"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["org-preview"].isEnabled)
        try tap("org-item")
        try tap("org-item", index: 1)
        try tap("org-preview")
        try tap("org-star")
        try tap("org-cancel")
        XCTAssertFalse(app.staticTexts["org-confirmed"].exists)
        try tap("org-star")
        try tap("org-confirm")
        XCTAssertTrue(app.staticTexts["org-confirmed"].waitForExistence(timeout: 8))
        try tap("org-refresh")
        try tap("org-label")
        let field = app.textFields["org-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Tickets")
        try tap("org-rename")
        try tap("org-confirm")
        XCTAssertTrue(app.staticTexts["org-confirmed"].waitForExistence(timeout: 8))
        try tap("org-refresh")
        XCTAssertTrue(app.buttons["org-label"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["org-label"].label, "Tickets")
        try tap("org-label")
        try tap("org-delete")
        XCTAssertTrue(app.staticTexts["This removes the label from every linked message. All messages are kept."].exists)
        try tap("org-confirm")
        XCTAssertTrue(app.staticTexts["org-confirmed"].waitForExistence(timeout: 8))
        try tap("org-refresh")
        XCTAssertTrue(app.buttons["org-address"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["org-label"].exists)
        try tap("org-done")
        XCTAssertTrue(app.staticTexts["fixture-read-audit"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
    }

    @MainActor func testVerifiedCollectionsOpenOnlyExactPlainText() throws {
        let app = try launchEditableFixture(audit: true, verified: true)
        selectWorkspaceTab(app, "Mail")
        let drawer = app.buttons["open-mailbox-drawer"]
        for source in ["starred", "label", "archive"] {
            XCTAssertTrue(drawer.waitForExistence(timeout: 8))
            drawer.tap()
            let entry = app.buttons[source == "archive" ? "Archive" : source == "label" ? "drawer-labels" : "drawer-starred"]
            XCTAssertTrue(entry.waitForExistence(timeout: 8))
            entry.tap()
            if source == "label" {
                XCTAssertTrue(app.buttons["Travel"].waitForExistence(timeout: 8))
                app.buttons["Travel"].tap()
            }
            let open = app.buttons["verified-collection-open"]
            XCTAssertTrue(open.waitForExistence(timeout: 8))
            open.tap()
            let item = app.buttons["verified-message"]
            XCTAssertTrue(item.waitForExistence(timeout: 8))
            let body = app.staticTexts["verified-message-body"]
            XCTAssertFalse(body.exists)
            item.tap()
            XCTAssertTrue(app.staticTexts["copy@example.test"].waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts["team@example.test"].exists)
            XCTAssertTrue(revealFormElement(app, body, requireHittable: false))
            XCTAssertEqual(body.label, "Full \(source) <b>ticket</b>")
            XCTAssertFalse(app.webViews.firstMatch.exists || app.links.firstMatch.exists)
            XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
            app.buttons["Back to messages"].tap()
            XCTAssertTrue(item.waitForExistence(timeout: 8))
            XCTAssertFalse(body.exists)
            app.buttons["verified-close"].tap()
            XCTAssertTrue(open.waitForExistence(timeout: 8))
            if source != "archive" {
                XCTAssertTrue(app.staticTexts[source == "label" ? "Arrival time" : "Museum tickets"].exists)
                XCTAssertEqual(app.buttons["Done"].value as? String, "0")
                app.buttons["Done"].tap()
            }
        }
        XCTAssertTrue(app.buttons["Archived test message"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
    }

    @MainActor func testCrossFolderCollectionsPreserveSplitReader() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires a native iPad")
        let previous = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = previous }
        let app = try launchEditableFixture(audit: true)
        let drawer = app.buttons["open-mailbox-drawer"]
        selectWorkspaceTab(app, "Mail")
        app.buttons["Load more messages"].tap()
        let row = app.buttons["Second test message"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
        row.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        drawer.tap()
        app.buttons["drawer-starred"].tap()
        XCTAssertTrue(app.staticTexts["Museum tickets"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Archive"].exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        let list = app.collectionViews.containing(.staticText, identifier: "Museum tickets").element
        list.buttons["Load more messages"].tap()
        XCTAssertTrue(app.staticTexts["Ferry receipt"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Sent"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "collection-read-text").count, 1)
        app.buttons["collection-read-text"].tap()
        let text = app.staticTexts["collection-plain-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertEqual(text.label, "<b>Admit two</b>")
        XCTAssertTrue(app.staticTexts["Museum tickets"].exists && app.staticTexts["Archive"].exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        XCTAssertFalse(app.webViews.firstMatch.exists || app.links.firstMatch.exists)
        app.buttons["Back to messages"].tap()
        XCTAssertTrue(app.staticTexts["Ferry receipt"].waitForExistence(timeout: 8))
        XCTAssertFalse(text.exists)
        app.buttons["Refresh collection"].tap()
        XCTAssertTrue(app.staticTexts["Ferry receipt"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Museum tickets"].waitForExistence(timeout: 8))
        let done = app.buttons["Done"]
        XCTAssertEqual(done.value as? String, "0")
        done.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
    }

    @MainActor func testCollectionSearchPreservesLabelAndStarredScope() throws {
        let app = try launchEditableFixture(audit: true)
        selectWorkspaceTab(app, "Mail")
        let drawer = app.buttons["open-mailbox-drawer"]
        let editor = app.buttons["collection-search"]
        let entry = app.textFields["collection-query"]
        let applied = app.staticTexts["collection-applied-query"]
        for labeled in [true, false] {
            drawer.tap()
            app.buttons[labeled ? "drawer-labels" : "drawer-starred"].tap()
            if labeled {
                XCTAssertTrue(app.buttons["Travel"].waitForExistence(timeout: 8))
                XCTAssertFalse(editor.exists)
                app.buttons["Travel"].tap()
            }
            let original = app.staticTexts[labeled ? "Arrival time" : "Museum tickets"]
            XCTAssertTrue(original.waitForExistence(timeout: 8))
            editor.tap()
            let query = labeled ? "Arrival" : "Museum"
            entry.tap()
            entry.typeText(query)
            let filters = app.segmentedControls["collection-filter"]
            XCTAssertEqual(filters.buttons["Starred"].exists, labeled)
            filters.buttons["Unread"].tap()
            XCTAssertTrue(original.exists && !applied.exists)
            app.buttons["collection-apply"].tap()
            XCTAssertTrue(applied.waitForExistence(timeout: 8))
            XCTAssertEqual(applied.label, query)
            if labeled {
                XCTAssertTrue(app.staticTexts["No messages"].waitForExistence(timeout: 8))
                XCTAssertFalse(original.exists)
                XCTAssertTrue(app.staticTexts["Travel"].exists)
            } else {
                app.buttons["collection-read-text"].tap()
                XCTAssertTrue(app.staticTexts["collection-plain-text"].waitForExistence(timeout: 8))
                app.buttons["Back to messages"].tap()
                XCTAssertEqual(applied.label, query)
            }
            app.buttons["collection-clear"].tap()
            XCTAssertTrue(applied.waitForNonExistence(timeout: 8))
            XCTAssertTrue(original.waitForExistence(timeout: 8))
            if labeled {
                app.buttons["Back to labels"].tap()
                XCTAssertTrue(app.buttons["Travel"].waitForExistence(timeout: 8))
                let create = app.buttons["New label"]
                XCTAssertTrue(create.waitForExistence(timeout: 5))
                create.tap()
                XCTAssertTrue(app.textFields["Label name"].waitForExistence(timeout: 5))
                app.buttons["Cancel"].tap()
            }
            XCTAssertEqual(app.buttons["Done"].value as? String, "0")
            app.buttons["Done"].tap()
            XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        }
    }

    @MainActor private func openMailLayout(_ app: XCUIApplication, alreadyInSettings: Bool = false) throws {
        if !alreadyInSettings { selectWorkspaceTab(app, "Settings") }
        let compact = app.switches["Compact message list"]
        if !compact.waitForExistence(timeout: 1) {
            let link = app.buttons["mail-layout"]
            _ = try XCTUnwrap(revealFormElement(app, link) ? link : nil)
            link.tap()
        }
        _ = try XCTUnwrap(compact.waitForExistence(timeout: 5) ? compact : nil)
    }

    @MainActor private func changeLayoutSwitch(_ app: XCUIApplication, _ label: String, to on: Bool) throws {
        let control = app.switches[label]
        _ = try XCTUnwrap(revealFormElement(app, control) ? control : nil)
        XCTAssertEqual(control.value as? String, on ? "0" : "1")
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(control.value as? String, on ? "1" : "0")
    }

    @MainActor func testCompactMailListHidesOnlyPreviewWithoutRefetch() throws {
        let app = launchReadOnlyFixture(messageLabels: true, layoutAudit: true)
        let first = app.buttons["Your library hold is ready"]
        let audit = app.staticTexts["fixture-layout-audit"]
        _ = try XCTUnwrap(first.waitForExistence(timeout: 10) ? first : nil)
        let original = try XCTUnwrap(first.value as? String)
        let preview = "The book is at the front desk through Sunday."
        XCTAssertTrue(original.hasSuffix(preview))
        XCTAssertTrue(original.contains("Labels, Reading, Travel") && original.contains("Starred"))
        let height = first.frame.height
        XCTAssertEqual(audit.label, "1/0/0")
        try openMailLayout(app)
        XCTAssertEqual(app.switches["Side-by-side reading"].exists, UIDevice.current.userInterfaceIdiom == .pad)
        try changeLayoutSwitch(app, "Compact message list", to: true)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.value as? String, String(original.dropLast(preview.count + 2)))
        XCTAssertLessThan(first.frame.height, height)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
        XCTAssertEqual(audit.label, "1/0/0")
        try openMailLayout(app)
        try changeLayoutSwitch(app, "Compact message list", to: false)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.value as? String, original)
        XCTAssertEqual(audit.label, "1/0/0")
    }

    @MainActor func testIPadMailLayoutKeepsOneReaderAndNoExtraRequest() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires a native iPad")
        let app = launchReadOnlyFixture(messageLabels: true, layoutAudit: true)
        let first = app.buttons["Your library hold is ready"]
        let body = app.staticTexts["mail-reader-body"]
        let audit = app.staticTexts["fixture-layout-audit"]
        _ = try XCTUnwrap(first.waitForExistence(timeout: 10) ? first : nil)
        let width = first.frame.width
        first.tap()
        _ = try XCTUnwrap(body.waitForExistence(timeout: 8) ? body : nil)
        let opened = body.label
        XCTAssertFalse(opened.isEmpty)
        XCTAssertEqual(audit.label, "1/1/0")
        try openMailLayout(app)
        let picker = app.buttons["mail-list-width"]
        _ = try XCTUnwrap(revealFormElement(app, picker) ? picker : nil)
        picker.tap()
        app.buttons["Wide"].tap()
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(first.frame.width, width)
        XCTAssertEqual(body.label, opened)
        XCTAssertEqual(audit.label, "1/1/0")
        try openMailLayout(app)
        try changeLayoutSwitch(app, "Side-by-side reading", to: false)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertEqual(body.label, opened)
        XCTAssertEqual(app.staticTexts.matching(identifier: "mail-reader-body").count, 1)
        XCTAssertEqual(audit.label, "1/1/0")
        try openMailLayout(app)
        try changeLayoutSwitch(app, "Side-by-side reading", to: true)
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue((first.value as? String ?? "").contains("Selected"))
        XCTAssertGreaterThan(first.frame.width, width)
        XCTAssertEqual(body.label, opened)
        XCTAssertEqual(audit.label, "1/1/0")
    }

    @MainActor func testIPadLayoutSettingsSuspendDwellUntilMailReturns() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires a native iPad")
        let app = try launchEditableFixture(audit: true)
        selectWorkspaceTab(app, "Mail")
        app.buttons["Load more messages"].tap()
        let second = app.buttons["Second test message"]
        _ = try XCTUnwrap(second.waitForExistence(timeout: 8) ? second : nil)
        XCTAssertTrue((second.value as? String ?? "").contains("Unread"))
        // Two sequential waitForExistence calls each poll after one second.
        // Resolve the tab first so the reader is still inside its dwell window.
        let settings = workspaceTab(app, "Settings")
        _ = try XCTUnwrap(settings.waitForExistence(timeout: 8) && settings.isHittable ? settings : nil)
        let body = app.staticTexts["mail-reader-body"]
        second.tap()
        _ = try XCTUnwrap(body.exists ? body : nil)
        settings.tap()
        try openMailLayout(app, alreadyInSettings: true)
        try changeLayoutSwitch(app, "Side-by-side reading", to: false)
        func waitPastDwell() {
            let idle = expectation(description: "Wait beyond visible read delay")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { idle.fulfill() }
            wait(for: [idle], timeout: 8)
        }
        waitPastDwell()
        let mail = workspaceTab(app, "Mail")
        _ = try XCTUnwrap(mail.waitForExistence(timeout: 5) && mail.isHittable ? mail : nil)
        // Sample zero while still in Settings. Tab animation and XCUI polling
        // can take longer than the full dwell. Verify the recorded first write
        // against the return gesture instead of sampling after animation.
        XCTAssertEqual(app.staticTexts["fixture-layout-read-audit"].label, "0")
        let returning = ProcessInfo.processInfo.systemUptime
        mail.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        waitPastDwell()
        let recorded = app.staticTexts["fixture-read-audit"].label.split(separator: "|")
        XCTAssertEqual(recorded.first, "1")
        let timestamp = try XCTUnwrap(recorded.last.flatMap { Double($0) })
        XCTAssertGreaterThanOrEqual(timestamp - returning, 2)
    }

    @MainActor func testReadOnlyMessageLabelsOpenScopedMailAndReturnToReader() throws {
        let app = launchReadOnlyFixture(messageLabels: true)
        let first = app.buttons["Your library hold is ready"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        let details = try XCTUnwrap(first.value as? String)
        XCTAssertTrue(details.contains("Labels, Reading, Travel"))
        first.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        let disclosure = app.buttons["Message labels"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        disclosure.tap()
        let travel = app.buttons["Travel"]
        XCTAssertTrue(travel.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Reading"].exists)
        travel.tap()
        XCTAssertTrue(app.staticTexts["Arrival time"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Travel"].exists)
        XCTAssertFalse(app.buttons["New label"].exists || app.buttons["Change labels"].exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        app.buttons["Back to labels"].tap()
        XCTAssertTrue(app.buttons["Reading"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["New label"].exists)
        XCTAssertEqual(app.buttons["Done"].value as? String, "0")
        app.buttons["Done"].tap()
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "The book is at the front desk through Sunday.")
        XCTAssertEqual(app.staticTexts["fixture-read-audit"].label, "0")
    }

    @MainActor func testReadOnlyCatalogCannotCreateLabels() {
        let app = launchReadOnlyFixture()
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        app.buttons["drawer-labels"].tap()
        XCTAssertTrue(app.buttons["Travel"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["New label"].exists || app.textFields["Label name"].exists)
    }

    @MainActor func testCreateLabelRequiresReviewAndSurvivesRefresh() throws {
        let app = try launchEditableFixture()
        selectWorkspaceTab(app, "Mail")
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        app.buttons["drawer-labels"].tap()
        let start = app.buttons["New label"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        let field = app.textFields["Label name"]
        field.tap()
        field.typeText("  Project   Notes ")
        let review = app.buttons["Review new label"]
        review.tap()
        let alert = app.alerts["Create this label?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["https://draft-expiry.synthetic.example\nProject Notes"].exists)
        alert.buttons["Cancel"].tap()
        let created = app.buttons["Project Notes"]
        XCTAssertFalse(created.exists)
        review.tap()
        alert.buttons["Create label"].tap()
        XCTAssertTrue(app.staticTexts["Label created."].waitForExistence(timeout: 8))
        XCTAssertTrue(created.exists && app.buttons["Travel"].exists)
        app.buttons["Refresh collection"].tap()
        XCTAssertTrue(app.staticTexts["Label created."].waitForNonExistence(timeout: 5))
        XCTAssertTrue(created.waitForExistence(timeout: 8))
        created.tap()
        XCTAssertTrue(app.staticTexts["Project Notes"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Back to labels"].exists)
        XCTAssertFalse(app.buttons["New label"].exists || app.buttons["Rename"].exists)
    }

    @MainActor func testExplicitLabelCatalogAndReturn() throws {
        let app = try launchEditableFixture()
        selectWorkspaceTab(app, "Mail")
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        drawer.tap()
        app.buttons["drawer-labels"].tap()
        let label = app.buttons["Travel"]
        XCTAssertTrue(label.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Arrival time"].exists)
        label.tap()
        XCTAssertTrue(app.staticTexts["Arrival time"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Drafts"].exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        app.buttons["collection-read-text"].tap()
        let text = app.staticTexts["collection-plain-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertEqual(text.label, "<i>Arriving at noon</i>")
        XCTAssertTrue(app.staticTexts["Travel"].exists && app.staticTexts["Drafts"].exists)
        XCTAssertFalse(app.staticTexts["Hidden synthetic content"].exists)
        XCTAssertFalse(app.buttons["Send"].exists || app.buttons["Save"].exists)
        app.buttons["Back to messages"].tap()
        XCTAssertTrue(app.staticTexts["Arrival time"].waitForExistence(timeout: 8))
        XCTAssertFalse(text.exists)
        app.buttons["Back to labels"].tap()
        XCTAssertTrue(label.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Arrival time"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(drawer.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Load more messages"].exists)
    }

    @MainActor func testTrashSuspendsSplitReaderDwell() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires a native iPad")
        let previous = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = previous }
        func waitPastDwell() {
            let dwell = expectation(description: "Past two-second read delay")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { dwell.fulfill() }
            wait(for: [dwell], timeout: 8)
        }
        let app = try launchEditableFixture(audit: true, restore: true)
        let probe = app.staticTexts["fixture-read-audit"]
        let drawer = app.buttons["open-mailbox-drawer"]
        selectWorkspaceTab(app, "Mail")
        app.buttons["Load more messages"].tap()
        let row = app.buttons["Second test message"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
        row.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        drawer.tap()
        let trash = app.buttons["drawer-trash"]
        XCTAssertTrue(trash.waitForExistence(timeout: 8))
        waitPastDwell()
        trash.tap()
        XCTAssertTrue(app.staticTexts["Library return"].waitForExistence(timeout: 8))
        waitPastDwell()
        let done = app.buttons["Done"]
        XCTAssertEqual(done.value as? String, "0")
        app.buttons["Restorable items"].tap()
        XCTAssertTrue(app.staticTexts["Field notes"].waitForExistence(timeout: 8))
        waitPastDwell()
        app.buttons["Back to Trash"].tap()
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertEqual(done.value as? String, "0")
        let closing = ProcessInfo.processInfo.systemUptime
        done.tap()
        XCTAssertEqual(probe.label, "0")
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        waitPastDwell()
        let audit = probe.label.split(separator: "|")
        XCTAssertEqual(audit.first, "1")
        let first = try XCTUnwrap(audit.last.flatMap { Double($0) })
        XCTAssertGreaterThanOrEqual(first - closing, 2)
        XCTAssertTrue(body.exists)
        app.navigationBars["Message"].buttons["triage-menu-email:demo-inbound-second"].tap()
        let unread = app.alerts.buttons["Mark as unread"]
        XCTAssertTrue(unread.waitForExistence(timeout: 8))
        unread.tap()
        app.buttons["Load more messages"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        waitPastDwell()
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
        XCTAssertEqual(probe.label, "2|\(first)")
    }

    @MainActor func testSingleMessageLabelReviewAndConfirmation() throws {
        let app = try launchEditableFixture()
        selectWorkspaceTab(app, "Mail")
        app.buttons["open-mailbox-drawer"].tap()
        app.buttons["Archive"].tap()
        let row = app.buttons["Archived test message"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout: 8))
        let menuID = "triage-menu-email:demo-archive"
        let option = app.buttons["message-label-label-1"]
        for step in 0...2 {
            let menu = step == 0 ? app.navigationBars["Message"].buttons[menuID] : app.buttons[menuID]
            XCTAssertTrue(menu.waitForExistence(timeout: 8))
            menu.tap()
            app.alerts.buttons["Change labels"].tap()
            XCTAssertTrue(option.waitForExistence(timeout: 8))
            XCTAssertTrue(option.label.contains("Travel"))
            let action = step == 1 ? "Remove label" : "Add label"
            XCTAssertTrue(option.label.contains(action))
            if step == 2 {
                app.navigationBars["Change labels"].buttons["Cancel"].tap()
                break
            }
            option.tap()
            let confirm = app.alerts.buttons[action]
            XCTAssertTrue(confirm.waitForExistence(timeout: 8))
            let context = app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Travel")).firstMatch
            XCTAssertTrue(context.label.contains("Archived test message"))
            XCTAssertTrue(context.label.contains("archive@demo.example"))
            XCTAssertTrue(context.label.contains("https://draft-expiry.synthetic.example"))
            if step == 0 {
                app.alerts.buttons["Cancel"].tap()
                XCTAssertTrue(option.waitForExistence(timeout: 8))
                XCTAssertTrue(option.label.contains("Add label"))
                option.tap()
            }
            confirm.tap()
            XCTAssertTrue(option.waitForNonExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts["Message updated."].waitForExistence(timeout: 8))
            XCTAssertEqual(app.staticTexts["active-mailbox"].label, "Archive")
        }
        XCTAssertTrue(option.waitForNonExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
    }

    @MainActor func testExplicitArchiveFlagsPreserveFolder() throws {
        let app = try launchEditableFixture()
        selectWorkspaceTab(app, "Mail")
        app.buttons["open-mailbox-drawer"].tap()
        app.buttons["Archive"].tap()
        let row = app.buttons["Archived test message"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout: 8))
        let dwell = expectation(description: "Archive stays unread beyond Inbox dwell")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { dwell.fulfill() }
        wait(for: [dwell], timeout: 8)
        let menuID = "triage-menu-email:demo-archive"
        let readerMenu = app.navigationBars["Message"].buttons[menuID]
        readerMenu.tap()
        XCTAssertTrue(app.alerts.buttons["Mark as read"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.alerts.buttons["Move to Inbox"].exists)
        XCTAssertTrue(app.alerts.buttons["Star message"].exists)
        XCTAssertFalse(app.alerts.buttons["Archive message"].exists)
        app.alerts.buttons["Cancel"].tap()
        for (action, read, star) in [("Mark as read", true, false), ("Star message", true, true),
                                     ("Mark as unread", false, true), ("Remove star", false, false)] {
            let menu = action == "Mark as read" ? readerMenu : app.buttons[menuID]
            XCTAssertTrue(menu.waitForExistence(timeout: 8))
            menu.tap()
            let choice = app.alerts.buttons[action]
            XCTAssertTrue(choice.waitForExistence(timeout: 8))
            choice.tap()
            let expected = NSPredicate(format: star ? "value CONTAINS %@ AND value CONTAINS 'Starred'"
                                                   : "value CONTAINS %@ AND NOT (value CONTAINS 'Starred')",
                                       read ? "Read" : "Unread")
            let changed = XCTNSPredicateExpectation(predicate: expected, object: row)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 8), .completed)
            XCTAssertTrue(app.staticTexts["Message updated."].waitForExistence(timeout: 8))
            XCTAssertEqual(app.staticTexts["active-mailbox"].label, "Archive")
        }
    }

    @MainActor func testDelayedReadKeepsOpenedBodyAndManualUnreadWins() throws {
        let app = try launchEditableFixture()
        let automatic = app.switches["Automatically mark opened messages as read"]
        guard revealFormElement(app, automatic) else { return }
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(app, "Mail")
        app.buttons["Load more messages"].tap()
        let row = app.buttons["Second test message"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
        row.tap()
        let body = app.staticTexts["mail-reader-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        let content = body.label
        let menu = app.navigationBars["Message"].buttons["triage-menu-email:demo-inbound-second"]
        // When automatic read is off, opening the actual body and waiting
        // longer than the dwell must not change the available manual action.
        let offDwell = expectation(description: "Off dwell elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { offDwell.fulfill() }
        self.wait(for: [offDwell], timeout: 8)
        menu.tap()
        XCTAssertTrue(app.alerts.buttons["Mark as read"].waitForExistence(timeout: 8))
        app.alerts.buttons["Cancel"].tap()
        selectWorkspaceTab(app, "Settings")
        guard revealFormElement(app, automatic) else { return }
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(app, "Mail")
        // Wait for the actual status-derived action, not a cosmetic timer.
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: menu)
        let dwell = expectation(description: "Dwell elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { dwell.fulfill() }
        self.wait(for: [dwell, wait], timeout: 10)
        XCTAssertEqual(body.label, content)
        menu.tap()
        XCTAssertTrue(app.alerts.buttons["Mark as unread"].waitForExistence(timeout: 8))
        app.alerts.buttons["Mark as unread"].tap()
        XCTAssertTrue(app.staticTexts["active-mailbox"].waitForExistence(timeout: 8))
        app.buttons["Load more messages"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
        app.buttons["open-mailbox-drawer"].tap()
        let inbox = app.buttons["Inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 8))
        XCTAssertEqual(inbox.value as? String, "1 unread")
    }

    @MainActor func testDraftSave401RetainsTextUntilExplicitDiscard() {
        exerciseDraftSave401RetainsTextUntilExplicitDiscard()
    }

    @MainActor func testDraftSave401InIPadLandscape() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires a native iPad")
        exerciseDraftSave401RetainsTextUntilExplicitDiscard(expectLandscape: true)
    }

    @MainActor private func exerciseDraftSave401RetainsTextUntilExplicitDiscard(expectLandscape: Bool = false) {
        let device = XCUIDevice.shared
        let previous = device.orientation
        // Restoring .unknown can leave the next test behind the landscape keyboard.
        defer { device.orientation = previous.isValidInterfaceOrientation ? previous : .portrait }
        device.orientation = expectLandscape ? .landscapeLeft : .portrait

        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if expectLandscape {
            let landscape = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
            wait(for: [landscape], timeout: 8)
            XCTAssertGreaterThan(app.frame.width, app.frame.height)
        } else {
            let portrait = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.frame.height > app.frame.width }, object: nil)
            wait(for: [portrait], timeout: 8)
            XCTAssertGreaterThan(app.frame.height, app.frame.width)
        }
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://draft-expiry.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        guard revealFormElement(app, username) else { return }
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        guard revealFormElement(app, password) else { return }
        password.tap()
        password.typeText("synthetic-only")
        let connect = app.buttons["Connect"]
        guard revealFormElement(app, connect) else { return }
        connect.tap()
        selectWorkspaceTab(app, "Drafts")
        XCTAssertTrue(app.staticTexts["Plain-text drafts"].waitForExistence(timeout: 8))
        guard revealFormElement(app, app.staticTexts["Browse saved drafts as read-only text."],
                                requireHittable: false),
              revealFormElement(app, app.staticTexts["Enable mailbox changes in Settings to save plain-text drafts."],
                                requireHittable: false) else { return }
        XCTAssertFalse(app.buttons["New plain-text draft"].exists)
        selectWorkspaceTab(app, "Settings")
        let origin = app.staticTexts["reviewed-server-origin"]
        guard revealFormElement(app, origin, requireHittable: false) else { return }
        XCTAssertEqual(origin.label, "https://draft-expiry.synthetic.example")
        guard revealFormElement(app, app.staticTexts["Signed in"], requireHittable: false) else { return }
        let enable = app.switches["Allow mailbox changes for this session"]
        guard revealFormElement(app, enable) else { return }
        XCTAssertEqual(enable.value as? String, "0")
        enable.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        selectWorkspaceTab(app, "Drafts")
        let start = app.buttons["New plain-text draft"]
        guard revealFormElement(app, start) else { return }
        start.tap()
        let subject = app.textFields["Subject"]
        let editorOrigin = app.staticTexts["draft-editor-origin"]
        guard revealFormElement(app, editorOrigin, requireHittable: false) else { return }
        XCTAssertEqual(editorOrigin.label, "https://draft-expiry.synthetic.example")
        let save = app.buttons["Save draft"]
        guard revealFormElement(app, save, requireHittable: false) else { return }
        XCTAssertFalse(save.isEnabled)
        guard revealFormElement(app, app.staticTexts["draft-subject-byte-count"],
                                towardBottom: false, requireHittable: false) else { return }
        XCTAssertEqual(app.staticTexts["draft-subject-byte-count"].label, "0 / 998 bytes")
        guard revealFormElement(app, subject, towardBottom: false) else { return }
        subject.tap()
        subject.typeText("Unsaved subject")
        guard revealFormElement(app, app.staticTexts["draft-subject-byte-count"],
                                requireHittable: false) else { return }
        XCTAssertEqual(app.staticTexts["draft-subject-byte-count"].label, "15 / 998 bytes")
        // In landscape the keyboard can cover the editor while the drawer's
        // collection remains scrollable behind the sheet. Finish subject input first.
        if expectLandscape {
            let done = app.buttons["draft-keyboard-done"]
            if done.exists && done.isHittable { done.tap() }
        }
        let body = app.textViews["Draft body"]
        guard revealFormElement(app, body) else { return }
        body.tap()
        body.typeText("Unsaved body must remain")
        // A larger writing surface may put the count and Save below the keyboard.
        revealDraftAction(app, save)
        guard revealFormElement(app, app.staticTexts["draft-body-byte-count"],
                                towardBottom: false, requireHittable: false) else { return }
        assertDraftByteCount(app, identifier: "draft-body-byte-count", used: 24, limit: 2048)
        revealDraftAction(app, save)
        XCTAssertTrue(save.isEnabled)
        XCTAssertFalse(app.buttons["Send"].exists)
        attachDraftScreenshot(app, name: "Draft editor before confirmation", origin: "https://draft-expiry.synthetic.example")
        save.tap()
        XCTAssertTrue(app.alerts.buttons["Save to this server"].waitForExistence(timeout: 8))
        app.alerts.buttons["Keep editing"].tap()
        guard revealFormElement(app, body, towardBottom: false) else { return }
        XCTAssertEqual(body.value as? String, "Unsaved body must remain")
        revealDraftAction(app, save)
        save.tap()
        app.alerts.buttons["Save to this server"].tap()
        let retiredSubject = app.staticTexts["retired-draft-subject"]
        // Retirement may reflow the native lazy form. Reach the recovery
        // action above long retained content, then verify both original fields.
        let copy = app.buttons["Copy draft text"]
        guard revealFormElement(app, copy, towardBottom: false) else { return }
        XCTAssertTrue(copy.isEnabled)
        attachDraftScreenshot(app, name: "Draft retirement and recovery", origin: "https://draft-expiry.synthetic.example")
        guard revealFormElement(app, retiredSubject, requireHittable: false) else { return }
        XCTAssertEqual(retiredSubject.label, "Unsaved subject")
        let retiredBody = app.staticTexts["retired-draft-body"]
        guard revealFormElement(app, retiredBody, requireHittable: false) else { return }
        XCTAssertEqual(retiredBody.label, "Unsaved body must remain")
        guard revealFormElement(app, save, requireHittable: false) else { return }
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(app.textViews["Draft body"].exists)
        XCTAssertFalse(app.buttons["Send"].exists)
        app.buttons["Close"].tap()
        app.alerts.buttons["Keep editing"].tap()
        guard revealFormElement(app, retiredSubject, towardBottom: false,
                                requireHittable: false) else { return }
        XCTAssertEqual(retiredSubject.label, "Unsaved subject")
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
        XCTAssertTrue(app.staticTexts["active-mailbox"].waitForExistence(timeout: 8))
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
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let move = app.alerts.buttons["Move to Inbox"]
        XCTAssertTrue(move.waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.buttons["Mark test message read"].exists)
        XCTAssertFalse(app.alerts.buttons["Unstar test message"].exists)
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(row.exists)
        menu.tap()
        move.tap()
        XCTAssertTrue(app.staticTexts["No messages"].waitForExistence(timeout: 8))
        chooseMailOption(app, prefix: "Mailbox,", option: "Inbox")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("Unread"))
        chooseMailOption(app, prefix: "Message filter,", option: "Starred")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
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
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let restore = app.alerts["将这封邮件移回收件箱？"]
        XCTAssertTrue(restore.waitForExistence(timeout: 8))
        XCTAssertTrue(restore.buttons["移回收件箱"].exists)
        XCTAssertFalse(restore.buttons["将测试邮件标为已读"].exists)
        restore.buttons["取消"].tap()
        XCTAssertTrue(row.exists)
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

    @MainActor func testInstanceLibraryPersistsAndForgetsOnlySelectedPassword() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--fixture-instance-workspace"]
        app.launch()
        func login(_ origin: String, remember: Bool) {
            if app.buttons["add-connection"].exists { app.buttons["add-connection"].tap() }
            let address = app.textFields["HTTPS service address"]
            XCTAssertTrue(address.waitForExistence(timeout: 8))
            address.tap(); address.typeText(origin)
            app.buttons["Review server address"].tap()
            let username = app.textFields["Username"]
            XCTAssertTrue(username.waitForExistence(timeout: 8))
            username.tap(); username.typeText("fixture")
            let password = app.secureTextFields["Password"]
            password.tap(); password.typeText("synthetic-only")
            let done = app.buttons["connection-keyboard-done"]
            if done.isHittable { done.tap() }
            else if app.keyboards.buttons["Done"].isHittable { app.keyboards.buttons["Done"].tap() }
            if remember {
                let toggle = app.switches["remember-instance-password"]
                guard revealFormElement(app, toggle) else { return }
                XCTAssertTrue(toggle.isHittable)
                // The AX switch may encompass the full labeled form row.
                // Tap the actual trailing switch rather than its text label.
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
                let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: toggle)
                wait(for: [enabled], timeout: 4)
                XCTAssertEqual(toggle.value as? String, "1")
            }
            let connect = app.buttons["Connect"]
            guard revealFormElement(app, connect) else { return }
            XCTAssertTrue(connect.isHittable)
            connect.tap()
            XCTAssertTrue(app.staticTexts["mailbox-account"].waitForExistence(timeout: 12))
            XCTAssertEqual(app.staticTexts["mailbox-account"].value as? String, origin)
            if origin.contains("second") {
                XCTAssertEqual(app.staticTexts["mailbox-account"].label, "Connection 2 · fixture")
            }
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", origin)).firstMatch.exists)
        }
        func logout() {
            selectWorkspaceTab(app, "Settings")
            app.buttons["Change server or sign out"].tap()
            XCTAssertTrue(app.buttons["add-connection"].waitForExistence(timeout: 12))
            XCTAssertFalse(app.staticTexts["mailbox-account"].exists)
        }
        login("https://first.synthetic.example", remember: true)
        keepSyntheticScreenshot(app, name: "Compact mailbox")
        logout()
        login("https://second.synthetic.example", remember: false)
        logout()
        XCTAssertEqual(app.buttons.matching(identifier: "connection-card").count, 2)
        keepSyntheticScreenshot(app, name: "Two saved connection cards")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["add-connection"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "connection-card").count, 2)
        XCTAssertFalse(app.staticTexts["mailbox-account"].exists)
        let cards = app.buttons.matching(identifier: "connection-card")
        let first = cards.matching(NSPredicate(format: "label CONTAINS %@", "first.synthetic.example")).firstMatch
        XCTAssertTrue(first.exists)
        first.tap()
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, "https://first.synthetic.example")
        XCTAssertTrue(app.buttons["Connect"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Connect"].isEnabled, "Only the explicitly remembered password is loaded")
        XCTAssertFalse(app.staticTexts["mailbox-account"].exists)
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts["mailbox-account"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["mailbox-account"].value as? String, "https://first.synthetic.example")
        XCTAssertEqual(app.staticTexts["mailbox-account"].label, "Connection 1 · fixture")
        app.buttons["open-mailbox-drawer"].tap()
        XCTAssertEqual(app.staticTexts["drawer-server-origin"].label, "https://first.synthetic.example")
        app.buttons["close-mailbox-drawer"].tap()
        logout()
        let second = cards.matching(NSPredicate(format: "label CONTAINS %@", "second.synthetic.example")).firstMatch
        second.tap()
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, "https://second.synthetic.example")
        XCTAssertTrue(app.buttons["Connect"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Connect"].isEnabled, "No saved password for the second instance")
        app.buttons["back-to-connections"].tap()
        let manage = app.buttons.matching(identifier: "manage-connection").firstMatch
        manage.tap()
        app.buttons["Forget saved password"].tap()
        first.tap()
        XCTAssertFalse(app.buttons["Connect"].isEnabled)
        app.buttons["back-to-connections"].tap()
        manage.tap()
        app.buttons["Remove connection"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8))
        app.alerts.buttons["Remove"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "connection-card").count, 1)
        XCTAssertTrue(second.exists)
        app.buttons.matching(identifier: "manage-connection").firstMatch.tap()
        app.buttons["Remove connection"].tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.textFields["HTTPS service address"].waitForExistence(timeout: 8))
    }

    @MainActor func testDuplicateConnectionNamesKeepExactIdentityWhenSwitching() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--fixture-instance-workspace"]
        app.launch()
        func connectForm(_ origin: String, add: Bool) {
            if add {
                if app.buttons["add-connection"].exists { app.buttons["add-connection"].tap() }
                let address = app.textFields["HTTPS service address"]
                guard revealFormElement(app, address) else { return }
                address.tap(); address.typeText(origin)
                app.buttons["Review server address"].tap()
                let username = app.textFields["Username"]
                guard revealFormElement(app, username) else { return }
                username.tap(); username.typeText("fixture")
            }
            let password = app.secureTextFields["Password"]
            guard revealFormElement(app, password) else { return }
            password.tap(); password.typeText("synthetic-only")
            let done = app.buttons["connection-keyboard-done"]
            if done.isHittable { done.tap() }
            let connect = app.buttons["Connect"]
            guard revealFormElement(app, connect) else { return }
            connect.tap()
        }
        func verify(_ name: String, origin: String) {
            let account = app.staticTexts["mailbox-account"]
            XCTAssertTrue(account.waitForExistence(timeout: 12))
            XCTAssertEqual(account.label, name)
            XCTAssertEqual(account.value as? String, origin)
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", origin)).firstMatch.exists)
            keepSyntheticScreenshot(app, name: "Account-only " + name)
            app.buttons["open-mailbox-drawer"].tap()
            let drawerOrigin = app.staticTexts["drawer-server-origin"]
            XCTAssertTrue(drawerOrigin.waitForExistence(timeout: 8))
            XCTAssertEqual(drawerOrigin.label, origin)
            app.buttons["close-mailbox-drawer"].tap()
        }
        func logout() {
            selectWorkspaceTab(app, "Settings")
            app.buttons["Change server or sign out"].tap()
            XCTAssertTrue(app.buttons["add-connection"].waitForExistence(timeout: 12))
            XCTAssertFalse(app.staticTexts["mailbox-account"].exists)
        }
        let first = "https://first.synthetic.example"
        let second = "https://second.synthetic.example"
        connectForm(first, add: true)
        verify("fixture", origin: first)
        logout()
        connectForm(second, add: true)
        verify("Connection 2 · fixture", origin: second)
        logout()
        let cards = app.buttons.matching(identifier: "connection-card")
        let firstCard = cards.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Connection 1 · fixture", first)).firstMatch
        let secondCard = cards.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Connection 2 · fixture", second)).firstMatch
        XCTAssertTrue(firstCard.exists && secondCard.exists)
        firstCard.tap()
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, first)
        connectForm(first, add: false)
        verify("Connection 1 · fixture", origin: first)
        logout()
    }

    @MainActor func testConnectionLibraryUsesSimplifiedChinese() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.staticTexts["你的邮件，你的服务器。"].waitForExistence(timeout: 8))
        let address = app.textFields.firstMatch
        XCTAssertTrue(address.exists)
        address.tap(); address.typeText("https://first.synthetic.example")
        let review = app.buttons["核对服务器地址"].firstMatch
        if review.exists { review.tap() }
        else {
            let button = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "地址")).firstMatch
            XCTAssertTrue(button.exists)
            button.tap()
        }
        XCTAssertTrue(app.staticTexts["reviewed-server-origin"].waitForExistence(timeout: 8))
        keepSyntheticScreenshot(app, name: "Simplified Chinese connection review")
    }

    @MainActor func testCompactMailboxSearchIsProgressiveAndScopeIsPreserved() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap(); address.typeText("https://first.synthetic.example")
        app.buttons["Review server address"].tap()
        app.textFields["Username"].tap(); app.textFields["Username"].typeText("fixture")
        app.secureTextFields["Password"].tap(); app.secureTextFields["Password"].typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let first = app.buttons["Your library hold is ready"]
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        XCTAssertTrue(first.isHittable)
        XCTAssertFalse(app.textFields["Search this mailbox"].exists)
        let account = app.staticTexts["mailbox-account"]
        XCTAssertTrue(account.exists)
        XCTAssertEqual(account.label, "fixture")
        XCTAssertEqual(account.value as? String, "https://first.synthetic.example")
        // The exact origin is announced as the account accessibility value,
        // not rendered as a visible URL row in the mailbox.
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", "https://first.synthetic.example")).firstMatch.exists)
        let initialHeader = first.frame.minY - account.frame.minY
        XCTAssertLessThan(initialHeader, 140, "Compact header should fit within 140 points after the account")
        keepSyntheticScreenshot(app, name: "Account-only compact mailbox")
        app.buttons["open-mailbox-drawer"].tap()
        let drawerOrigin = app.staticTexts["drawer-server-origin"]
        XCTAssertTrue(drawerOrigin.waitForExistence(timeout: 8))
        XCTAssertEqual(drawerOrigin.label, "https://first.synthetic.example")
        app.buttons["close-mailbox-drawer"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertFalse(drawerOrigin.exists)
        revealMailboxSearch(app)
        let search = app.textFields["Search this mailbox"]
        search.tap(); search.typeText("Second test")
        app.buttons["Search"].tap()
        XCTAssertTrue(app.buttons["Second test message"].waitForExistence(timeout: 8))
        app.buttons["toggle-mail-search"].tap()
        XCTAssertFalse(search.exists)
        XCTAssertEqual(app.staticTexts["applied-mail-search"].label, "Second test")
        XCTAssertFalse(first.exists)
        app.buttons["Clear search"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["applied-mail-search"].exists)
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
        XCTAssertEqual(app.staticTexts["mailbox-account"].value as? String, "https://first.synthetic.example")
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
        revealMailboxSearch(app)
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
        chooseMailOption(app, prefix: "Message filter,", option: "Unread")
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertFalse(row.exists)
        chooseMailOption(app, prefix: "Message filter,", option: "Starred")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        chooseMailOption(app, prefix: "Message filter,", option: "All messages")
        app.buttons["open-mailbox-drawer"].tap()
        app.buttons["Archive"].tap()
        let archived = app.buttons["Archived test message"]
        XCTAssertTrue(archived.waitForExistence(timeout: 8))
        XCTAssertFalse(row.exists)
        archived.tap()
        XCTAssertTrue(app.staticTexts.matching(identifier: "mail-reader-body").matching(NSPredicate(format: "label == %@", "This test message is archived.")).firstMatch.waitForExistence(timeout: 8))
        returnToMail(app)
        app.buttons["open-mailbox-drawer"].tap()
        app.buttons["Sent"].tap()
        let sent = app.buttons["Thanks for holding the book"]
        XCTAssertTrue(sent.waitForExistence(timeout: 8))
        XCTAssertFalse(archived.exists)
        chooseMailOption(app, prefix: "Message filter,", option: "Needs attention")
        XCTAssertTrue(app.buttons["Delivery needs attention"].waitForExistence(timeout: 8))
        XCTAssertFalse(sent.exists)
        chooseMailOption(app, prefix: "Message filter,", option: "All messages")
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
        XCTAssertEqual(app.staticTexts["mailbox-account"].value as? String, "https://second.synthetic.example")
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
        XCTAssertFalse(app.staticTexts["Signed in"].exists)
        keepSyntheticLandingScreenshot(app, name: "Reviewed setup, no credentials entered")
        guard revealFormElement(app, app.staticTexts["Only sign in if this is your server."],
                                requireHittable: false) else { return }
        let disabledConnect = app.buttons["Connect"]
        guard revealFormElement(app, disabledConnect, requireHittable: false) else { return }
        XCTAssertFalse(disabledConnect.isEnabled)

        let username = app.textFields["Username"]
        guard revealFormElement(app, username, towardBottom: false) else { return }
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        guard revealFormElement(app, password) else { return }
        password.tap()
        password.typeText("synthetic-only")
        let connect = app.buttons["Connect"]
        guard revealFormElement(app, connect) else { return }
        connect.tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))

        selectWorkspaceTab(app, "Settings")
        guard revealFormElement(app, reviewed, requireHittable: false) else { return }
        XCTAssertEqual(reviewed.label, "https://first.synthetic.example")
        XCTAssertFalse(app.staticTexts["Address reviewed. This session is not authenticated yet."].exists)
        guard revealFormElement(app, app.staticTexts["Signed in"], requireHittable: false) else { return }
        let signOut = app.buttons["Change server or sign out"]
        guard revealFormElement(app, signOut) else { return }
        XCTAssertTrue(signOut.isEnabled)
        guard revealFormElement(app, appearancePicker(app)),
              revealFormElement(app, app.staticTexts["Synthetic test connection"], requireHittable: false) else { return }
        XCTAssertFalse(app.switches["Allow mailbox changes for this session"].exists)
        // At accessibility sizes the server row can be lazily removed while
        // inspecting the permissions below. Return to the exact synthetic
        // origin before the screenshot; never relax the safety guard.
        guard revealFormElement(app, reviewed, towardBottom: false, requireHittable: false) else { return }
        XCTAssertEqual(reviewed.label, "https://first.synthetic.example")
        keepSyntheticLandingScreenshot(app, name: "Authenticated synthetic settings")

        selectWorkspaceTab(app, "Drafts")
        XCTAssertTrue(app.staticTexts["Draft practice"].waitForExistence(timeout: 8))
        guard revealFormElement(app, app.staticTexts["Synthetic draft practice. No real mailbox is modified."],
                                requireHittable: false) else { return }
        let practice = app.buttons["Practice drafting"]
        guard revealFormElement(app, practice) else { return }
        XCTAssertTrue(practice.isEnabled)
        XCTAssertFalse(app.buttons["New plain-text draft"].exists)
        XCTAssertFalse(app.buttons["Send confirmed message"].exists)
        keepSyntheticLandingScreenshot(app, name: "Synthetic draft landing")
        selectWorkspaceTab(app, "Mail")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["mailbox-account"].value as? String, "https://first.synthetic.example")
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
        let account = app.staticTexts["mailbox-account"]
        let visible = (1...15).filter { app.buttons[String(format: "Synthetic message %03d", $0)].isHittable }
        print("CANDIDATE_MAILBOX firstY=\(first.frame.minY) accountY=\(account.frame.minY) visible=\(visible)")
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
            XCTAssertTrue(app.staticTexts["active-mailbox"].exists)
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
            revealMailboxSearch(app)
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

    /// Repeat the same row open/return cycle in the offline 500-row fixture.
    /// Measurements include XCTest interaction, waiting and a synthetic six-second
    /// detail delay; they are not local feedback latency or frame-rate metrics.
    @MainActor func testLargeMailboxTenReaderRoundTrips() throws {
        #if targetEnvironment(simulator)
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        try XCTSkipUnless(!isPad || app.frame.width >= 760,
                          "Use a regular-width iPad or compact iPhone simulator")
        XCTAssertFalse(UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory)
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
        XCTAssertEqual(app.staticTexts["mailbox-account"].value as? String, "https://large-list.synthetic.example")
        assertWorkspaceTabPlacement(app, top: isPad)
        let placeholder = app.descendants(matching: .any)["mail-reader-placeholder"].firstMatch
        XCTAssertEqual(placeholder.exists, isPad)
        let list = app.descendants(matching: .any)["mail-list"].firstMatch
        let target = app.buttons["Synthetic message 020"]
        XCTAssertFalse(target.isHittable, "The anchor must require an actual scroll")
        for _ in 0..<12 {
            if target.isHittable { break }
            if isPad {
                XCTAssertTrue(list.exists)
                list.swipeUp(velocity: .slow)
            } else {
                app.swipeUp(velocity: .slow)
            }
        }
        XCTAssertTrue(target.isHittable)
        let anchor = target.frame.midY
        let bodies = app.staticTexts.matching(identifier: "mail-reader-body")
        let body = bodies.firstMatch
        let close = app.buttons["close-split-reader"]
        var milliseconds: [Int] = []
        for request in 1...10 {
            XCTAssertTrue(target.isHittable)
            XCTAssertEqual(target.frame.midY, anchor, accuracy: 20)
            XCTAssertEqual(bodies.count, 0, "No retained body before open")
            let start = ProcessInfo.processInfo.systemUptime
            target.tap()
            XCTAssertTrue(app.descendants(matching: .any)["mail-reader-loading"].firstMatch.waitForExistence(timeout: 3),
                          "Visible loading on explicit open")
            XCTAssertTrue(body.waitForExistence(timeout: 12))
            XCTAssertEqual(bodies.count, 1)
            XCTAssertEqual(body.label, "Synthetic body for message 020. Request \(request).")
            XCTAssertEqual(app.staticTexts["mail-reader-subject"].label, "Synthetic message 020")
            XCTAssertEqual(app.staticTexts["reader-origin"].label, "https://large-list.synthetic.example")
            XCTAssertEqual(close.exists, isPad)
            if isPad {
                XCTAssertTrue(close.isHittable)
                XCTAssertTrue(target.isHittable)
                XCTAssertLessThan(target.frame.maxX, body.frame.minX)
            }

            returnToMail(app)
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                bodies.count == 0 && target.isHittable
            }, object: nil)
            wait(for: [settled], timeout: 8)
            XCTAssertEqual(bodies.count, 0, "No body retained after return")
            XCTAssertTrue(target.isHittable)
            XCTAssertEqual(target.frame.midY, anchor, accuracy: 20)
            XCTAssertEqual(placeholder.exists, isPad)
            let elapsed = Int(((ProcessInfo.processInfo.systemUptime - start) * 1_000).rounded())
            milliseconds.append(elapsed)
        }
        XCTAssertEqual(milliseconds.count, 10)
        let sorted = milliseconds.sorted()
        // Nearest-rank percentiles over these ten measured cycles (no warmup
        // excluded). Deliberately report wall-clock samples, not app metrics.
        let csv = "cycle,xcui_round_trip_ms\n" + milliseconds.enumerated().map { index, elapsed in
            "\(index + 1),\(elapsed)"
        }.joined(separator: "\n") + "\n"
        let attachment = XCTAttachment(string: csv)
        attachment.name = "Synthetic reader XCUI round trips (ms)"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("SYNTHETIC_READER_ROUNDTRIP_MS samples=\(milliseconds.map(String.init).joined(separator: ",")) p50=\(sorted[4]) p95=\(sorted[9])")
        #else
        throw XCTSkip("Dedicated synthetic simulator only")
        #endif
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
        app.buttons["open-mailbox-drawer"].tap()
        XCTAssertTrue(app.buttons["close-mailbox-drawer"].waitForExistence(timeout: 8))
        app.buttons["Inbox"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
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
        app.buttons["open-mailbox-drawer"].tap()
        XCTAssertTrue(app.buttons["close-mailbox-drawer"].waitForExistence(timeout: 8))
        app.buttons["close-mailbox-drawer"].tap()
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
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

    @MainActor func testIPadLiveAccessibilityTypePreservesReaderRoute() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLAREMAIL_LIVE_DYNAMIC_TYPE_TEST"] == "1",
                          "Run only with the dedicated simulator type-change harness")
        XCTAssertEqual(UIDevice.current.userInterfaceIdiom, .pad)
        XCTAssertFalse(UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory)
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertGreaterThanOrEqual(app.frame.width, 760)
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        address.typeText("https://large-list.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        guard revealFormElement(app, username) else { return }
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        guard revealFormElement(app, password) else { return }
        password.tap()
        password.typeText("synthetic-only")
        let connect = app.buttons["Connect"]
        guard revealFormElement(app, connect) else { return }
        connect.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mail-reader-placeholder"].firstMatch.waitForExistence(timeout: 8))
        let target = app.buttons["Synthetic message 020"]
        let list = app.descendants(matching: .any)["mail-list"].firstMatch
        for _ in 0..<12 {
            if target.isHittable { break }
            list.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(target.isHittable)
        target.tap()
        let close = app.buttons["close-split-reader"]
        let bodyQuery = app.staticTexts.matching(identifier: "mail-reader-body")
        let body = bodyQuery.element
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        XCTAssertTrue(body.waitForExistence(timeout: 12))
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTContext.runActivity(named: "FLAREMAIL_LIVE_TYPE_READY_MAX") { _ in
            let compact = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in !close.exists && bodyQuery.count == 1 }, object: nil)
            wait(for: [compact], timeout: 35)
        }
        XCTAssertFalse(close.exists)
        XCTAssertEqual(bodyQuery.count, 1, "Single settled compact reader")
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        for title in ["Mail", "Drafts", "Settings"] { XCTAssertTrue(workspaceTab(app, title).exists) }
        keepSyntheticScreenshot(app, name: "Live accessibility single-pane reader")
        XCTContext.runActivity(named: "FLAREMAIL_LIVE_TYPE_READY_STANDARD") { _ in
            let split = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in
                    close.exists && close.isHittable && bodyQuery.count == 1 && target.isHittable
                }, object: nil)
            wait(for: [split], timeout: 35)
        }
        XCTAssertTrue(close.isHittable)
        XCTAssertEqual(bodyQuery.count, 1, "Single settled split reader")
        XCTAssertEqual(body.label, "Synthetic body for message 020. Request 1.")
        XCTAssertTrue(target.isHittable)
        keepSyntheticScreenshot(app, name: "Live restored split reader")
        returnToMail(app)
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
        // At the largest iPhone text size the introductory section may
        // occupy the viewport; reveal the actual server field by scrolling.
        guard revealFormElement(app, address) else { return }
        address.tap()
        address.typeText("https://large-list.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        guard revealFormElement(app, username) else { return }
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["Password"]
        guard revealFormElement(app, password) else { return }
        password.tap()
        password.typeText("synthetic-only")
        let connect = app.buttons["Connect"]
        guard revealFormElement(app, connect) else { return }
        connect.tap()
        let account = app.staticTexts["mailbox-account"]
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        XCTAssertEqual(account.label, "fixture")
        XCTAssertEqual(account.value as? String, "https://large-list.synthetic.example")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", "https://large-list.synthetic.example")).firstMatch.exists)
        keepSyntheticScreenshot(app, name: "Account-only maximum text")
        app.buttons["open-mailbox-drawer"].tap()
        let origin = app.staticTexts["drawer-server-origin"]
        XCTAssertTrue(origin.waitForExistence(timeout: 8))
        XCTAssertEqual(origin.label, "https://large-list.synthetic.example")
        app.buttons["close-mailbox-drawer"].tap()
        let first = app.buttons["Synthetic message 001"]
        for _ in 0..<8 {
            if first.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(first.isHittable, "Summary row must remain reachable with accessibility text size")
        XCTAssertFalse(app.descendants(matching: .any)["mail-reader-placeholder"].firstMatch.exists,
                       "Accessibility text size must use the full-width list")
        let value = first.value as? String ?? ""
        XCTAssertTrue(value.contains("Synthetic Sender 001"))
        XCTAssertTrue(value.contains("Unread"))
        XCTAssertTrue(value.contains("A synthetic preview"))
        keepSyntheticScreenshot(app, name: "Large mailbox accessibility size")
        first.tap()
        XCTAssertTrue(app.navigationBars["Message"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["close-split-reader"].exists)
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

    @MainActor func testNativeRecipientMetadataKeepsToCcAndEnvelopeDistinct() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let address = app.textFields["HTTPS service address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap(); address.typeText("https://first.synthetic.example")
        app.buttons["Review server address"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        username.tap(); username.typeText("fixture")
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let cc = app.staticTexts["mail-reader-cc"]
        XCTAssertTrue(cc.waitForExistence(timeout: 8))
        XCTAssertEqual(cc.label, "Library Team <team@demo.example>")
        XCTAssertEqual(app.staticTexts["mail-reader-recipient"].label, "Primary Reader <primary@demo.example>\nObserver <observer@demo.example>")
        XCTAssertEqual(app.staticTexts["envelope-recipient"].label, "reader@demo.example")
        XCTAssertTrue(app.staticTexts["mail-reader-body"].exists)
        returnToMail(app)
        app.buttons["open-mailbox-drawer"].tap()
        app.buttons["Archive"].tap()
        let archived = app.buttons["Archived test message"]
        XCTAssertTrue(archived.waitForExistence(timeout: 8))
        archived.tap()
        XCTAssertTrue(app.staticTexts["mail-reader-body"].waitForExistence(timeout: 8))
        XCTAssertFalse(cc.exists)
    }

    @MainActor func testCombinedSearchIsExplicitAndClearRestoresInbox() {
        let app = launchReadOnlyFixture()
        let first = app.buttons["Your library hold is ready"]
        let second = app.buttons["Second test message"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        revealMailboxSearch(app)
        let picker = app.buttons["mail-search-field"]
        picker.tap()
        app.buttons["Advanced search"].tap()
        let submit = app.buttons["Search"]
        let applied = app.staticTexts["applied-mail-search"]
        let attachments = app.buttons["search-attachment-filter"]
        XCTAssertTrue(attachments.waitForExistence(timeout: 8))
        XCTAssertFalse(submit.isEnabled)
        attachments.tap()
        app.buttons["Without attachments"].tap()
        XCTAssertFalse(applied.exists)
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertEqual(applied.label, "attachment:no")
        XCTAssertFalse(first.exists)
        app.buttons["Edit search filters"].tap()
        attachments.tap()
        app.buttons["With attachments"].tap()
        let cc = app.textFields["search-criterion-cc"]
        cc.tap()
        cc.typeText("team@demo.example")
        XCTAssertEqual(applied.label, "attachment:no")
        XCTAssertFalse(first.exists)
        if !submit.isHittable { app.collectionViews["mail-list"].swipeUp() }
        XCTAssertTrue(submit.isHittable)
        submit.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        XCTAssertEqual(applied.label, #"cc:"team@demo.example" attachment:yes"#)
        XCTAssertFalse(app.buttons["Load more messages"].exists)
        app.buttons["Clear search"].tap()
        XCTAssertTrue(app.buttons["Load more messages"].waitForExistence(timeout: 8))
        XCTAssertFalse(applied.exists)
        picker.tap()
        app.buttons["Advanced search"].tap()
        XCTAssertTrue(cc.waitForExistence(timeout: 8))
        XCTAssertFalse(submit.isEnabled)
        XCTAssertFalse(applied.exists)
    }

    @MainActor func testNativeFieldSearchPreservesAppliedQueryUntilExplicitSubmit() {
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
        username.tap(); username.typeText("fixture")
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText("synthetic-only")
        app.buttons["Connect"].tap()
        let row = app.buttons["Your library hold is ready"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        revealMailboxSearch(app)
        let picker = app.buttons["mail-search-field"]
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        picker.tap()
        app.buttons["Subject"].tap()
        let field = app.textFields["Search this mailbox"]
        field.tap(); field.typeText("Second test")
        app.buttons["Search"].tap()
        let second = app.buttons["Second test message"]
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertFalse(row.exists)
        let applied = app.staticTexts["applied-mail-search"]
        XCTAssertEqual(applied.label, #"subject:"Second test""#)
        picker.tap()
        app.buttons["From"].tap()
        XCTAssertTrue(second.exists)
        XCTAssertEqual(applied.label, #"subject:"Second test""#)
        app.buttons["Clear search"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(applied.exists)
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
        let drawer = app.buttons["open-mailbox-drawer"]
        XCTAssertTrue(drawer.isHittable)
        drawer.tap()
        XCTAssertTrue(app.buttons["close-mailbox-drawer"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Inbox"].isHittable)
        XCTAssertEqual(app.buttons["Inbox"].value as? String, "1 unread")
        XCTAssertFalse(row.isHittable)
        app.buttons["close-mailbox-drawer"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        drawer.tap()
        app.buttons["Inbox"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        drawer.tap()
        app.buttons["Archive"].tap()
        XCTAssertTrue(app.staticTexts["active-mailbox"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["active-mailbox"].label, "Archive")
        drawer.tap()
        app.buttons["Inbox"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
        drawer.tap()
        XCTAssertTrue(app.staticTexts["Workspaces"].waitForExistence(timeout: 8))
        app.buttons["drawer-settings"].tap()
        XCTAssertEqual(app.staticTexts["reviewed-server-origin"].label, "https://first.synthetic.example")
        XCTAssertFalse(app.buttons["close-mailbox-drawer"].exists)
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
        drawer.tap()
        app.buttons["drawer-drafts"].tap()
        XCTAssertTrue(app.buttons["Practice drafting"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["close-mailbox-drawer"].exists)
        selectWorkspaceTab(app, "Mail")
        XCTAssertEqual(app.staticTexts["mailbox-account"].value as? String, "https://first.synthetic.example")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertFalse(second.exists)
    }

    @MainActor private func revealMailboxSearch(_ app: XCUIApplication) {
        let toggle = app.buttons["toggle-mail-search"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !app.buttons["mail-search-field"].exists { toggle.tap() }
        XCTAssertTrue(app.buttons["mail-search-field"].waitForExistence(timeout: 8))
    }

    @MainActor private func chooseMailOption(_ app: XCUIApplication, prefix: String, option: String) {
        let menu = prefix == "Mailbox," ? app.buttons["open-mailbox-drawer"] :
            prefix == "Message filter," ? app.buttons["mailbox-filter"] :
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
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
        XCTAssertTrue(app.staticTexts["active-mailbox"].waitForExistence(timeout: 8))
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

    /// SwiftUI Form cells are lazy at large Dynamic Type. Scroll inside the
    /// actual on-screen collection, not the whole iPad window; only enabled
    /// interactive targets must meet the strict hit test. A deliberately
    /// disabled control may be inspected without pretending it is actionable.
    @MainActor @discardableResult
    private func revealFormElement(_ app: XCUIApplication, _ element: XCUIElement,
                                   towardBottom: Bool = true, requireHittable: Bool = true) -> Bool {
        func ready() -> Bool {
            guard element.exists else { return false }
            return requireHittable ? element.isHittable : element.frame.intersects(app.frame)
        }
        if ready() { return true }
        _ = element.waitForExistence(timeout: 2)
        if ready() { return true }
        for direction in [towardBottom, !towardBottom] {
            for _ in 0..<10 {
                let collections = app.collectionViews.allElementsBoundByIndex
                let scrolls = app.scrollViews.allElementsBoundByIndex
                // An accessible collection itself can report not hittable
                // because its cells, rather than the container, own taps.
                // Use the visible frontmost scroll bounds and keep the final
                // control's own hit assertion strict.
                let visible: (XCUIElement) -> Bool = {
                    !$0.frame.isEmpty && $0.frame.intersects(app.frame)
                }
                guard let form = collections.last(where: visible) ?? scrolls.last(where: visible)
                else { break }
                let upper = 0.24
                let lower = app.keyboards.firstMatch.exists ? 0.52 : 0.78
                let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: direction ? lower : upper))
                let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: direction ? upper : lower))
                start.press(forDuration: 0.05, thenDragTo: end)
                if ready() { return true }
            }
        }
        XCTFail("Native form element is not reachable: \(element)")
        return false
    }

    @MainActor private func revealDraftAction(_ app: XCUIApplication, _ button: XCUIElement) {
        let done = app.buttons["draft-keyboard-done"]
        if done.exists, done.isHittable { done.tap() }
        revealFormElement(app, button)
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
            let listAccount = app.staticTexts["mailbox-account"]
            let readerOrigin = app.staticTexts["reader-origin"]
            let visibleOrigin = readerOrigin.exists ? readerOrigin.label : listAccount.value as? String
            guard let visibleOrigin,
                  ["https://first.synthetic.example", "https://large-list.synthetic.example"].contains(visibleOrigin)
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

#if FLAREMAIL_DRAFT_SIMULATION && DEBUG && targetEnvironment(simulator)
extension SelfHostedInboxUITests {
    /// The isolated launcher supplies one ephemeral HTTPS fixture to the
    /// app process. Never serialize its login into xctestrun or UI logs.
    @MainActor func testLocalDraftSimulationRecovery() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier:"com.knowsky404.flaremail")
        func attach(_ phase: String) {
            print("E3_RUNNER_\(phase)")
            XCTAssertTrue(app.wait(for:.runningForeground,timeout:40))
            XCTAssertTrue(app.buttons["sim-start"].waitForExistence(timeout:12))
            app.buttons["sim-start"].tap()
        }
        func tap(_ id: String) {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout:15))
            for _ in 0..<8 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable)
            button.tap()
        }
        attach("START")
        let permission = app.switches["sim-grant"].firstMatch
        XCTAssertTrue(permission.waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["sim-new"].exists)
        XCTAssertEqual(permission.value as? String, "0")
        permission.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["sim-new"].waitForExistence(timeout:6))
        tap("sim-address:addr")
        tap("sim-drafts")
        XCTAssertTrue(app.staticTexts["Simulation ready"].waitForExistence(timeout:8))
        tap("sim-open")
        tap("sim-review")
        let text = app.staticTexts["sim-final-text"]
        for _ in 0..<7 {
            if text.waitForExistence(timeout:2) { break }
            app.swipeUp()
        }
        XCTAssertTrue(text.exists)
        XCTAssertEqual(text.label,"Synthetic body\n\n-- Owner")
        let confirm = app.buttons["sim-confirm"]
        for _ in 0..<9 where !confirm.isHittable { app.swipeUp() }
        XCTAssertTrue(confirm.isHittable)
        XCTAssertTrue(app.staticTexts["sample.txt"].exists)
        confirm.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(confirm.waitForExistence(timeout:5))
        confirm.tap()
        app.alerts.buttons["Confirm simulation"].tap()
        XCTAssertTrue(app.staticTexts["sim-unknown"].waitForExistence(timeout:20))
        XCTAssertFalse(confirm.exists)
        app.terminate()
        attach("RESTART")
        XCTAssertTrue(app.buttons["sim-lookup"].waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["sim-new"].exists)
        tap("sim-lookup")
        XCTAssertTrue(app.staticTexts["sim-accepted"].waitForExistence(timeout:12))
        XCTAssertFalse(confirm.exists)
        app.terminate()
    }
}
#endif
