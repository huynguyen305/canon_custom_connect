import XCTest
@testable import EOSCore

final class PTPContainerTests: XCTestCase {
    func testCommandEncoding() {
        let d = PTPContainer.command(PTPOperation(0x9114, [1]), transactionID: 7)
        XCTAssertEqual([UInt8](d), [16, 0, 0, 0, 1, 0, 0x14, 0x91, 7, 0, 0, 0, 1, 0, 0, 0])
    }

    func testResponseParsing() {
        let bytes: [UInt8] = [16, 0, 0, 0, 3, 0, 0x01, 0x20, 7, 0, 0, 0, 0x2a, 0, 0, 0]
        let r = PTPContainer.parseResponse(Data(bytes))
        XCTAssertEqual(r, PTPResponse(code: 0x2001, transactionID: 7, params: [42]))
        XCTAssertTrue(r!.isOK)
    }

    func testStripDataHeader() {
        var w = ByteWriter()
        w.u32(15); w.u16(2); w.u16(0x9116); w.u32(1); w.u8(1); w.u8(2); w.u8(3)
        XCTAssertEqual([UInt8](PTPContainer.stripDataHeader(w.data, expectedCode: 0x9116)), [1, 2, 3])
        XCTAssertEqual(PTPContainer.stripDataHeader(Data([9, 9]), expectedCode: 0x9116), Data([9, 9]))
    }
}

final class CanonEventTests: XCTestCase {
    private func record(type: UInt32, body: (inout ByteWriter) -> Void, padTo: Int) -> Data {
        var inner = ByteWriter()
        body(&inner)
        var d = inner.data
        if d.count < padTo - 8 { d.append(Data(count: padTo - 8 - d.count)) }
        var w = ByteWriter()
        w.u32(UInt32(8 + d.count)); w.u32(type); w.bytes(d)
        return w.data
    }

    private func terminator() -> Data {
        var w = ByteWriter(); w.u32(8); w.u32(0); return w.data
    }

    func testParsesObjectAddedAndTransferRequest() {
        // ObjectAddedEx: handle@8 storage@0x0c format@0x10 size@0x1c name@0x28
        var added = record(type: CanonEvent.objectAddedEx, body: { _ in }, padTo: 0x28)
        added.replaceSubrange(8..<12, with: Data([0x01, 0, 0, 0x90]))
        added.replaceSubrange(0x0c..<0x10, with: Data([1, 0, 1, 0]))
        added.replaceSubrange(0x10..<0x12, with: Data([0x08, 0xB1]))
        added.replaceSubrange(0x1c..<0x20, with: Data([0, 0, 0x20, 0x01]))
        added.append("IMG_0001.CR3".data(using: .utf8)!); added.append(0)
        added.replaceSubrange(0..<4, with: withUnsafeBytes(of: UInt32(added.count).littleEndian) { Data($0) })

        var req = record(type: CanonEvent.requestObjectTransfer, body: { _ in }, padTo: 0x1c)
        req.replaceSubrange(8..<12, with: Data([0x02, 0, 0, 0x90]))
        req.replaceSubrange(0x0c..<0x0e, with: Data([0x01, 0x38]))
        req.append("IMG_0001.JPG".data(using: .utf8)!); req.append(0)
        req.replaceSubrange(0..<4, with: withUnsafeBytes(of: UInt32(req.count).littleEndian) { Data($0) })

        let events = CanonEventParser.parse(added + req + terminator())
        XCTAssertEqual(events.count, 2)
        guard case let .objectAdded(a) = events[0], case let .requestTransfer(t) = events[1] else {
            return XCTFail("unexpected \(events)")
        }
        XCTAssertEqual(a.handle, 0x9000_0001)
        XCTAssertEqual(a.name, "IMG_0001.CR3")
        XCTAssertEqual(a.kind, .raw)
        XCTAssertEqual(a.size, 0x0120_0000)
        XCTAssertFalse(a.requiresTransferComplete)
        XCTAssertEqual(t.handle, 0x9000_0002)
        XCTAssertEqual(t.kind, .jpeg)
        XCTAssertTrue(t.requiresTransferComplete)
    }

    func testPropertyAndAvailableList() {
        var w = ByteWriter()
        w.u32(16); w.u32(CanonEvent.propValueChanged); w.u32(CanonProp.aperture.rawValue); w.u32(0x30)
        w.u32(28); w.u32(CanonEvent.availListChanged); w.u32(CanonProp.iso.rawValue); w.u32(3); w.u32(2); w.u32(0x48); w.u32(0x50)
        w.u32(8); w.u32(0)
        let ev = CanonEventParser.parse(w.data)
        XCTAssertEqual(ev, [
            .propertyChanged(prop: 0xD101, value: 0x30),
            .availableListChanged(prop: 0xD103, values: [0x48, 0x50]),
        ])
        XCTAssertEqual(CanonValues.label(prop: .aperture, value: 0x30), "f/5.6")
    }

