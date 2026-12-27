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

    func test2Shoot() {
        launch(dial: true)
        for i in 0..<6 { shot("11-dial-\(i)"); usleep(900_000) }
        tap("One-hand shutter")
        let pad = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.65))
        pad.tap(); pad.tap(); sleep(1); note("two taps done"); pad.press(forDuration: 1.2); sleep(1)
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(2); shot("20-landscape-pad")
        XCUIDevice.shared.orientation = .portrait; sleep(1); tap("All controls")
        tap("Style on live view"); shot("14-looks"); tap("More styles"); sleep(1); shot("76-styles")
        let t = app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".* [0-9][0-9]"))
        note("style tiles \(t.count)"); if t.count > 3 { t.element(boundBy: 3).tap() }; sleep(1); tap("Favorites"); tap("Favorites"); sleep(1); shot("79-styled")
        tap("Shoot"); sleep(1); shot("80-shoot-styled")
        app.terminate(); launch(); shot("22-reopen"); app.terminate()
    }

    func test3Library() {
        launch()
        tap("Library"); sleep(1); shot("30-library")
        tap("IMG_0101.JPG"); sleep(1); shot("33-viewer")
        tap("Delete"); sleep(1); tap("Delete"); sleep(1); shot("35-removed"); tap("Undo"); sleep(1); shot("35b-undone")
        tap("Close"); sleep(2); shot("36-one-question"); note("viewer close, app alerts \(app.alerts.count)")
        if app.alerts.firstMatch.exists { app.alerts.buttons["Cancel"].tap() }
        sleep(1)
        tap("Select"); tap("IMG_0102.JPG"); tap("IMG_0103.JPG"); shot("38-selected")
        tap("Save to Photos"); sleep(5); shot("38b-in-photos")
        tap("Select"); tap("IMG_0102.JPG"); tap("IMG_0103.JPG"); tap("Compare"); sleep(2); shot("39-compare")
        tap("Zoom in"); sleep(1); shot("40-zoom"); tap("Remove the lower"); sleep(2)
        iosAlert("Don’t Allow", "41-ios-ask"); shot("42-refused")
        tap("Done"); tap("Select"); tap("IMG_0102.JPG"); tap("IMG_0103.JPG"); tap("Delete")
        iosAlert("Delete", "43-ios-ask"); shot("44-deleted")
        app.terminate()
    }

    func test4Edit() {
        launch()
        tap("Library"); sleep(3)
        tap("IMG_0101.JPG"); sleep(1); tap("Edit"); sleep(3); shot("50-edit-jpeg")
        let t = app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".* [0-9][0-9]"))
        note("editor style tiles \(t.count)"); if t.count > 2 { t.element(boundBy: 2).tap() }; sleep(2); shot("52-styled")
        tap("Save"); sleep(1); shot("54-save"); tap("Save to Photos"); sleep(6); shot("55-saved"); tap("Close"); sleep(1); shot("55b-library")
        tap("IMG_0200.CR3"); sleep(2); tap("Edit"); sleep(6); shot("57-raw-profile")
        for x in ["Light", "Color", "Curve", "Detail"] { tap(x); sleep(1); shot("58-raw-\(x)") }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        tap("Curve"); sleep(2); shot("58b-curve"); tap("Denoise"); sleep(8); shot("58-raw-Denoise")
        tap("Light"); tap("Auto"); sleep(3); shot("59-raw-auto")
        tap("Save"); sleep(1); shot("60-raw-save"); tap("Save to Photos"); sleep(8); shot("61-raw-saved")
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
