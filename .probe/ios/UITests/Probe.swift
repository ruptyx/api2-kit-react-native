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
        payKNET(Demo("1-knet"))
    }

    /// The same payment once more: one round of the probe, two attempts.
    @MainActor
    func test2KNETAgain() {
        payKNET(Demo("2-knet-again"))
    }

    @MainActor
    private func payKNET(_ demo: Demo) {
        demo.shot("home")
        guard demo.tap("KNET") else { return }
        guard let web = demo.knetPage() else { return }
        guard demo.fields(in: web).count >= 3 else {
            demo.fail("the KNET page has \(demo.fields(in: web).count) fields", "fields")
            return
        }
        guard demo.fill("8888880000000001", 0, in: web, "card number"),
              demo.fill("0930", 1, in: web, "expiry"),
              demo.fill("1234", 2, in: web, "PIN")
        else {
            demo.fail("a field of KNET's page did not take the typing", "not-filled")
            return
        }
        demo.shot("typed")
        demo.dismissKeyboard()
        demo.pause(1)
        demo.shot("filled")
        demo.dump("filled")
        let submit = web.buttons["Submit"].exists ? web.buttons["Submit"] : demo.any("Submit")
        submit.tap()
        let confirm = web.buttons["Confirm"]
        if confirm.waitForExistence(timeout: 60) {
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
    func test3Card() {
        let demo = Demo("3-card")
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
    func test4Cancel() {
        let demo = Demo("4-cancel")
        guard demo.tap("KNET") else { return }
        guard demo.knetPage() != nil else { return }
        // KNET's page has a Cancel button of its own inside the web view: the sheet's
        // comes first in the tree.
        let cancel = demo.any("Cancel")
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
    func test5MethodList() {
        let demo = Demo("5-methods")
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

    /// Types into the field at `index` from the top, reads it back, and tries again when
    /// the page did not take it: KNET's page draws its form again after the card number.
    func fill(_ text: String, _ index: Int, in web: XCUIElement, _ what: String) -> Bool {
        let wanted = text.filter(\.isNumber)
        for attempt in 1...3 {
            let before = fields(in: web)
            guard before.count > index else {
                pause(2)
                continue
            }
            before[index].tap()
            pause(1)
            before[index].typeText(text)
            pause(3)
            let after = fields(in: web)
            let value = after.count > index ? (after[index].value as? String ?? "") : ""
            let digits = value.filter(\.isNumber)
            // A password field reads back as dots, one for each character.
            let taken = digits == wanted || (digits.isEmpty && value.count == text.count)
            print("SHOT typed \(what), attempt \(attempt): value '\(value)' taken=\(taken)")
            if taken { return true }
            shot("retry-\(what)")
            if after.count > index, !digits.isEmpty {
                after[index].tap()
                pause(1)
                after[index].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count + 2))
                pause(1)
            }
        }
        return false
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