    func testTruncatedRecordStops() {
        var w = ByteWriter(); w.u32(64); w.u32(CanonEvent.propValueChanged); w.u32(1)
        XCTAssertEqual(CanonEventParser.parse(w.data), [])
    }

    func testTransferQueueJPEGFirst() {
        var q = TransferQueue()
        q.enqueue(CanonObjectRef(handle: 1, storageID: 0, format: 0, size: 0, name: "A.CR3", requiresTransferComplete: true))
        q.enqueue(CanonObjectRef(handle: 2, storageID: 0, format: 0, size: 0, name: "A.JPG", requiresTransferComplete: true))
        q.enqueue(CanonObjectRef(handle: 2, storageID: 0, format: 0, size: 0, name: "A.JPG", requiresTransferComplete: true))
        XCTAssertEqual(q.count, 2)
        XCTAssertEqual(q.dequeue()?.handle, 2)
        XCTAssertEqual(q.dequeue()?.handle, 1)
        XCTAssertNil(q.dequeue())
    }

    func testExposureCompensationLabels() {
        XCTAssertEqual(CanonValues.exposureCompensationLabel(0x03), "+1/3")
        XCTAssertEqual(CanonValues.exposureCompensationLabel(0x0D), "+1 2/3")
        XCTAssertEqual(CanonValues.exposureCompensationLabel(0xF8), "−1")
        XCTAssertEqual(CanonValues.exposureCompensationLabel(0), "0")
    }

    func testSetPropertyPayload() {
        XCTAssertEqual([UInt8](CanonPayload.setProperty(0xD1B0, value: 2)),
                       [12, 0, 0, 0, 0xB0, 0xD1, 0, 0, 2, 0, 0, 0])
    }
}

final class LiveViewTests: XCTestCase {
    func testExtractsJPEGRecord() {
        let jpeg: [UInt8] = [0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9]
        var w = ByteWriter()
        w.u32(UInt32(8 + jpeg.count)); w.u32(1); w.bytes(Data(jpeg))
        w.u32(12); w.u32(4); w.u32(99)
        XCTAssertEqual(LiveViewFrame.extractJPEG(w.data), Data(jpeg))
    }

    func testFallbackScan() {
        let d = Data([0, 0, 0xFF, 0xD8, 5, 0xFF, 0xD9, 0])
        XCTAssertEqual(LiveViewFrame.extractJPEG(d), Data([0xFF, 0xD8, 5, 0xFF, 0xD9]))
    }
}


final class LookTests: XCTestCase {
    func testLibraryHasMoreThan500UniqueLooks() {
        let looks = LookLibrary.all()
        XCTAssertGreaterThan(looks.count, 500)
        XCTAssertEqual(Set(looks.map(\.id)).count, looks.count)
    }

    func testLibraryIsDeterministic() {
        XCTAssertEqual(LookLibrary.all(), LookLibrary.all())
    }

    func testNeutralLUTIsIdentity() {
        let cube = LUTBuilder.cube(for: .neutral, dimension: 9)
        XCTAssertEqual(cube.count, 9 * 9 * 9 * 4)
        // entry (r=8, g=0, b=0) -> index 8
        XCTAssertEqual(cube[8 * 4], 1, accuracy: 1e-5)
        XCTAssertEqual(cube[8 * 4 + 1], 0, accuracy: 1e-5)
        // mid grey stays put
        let mid = LUTBuilder.apply(.neutral, (0.5, 0.5, 0.5))
        XCTAssertEqual(mid.0, 0.5, accuracy: 1e-6)
    }

    func testAllLUTValuesInRange() {
        for look in LookLibrary.all().prefix(60) {
            let cube = LUTBuilder.cube(for: look, dimension: 5)
            XCTAssertTrue(cube.allSatisfy { $0 >= 0 && $0 <= 1 }, look.id)
        }
    }

    func testCubeParser() throws {
        let text = """
        TITLE "Test"
        # comment
        LUT_3D_SIZE 2
        0 0 0
        1 0 0
        0 1 0
        1 1 0
        0 0 1
        1 0 1
        0 1 1
        1 1 1
        """
        let lut = try CubeLUTParser.parse(text)
        XCTAssertEqual(lut.dimension, 2)
        XCTAssertEqual(lut.title, "Test")
        XCTAssertEqual(lut.rgba.count, 32)
        XCTAssertEqual(Array(lut.rgba[4..<8]), [1, 0, 0, 1])
        XCTAssertThrowsError(try CubeLUTParser.parse("LUT_3D_SIZE 2\n0 0 0"))
    }

