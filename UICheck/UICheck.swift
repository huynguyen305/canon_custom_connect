import XCTest

final class UICheck: XCTestCase {
    let app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = true; XCUIDevice.shared.orientation = .portrait }

    func launch(camera: Bool = true, dial: Bool = false) {
        app.launchEnvironment = ["DEMO_SEED": "1", "DEMO_RAW": "/tmp/raw.dng"]
        if camera { app.launchEnvironment["DEMO_CAMERA"] = "1" }
        if dial { app.launchEnvironment["DEMO_DIAL"] = "1" }
        app.launch()
        for _ in 0..<2 {
            for t in ["Allow Full Access", "Allow", "OK"] {
                let b = springboard.buttons[t]
                if b.waitForExistence(timeout: 1) { b.tap() }
            }
        }
        sleep(2)
    }
    func shot(_ n: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/\(n).png"))
    }
    func note(_ s: String) {
        let u = URL(fileURLWithPath: "/tmp/shots/notes.txt")
        let old = (try? String(contentsOf: u)) ?? ""
        try? (old + s + "\n").write(to: u, atomically: true, encoding: .utf8)
    }
    @discardableResult
    func tap(_ t: String, _ i: Int = 0) -> Bool {
        let all = app.buttons.matching(NSPredicate(format: "label == %@", t))
        guard all.firstMatch.waitForExistence(timeout: 4) else { note("MISSING button \(t)"); return false }
        // The topmost one: buttons of the screen underneath stay in the tree.
        let hits = all.allElementsBoundByIndex.filter { $0.isHittable }
        (hits.last ?? all.firstMatch).tap()
        usleep(700_000)
        return true
    }
    func tapHas(_ t: String) {
        let e = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch
        if e.waitForExistence(timeout: 4) { e.tap(); usleep(700_000) } else { note("MISSING has \(t)") }
    }

    func iosAlert(_ button: String, _ name: String) {
        let a = springboard.alerts.firstMatch
        let there = a.waitForExistence(timeout: 5)
        note("\(name): iOS alert \(there), app alerts \(app.alerts.count)"); shot(name)
        if there { note("  buttons: " + a.buttons.allElementsBoundByIndex.map(\.label).joined(separator: " | ")); a.buttons[button].tap(); sleep(2) }
    }

    func test3Refuse() {
        launch(); tap("Library"); sleep(1)
        tap("Select"); tap("IMG_0102.JPG"); tap("IMG_0103.JPG"); tap("IMG_0101.JPG"); tap("Save to Photos"); sleep(6)
        tap("IMG_0103.JPG"); sleep(1); tap("Delete"); sleep(1); tap("Delete"); sleep(1); shot("90-removed"); tap("Close")
        iosAlert("Don’t Allow", "91-ios-ask"); shot("92-refused")
        for n in ["IMG_0101.JPG", "IMG_0102.JPG", "IMG_0103.JPG"] { note("\(n) back: \(app.buttons[n].exists)") }
        tap("IMG_0200.CR3"); sleep(2); tap("Edit"); sleep(5); tap("Curve")
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66))
        a.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.58))); sleep(2); shot("93-curve")
        app.terminate()
    }

    func test5Clean() {
        launch()
        tap("Library"); sleep(1); tap("Clean up")
        let all = app.buttons["Review all"]
        note("groups found: \(all.waitForExistence(timeout: 150))"); shot("70-cleanup")
        if all.exists {
            tap("Review all"); sleep(2); shot("71-review")
            tap("Keep"); sleep(1); tap("Delete"); sleep(1); tap("Delete"); sleep(1); shot("72-check")
            tapHas("Delete 2"); sleep(2); shot("73-ask"); note("clean up, app alerts \(app.alerts.count)")
            if app.alerts.firstMatch.exists { app.alerts.buttons["Delete"].tap(); sleep(2) }
            shot("74-cleaned")
        }
        app.terminate()
    }
}
