import XCTest

/// Drives the React Native example on a simulator against Hesabe's sandbox and saves
/// what each screen shows. Scratch tooling: it lives on a probe branch only.
final class Probe: XCTestCase {
    /// Where the pictures go: a folder on the Mac, which a simulator can write to.
    static let folder: URL = {
        let environment = ProcessInfo.processInfo.environment
        let path = environment["SHOTS_DIR"]
            ?? (environment["SIMULATOR_HOST_HOME"] ?? NSTemporaryDirectory()) + "/hesabe-shots"
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        print("SHOT folder \(url.path)")
        return url
    }()

    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor
    func test1KNET() {
        let demo = Demo("1-knet")
        demo.shot("home")
        guard demo.tap("KNET") else { return }
        guard let web = demo.knetPage() else { return }
        let fields = demo.fields(in: web)
        guard fields.count == 3 else {
            demo.fail("the KNET page has \(fields.count) fields", "fields")
            return
        }
        demo.type("8888880000000001", into: fields[0], "card number")
        demo.pause(2)
        demo.type("0930", into: demo.fields(in: web)[1], "expiry")
        demo.pause(2)
        demo.type("1234", into: demo.fields(in: web)[2], "PIN")
        demo.pause(1)
        demo.shot("typed")
        demo.dismissKeyboard()
        demo.shot("filled")
        demo.dump("filled")
        web.buttons["Submit"].tap()
        let confirm = web.buttons["Confirm"]
        if confirm.waitForExistence(timeout: 40) {
            demo.pause(1)
            demo.shot("confirm")
            confirm.tap()
            demo.pause(1)
            demo.shot("after-confirm")
        } else {
            demo.shot("after-submit")
            demo.dump("after-submit")
        }
        _ = demo.result("paid", expecting: "Payment successful")
    }

    @MainActor
    func test2Card() {
        let demo = Demo("2-card")
        guard demo.tap("Card") else { return }
        let web = demo.app.webViews.firstMatch
        guard web.textFields.firstMatch.waitForExistence(timeout: 120) else {
            demo.fail("the card form did not open", "no-form")
            return
        }
        demo.pause(2)
        demo.shot("form")
        demo.type("Demo Customer", into: demo.field(in: web, "Cardholder name"), "name on card")
        demo.type("5123450000000008", into: demo.field(in: web, "Card number"), "card number")
        demo.type("01/39", into: demo.field(in: web, "Expiry"), "expiry")
        demo.type("100", into: web.secureTextFields.firstMatch, "security code")
        demo.dismissKeyboard()
        demo.shot("filled")
        let pay = web.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "pay")).firstMatch
        guard pay.waitForExistence(timeout: 10) else {
            demo.fail("no Pay button", "no-pay-button")
            return
        }
        pay.tap()
        // The sandbox's 3-D Secure emulator asks for the result to return.
        let submit = web.buttons["Submit"]
        for _ in 0..<40 {
            if demo.any("Result").exists { break }
            if submit.exists {
                demo.pause(1)
                demo.shot("three-ds")
                submit.tap()
                break
            }
            demo.pause(1.5)
        }
        _ = demo.result("paid", expecting: "Payment successful")
    }

    @MainActor
    func test3Cancel() {
        let demo = Demo("3-cancel")
        guard demo.tap("KNET") else { return }
        guard demo.knetPage() != nil else { return }
        // KNET's page has a Cancel button of its own inside the web view: the sheet's
        // comes first in the tree.
        let cancel = demo.app.buttons["Cancel"].firstMatch
        guard cancel.waitForExistence(timeout: 10) else {
            demo.fail("no Cancel in the sheet", "no-cancel")
            return
        }
        cancel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        demo.pause(1)
        demo.shot("after-cancel")
        _ = demo.result("canceled", expecting: "Canceled")
    }

    @MainActor
    func test4MethodList() {
        let demo = Demo("4-methods")
        guard demo.tap("Choose a method") else { return }
        let card = demo.app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@", "Visa / Mastercard")).firstMatch
        guard card.waitForExistence(timeout: 90) else {
            demo.fail("the method list did not open", "no-list")
            return
        }
        demo.pause(3)
        demo.shot("list")
        demo.dump("list")
    }
}