    func testSavePlan() {
        let styledOnly = SavePlan.make(kind: .jpeg, mode: .styledOnly, styleActive: true, saveToPhotos: true)
        XCTAssertEqual(styledOnly, SavePlan(saveOriginalToPhotos: false, makeStyledCopy: true, saveStyledToPhotos: true))
        let rawStyledOnly = SavePlan.make(kind: .raw, mode: .styledOnly, styleActive: true, saveToPhotos: true)
        XCTAssertFalse(rawStyledOnly.saveOriginalToPhotos)
        XCTAssertFalse(rawStyledOnly.makeStyledCopy)
        let neutral = SavePlan.make(kind: .jpeg, mode: .styledOnly, styleActive: false, saveToPhotos: true)
        XCTAssertTrue(neutral.saveOriginalToPhotos)
        XCTAssertFalse(neutral.makeStyledCopy)
        let both = SavePlan.make(kind: .jpeg, mode: .originalAndStyled, styleActive: true, saveToPhotos: false)
        XCTAssertEqual(both, SavePlan(saveOriginalToPhotos: false, makeStyledCopy: true, saveStyledToPhotos: false))
        let original = SavePlan.make(kind: .jpeg, mode: .originalOnly, styleActive: true, saveToPhotos: true)
        XCTAssertFalse(original.makeStyledCopy)
    }

    func testDayGrouping() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        let d1 = Date(timeIntervalSince1970: 1_765_900_000)
        let d2 = d1.addingTimeInterval(3600)
        let d3 = d1.addingTimeInterval(-86_400 * 2)
        let items: [(String, Date?)] = [("a", d1), ("b", d3), ("c", d2), ("d", nil)]
        let groups = DayGrouping.group(items, calendar: cal) { $0.1 }
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].items.map { $0.0 }, ["c", "a"])
        XCTAssertEqual(groups[1].items.map { $0.0 }, ["b"])
        XCTAssertNil(groups[2].day)
    }


    func testNewLabels() {
        XCTAssertEqual(CanonValues.label(prop: .autoExposureMode, value: 2), "Av")
        XCTAssertEqual(CanonValues.label(prop: .focusMode, value: 1), "SERVO")
        XCTAssertEqual(CanonValues.label(prop: .availableShots, value: 512), "[512]")
        XCTAssertEqual(CanonValues.batteryPercent(fromCanon: 80), 80)
        XCTAssertNil(CanonValues.batteryPercent(fromCanon: 0xFFFF))
        let p = TouchAF.cameraPoint(normalizedX: 0.5, y: 0.5)
        XCTAssertEqual(p.0, 4096)
    }
}

final class V03Tests: XCTestCase {
    func testChunks() {
        var w = ByteWriter()
        w.u32(12); w.u32(1); w.u32(0xAABBCCDD)
        w.u32(10); w.u32(7); w.u8(1); w.u8(2)
        let c = LiveViewFrame.chunks(w.data)
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(c[0].type, 1)
        XCTAssertEqual(c[0].data.count, 4)
        XCTAssertEqual(c[1].type, 7)
        XCTAssertEqual(c[1].data, Data([1, 2]))
        XCTAssertTrue(LiveViewFrame.chunks(Data([1, 2, 3])).isEmpty)
    }

    func testLevelMath() {
        let upright = LevelMath.angles(gx: 0, gy: -1, gz: 0, orientation: .portrait)
        XCTAssertEqual(upright.roll, 0, accuracy: 0.001)
        XCTAssertEqual(upright.pitch, 0, accuracy: 0.001)
        // Landscape left: screen up is device -x, so gravity points along +x.
        let land = LevelMath.angles(gx: 1, gy: 0, gz: 0, orientation: .landscapeLeft)
        XCTAssertEqual(land.roll, 0, accuracy: 0.001)
        let landR = LevelMath.angles(gx: -1, gy: 0, gz: 0, orientation: .landscapeRight)
        XCTAssertEqual(landR.roll, 0, accuracy: 0.001)
        // Tilted: right side lower gives positive roll.
        let s = sin(10 * Double.pi / 180), c = cos(10 * Double.pi / 180)
        let tilted = LevelMath.angles(gx: s, gy: -c, gz: 0, orientation: .portrait)
        XCTAssertEqual(tilted.roll, 10, accuracy: 0.001)
        // Back of phone pointing at the ground.
        XCTAssertEqual(LevelMath.angles(gx: 0, gy: 0, gz: -1, orientation: .portrait).pitch, -90, accuracy: 0.001)
        XCTAssertTrue(LevelMath.isLevel(0.6))
        XCTAssertFalse(LevelMath.isLevel(2))
    }

    func testDriveAndStyleLabels() {
        XCTAssertEqual(CanonValues.label(prop: .driveMode, value: 0x04), "Liên tiếp H")
        XCTAssertEqual(CanonValues.label(prop: .pictureStyle, value: 0x81), "Chuẩn")
        XCTAssertEqual(CanonValues.label(prop: .pictureStyle, value: 0x99), "Style 0x99")
    }
}
