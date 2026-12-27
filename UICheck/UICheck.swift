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
        let el = i < all.count ? all.element(boundBy: i) : all.firstMatch
        if el.isHittable { el.tap() } else { el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        usleep(700_000)
        return true
    }
    func tapHas(_ t: String) {
        let e = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch
        if e.waitForExistence(timeout: 4) { e.tap(); usleep(700_000) } else { note("MISSING has \(t)") }
    }

    func test1NoCamera() {
        launch(camera: false)
        shot("01-nocamera")
        tap("Browse photos without a camera"); shot("02-library")
        tap("Shoot"); tapHas("No camera"); shot("03-connect"); tap("Close")
        tap("Settings"); sleep(1); shot("04-settings")
        tap("Sky"); shot("05-theme"); app.swipeUp(); shot("06-settings2")
        tapHas("Storage"); sleep(1); shot("07-storage"); tap("Settings")
        app.swipeUp(); tapHas("Diagnostics"); tapHas("Diagnostic"); shot("08-log")
        app.terminate()
    }

    func test2Shoot() {
        launch(dial: true)
        shot("10-shoot")
        sleep(4); shot("11-dial-on-camera")
        tapHas("ISO"); shot("12-iso")
        tap("Kids indoors"); sleep(1); shot("13-kids")
        tap("Style on live view"); shot("14-looks")
        tap("Camera settings"); sleep(1); shot("15-sheet-focus")
        tap("Color"); shot("16-sheet-color"); tap("Display"); shot("17-sheet-display"); tap("Done")
        tap("One-hand shutter"); shot("18-pad")
        let pad = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.65))
        pad.tap(); sleep(1); note("after tap")
        pad.press(forDuration: 1.2); sleep(1)
        pad.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.55))); sleep(1); shot("19-pad-slide")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(2); shot("20-landscape")
        XCUIDevice.shared.orientation = .portrait; sleep(1)
        tap("All controls"); shot("21-back")
        app.terminate(); launch(); shot("22-reopen")
        app.terminate()
    }

    func test3Library() {
        launch()
        tap("Library"); sleep(1); shot("30-library")
        tapHas("On card"); sleep(1); shot("31-card")
        tapHas("Import 11"); tapHas("Import"); sleep(1); shot("32-import"); tap("Cancel")
        tapHas("On this phone"); tapHas("On phone")
        tap("IMG_0101.JPG"); sleep(1); shot("33-viewer")
        tap("Info"); sleep(1); shot("34-info"); tap("Done")
        tap("Delete"); sleep(1); tap("Delete"); sleep(1); shot("35-viewer-removed")
        tap("Close"); sleep(1); shot("36-one-question")
        note("alerts after closing viewer: \(app.alerts.count)")
        if app.alerts.firstMatch.exists { app.alerts.buttons["Cancel"].tap() }
        sleep(1); shot("37-restored")
        tap("Select"); tap("IMG_0101.JPG"); tap("IMG_0102.JPG"); shot("38-selected")
        tap("Compare"); sleep(2); shot("39-compare")
        tap("Zoom in"); sleep(1); shot("40-compare-zoom")
        tap("Remove the lower"); sleep(1); shot("41-after-compare")
        if app.alerts.firstMatch.exists { app.alerts.buttons["Delete"].tap() }
        sleep(1); shot("42-after-delete")
        app.terminate()
    }

    func test4Edit() {
        launch()
        tap("Library"); sleep(1)
        tap("IMG_0101.JPG"); sleep(1); tap("Edit"); sleep(3); shot("50-edit-jpeg")
        app.swipeUp(velocity: .slow); shot("51-edit-families")
        let tiles = app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".* [0-9][0-9]"))
        if tiles.firstMatch.waitForExistence(timeout: 3) { tiles.firstMatch.tap() } else {
            note("no style tiles, picking a family")
            let chips = app.scrollViews.buttons; note("scroll buttons \(chips.count)")
        }
        sleep(2); shot("52-edit-styled")
        tap("Denoise"); sleep(4); tap("Suggest"); sleep(2); shot("53-edit-denoise")
        tap("Save"); sleep(1); shot("54-save"); tap("Save to Photos"); sleep(6); shot("55-saved")
        tap("Close"); sleep(1)
        tap("IMG_0200.CR3"); sleep(2); shot("56-raw-viewer"); tap("Edit"); sleep(6); shot("57-raw-profile")
        for (i, t) in ["Light", "Color", "Curve", "Detail", "Denoise"].enumerated() { tap(t); sleep(i == 4 ? 6 : 1); shot("58-raw-\(t)") }
        tap("Light"); tap("Auto"); sleep(3); shot("59-raw-auto")
        tap("Save"); sleep(1); shot("60-raw-save"); tap("Save to Photos"); sleep(8); shot("61-raw-saved")
        app.terminate()
    }

    func test5CleanStyles() {
        launch()
        tap("Library"); sleep(1); tap("Clean up"); sleep(12); shot("70-cleanup")
        if tap("Review all") {
            sleep(2); shot("71-review")
            tap("Keep"); sleep(1); tap("Delete"); sleep(1); tap("Delete"); sleep(1); shot("72-check")
            tapHas("Delete 2"); sleep(2); shot("73-ask")
            note("cleanup alerts app: \(app.alerts.count) ios: \(springboard.alerts.count)")
            if app.alerts.firstMatch.exists { app.alerts.buttons["Delete"].tap(); sleep(1) }
            shot("74-cleaned")
        }
        tap("Close"); sleep(1); shot("75-library")
        tap("Style"); sleep(2); shot("76-styles")
        tap("Options"); sleep(1); shot("77-options"); tap("Done")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(2); shot("78-styles-landscape")
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }
}
