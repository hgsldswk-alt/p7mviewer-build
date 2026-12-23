import XCTest

final class FlowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    private func launch(_ flags: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + flags
        app.launch()
    }

    @discardableResult
    private func find(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing \(id)", file: file, line: line)
        return element
    }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = find(id, file: file, line: line)
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "Cannot tap \(id)", file: file, line: line)
        element.tap()
    }

    private func back() {
        let button = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testEmptyFirstOpen() {
        launch()
        find("first-open")
        find("home.open")
        shot("store-en-05-empty")
        tap("show-summary")
        find("summary-empty")
    }

    func testSampleHomeAndDetail() {
        launch(["-sample"])
        find("invoice-FV-1042")
        find("show-summary")
        shot("store-en-01-home")
        tap("invoice-FV-1042")
        XCTAssertTrue(find("invoice-total").label.contains("1,024.80"))
        find("show-signature")
        shot("store-en-02-detail")
        tap("show-signature")
        XCTAssertTrue(find("signature-status").label.contains("matches"))
        XCTAssertEqual(find("signature-signer").label, "Giulia Verdi")
        shot("store-en-04-signature")
    }

    func testProSummary() {
        launch(["-sample", "-pro"])
        tap("show-summary")
        XCTAssertTrue(find("summary-total").label.contains("2,165.80"))
        find("summary-csv")
        find("summary-pdf")
        find("by-supplier")
        shot("store-en-03-summary")
    }

    func testFreePreviewAndPaywall() {
        launch(["-sample"])
        tap("show-summary")
        find("summary-pro")
        tap("summary-csv")
        find("paywall-buy")
        find("paywall-restore")
        shot("paid-01-paywall")
        tap("paywall-buy")
        XCTAssertTrue(find("purchase-failed").label.contains("not charged"))
        tap("paywall-restore")
        XCTAssertTrue(app.staticTexts["purchase-failed"].waitForExistence(timeout: 5))
        tap("paywall-close")
        find("summary-pro")
    }

    func testSearchAndSource() {
        launch(["-sample"])
        let search = find("invoice-search")
        search.tap()
        search.typeText("1042")
        tap("invoice-FV-1042")
        tap("show-source")
        find("original-xml")
    }

    func testLocalizedStoreShots() {
        for (language, locale) in [("it", "it_IT"), ("de", "de_DE")] {
            let flags = ["-ui-testing", "-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-sample"]
            app = XCUIApplication()
            app.launchArguments = flags
            app.launch()
            find("invoice-FV-1042")
            find("show-summary")
            shot("store-\(language)-01-home")
            tap("invoice-FV-1042")
            find("show-signature")
            shot("store-\(language)-02-detail")
            tap("show-signature")
            find("signature-status")
            shot("store-\(language)-04-signature")
            app.terminate()
            app.launchArguments = flags + ["-pro"]
            app.launch()
            tap("show-summary")
            find("summary-total")
            shot("store-\(language)-03-summary")
            app.terminate()
        }
    }

    func testReviewDemo() {
        launch(["-sample", "-pro"])
        find("invoice-FV-1042")
        sleep(2)
        tap("invoice-FV-1042")
        find("invoice-total")
        sleep(2)
        tap("show-signature")
        find("signature-status")
        sleep(2)
        back()
        find("invoice-total")
        back()
        tap("show-summary")
        find("summary-total")
        sleep(3)
        back()
        tap("settings")
        find("pro-active")
        sleep(2)
    }
}