/// The example app, launched fresh, and the handful of things every flow does to it.
@MainActor
final class Demo {
    let app = XCUIApplication(bundleIdentifier: "com.example.hesabedemo")
    let name: String
    private var count = 0

    init(_ name: String) {
        self.name = name
        app.launch()
        XCTAssertTrue(any("Hesabe Demo").waitForExistence(timeout: 180), "the home screen")
        // The logos are fetched after the screen appears.
        pause(6)
    }

    func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    /// Any element whose label is this text.
    func any(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func shot(_ label: String) {
        count += 1
        save(XCUIScreen.main.screenshot().pngRepresentation, "\(name)-\(count)-\(label).png")
    }

    /// The accessibility tree, to see what a screen is made of when a tap misses.
    func dump(_ label: String) {
        save(Data(app.debugDescription.utf8), "\(name)-\(label).txt")
    }

    private func save(_ data: Data, _ file: String) {
        do {
            try data.write(to: Probe.folder.appendingPathComponent(file))
            print("SHOT saved \(file)")
        } catch {
            print("SHOT failed \(file): \(error)")
        }
    }

    /// Scrolls until the element is on screen, then taps its middle.
    @discardableResult
    func tap(_ title: String) -> Bool {
        let target = any(title)
        for _ in 0..<5 where !(target.exists && target.isHittable) {
            app.swipeUp()
            pause(1)
        }
        guard target.waitForExistence(timeout: 10) else {
            XCTFail("nothing to tap: \(title)")
            shot("missing-\(title)")
            dump("missing-\(title)")
            return false
        }
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    /// KNET's page, once its fields are there.
    func knetPage() -> XCUIElement? {
        let web = app.webViews.firstMatch
        let started = Date()
        guard web.buttons["Submit"].waitForExistence(timeout: 150) else {
            fail("the KNET page did not open in 150 s", "no-page")
            return nil
        }
        print("SHOT timing: KNET page after \(Int(Date().timeIntervalSince(started))) s")
        pause(3)
        shot("page")
        dump("page")
        return web
    }

    /// The page's fields from top to bottom, whatever kind WebKit says each one is.
    func fields(in web: XCUIElement) -> [XCUIElement] {
        let all = web.textFields.allElementsBoundByIndex + web.secureTextFields.allElementsBoundByIndex
        return all.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Saves the screen and the tree, stops the app, then fails the test. The failure
    /// triage snapshots the app, and a stopped app answers at once.
    func fail(_ message: String, _ label: String) {
        print("SHOT FAIL \(name): \(message)")
        shot(label)
        dump(label)
        app.terminate()
        XCTFail(message)
    }

    func type(_ text: String, into field: XCUIElement, _ what: String) {
        guard field.waitForExistence(timeout: 60) else {
            XCTFail("no field: \(what)")
            return
        }
        field.tap()
        pause(1)
        field.typeText(text)
        print("SHOT typed \(what): value now \(String(describing: field.value))")
    }

    func field(in web: XCUIElement, _ label: String) -> XCUIElement {
        web.textFields.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    /// A web view's keyboard has a Done button above it, and the keyboard covers the
    /// page's own button until it is gone.
    func dismissKeyboard() {
        let done = app.toolbars.buttons["Done"]
        if done.exists {
            done.tap()
            pause(1)
        }
    }

    /// Waits for the result screen, checks its headline, then saves it from top to bottom.
    func result(_ label: String, expecting headline: String) -> Bool {
        guard any("Result").waitForExistence(timeout: 180) else {
            fail("no result screen: \(label)", "\(label)-no-result")
            return false
        }
        // The server's own lookup arrives a moment after the screen.
        pause(8)
        shot("\(label)-result")
        dump("\(label)-result")
        let shown = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", headline)).firstMatch.exists
        XCTAssertTrue(shown, "the result screen does not say \(headline)")
        print("SHOT result \(label): \(shown ? headline : "something else")")
        for _ in 0..<3 {
            app.swipeUp()
            pause(1)
            shot("\(label)-result-more")
        }
        dump("\(label)-result-lower")
        return shown
    }
}
