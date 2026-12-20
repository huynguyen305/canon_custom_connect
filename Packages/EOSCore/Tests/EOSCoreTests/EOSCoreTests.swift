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

    func testDriveAndStyleLabels() {
        XCTAssertEqual(CanonValues.label(prop: .driveMode, value: 0x04), "Liên tiếp H")
        XCTAssertEqual(CanonValues.label(prop: .pictureStyle, value: 0x81), "Chuẩn")
        XCTAssertEqual(CanonValues.label(prop: .pictureStyle, value: 0x99), "Style 0x99")
    }
}

final class V04Tests: XCTestCase {
    func testBatteryLevelCodes() {
        XCTAssertEqual(CanonValues.batteryPercent(fromCanon: 2), 100)
        XCTAssertEqual(CanonValues.batteryPercent(fromCanon: 4), 75)
        XCTAssertEqual(CanonValues.batteryPercent(fromCanon: 1), 50)
        XCTAssertEqual(CanonValues.batteryPercent(fromCanon: 5), 25)
        XCTAssertEqual(CanonValues.batteryPercent(fromCanon: 0), 10)
        XCTAssertNil(CanonValues.batteryPercent(fromCanon: 3))
        XCTAssertTrue(CanonValues.isCoarseBattery(4))
        XCTAssertFalse(CanonValues.isCoarseBattery(80))
    }

    func testAFAndDrive() {
        XCTAssertEqual(CanonValues.label(prop: .afMethod, value: 2), "Khuôn mặt + Bám")
        XCTAssertEqual(CanonValues.label(prop: .afMethod, value: 99), "AF 99")
        XCTAssertEqual(CanonValues.fallbackOptions(.focusMode), [0, 1])
        XCTAssertTrue(CanonValues.isContinuousDrive(0x04))
        XCTAssertFalse(CanonValues.isContinuousDrive(0x00))
        XCTAssertFalse(CanonValues.isContinuousDrive(0x10))
    }
}

final class WiFiTests: XCTestCase {
    func testOperationRequestAndResponse() {
        let req = PTPIP.operationRequest(PTPOperation(0x1002, [1]), transactionID: 0, sendsData: false)
        XCTAssertEqual([UInt8](req), [22, 0, 0, 0, 6, 0, 0, 0, 1, 0, 0, 0, 0x02, 0x10, 0, 0, 0, 0, 1, 0, 0, 0])
        var w = ByteWriter()
        w.u32(14); w.u32(7); w.u16(0x2001); w.u32(5)
        w.u32(8); w.u32(8)
        let (packets, consumed) = PTPIP.parsePackets(w.data + Data([1, 2]))
        XCTAssertEqual(packets.count, 2)
        XCTAssertEqual(consumed, 22)
        XCTAssertEqual(PTPIP.parseOperationResponse(packets[0].body), PTPResponse(code: 0x2001, transactionID: 5))
    }

    func testInitCommandRequest() {
        let d = PTPIP.initCommandRequest(guid: [UInt8](repeating: 0xAB, count: 16), name: "iPhone")
        XCTAssertEqual(d.count, 8 + 16 + 14 + 4)
        XCTAssertEqual(ByteReader(d).u32(at: 0), UInt32(d.count))
        XCTAssertEqual(ByteReader(d).u32(at: d.count - 4), 0x0001_0000)
    }

    func testDescriptionParsing() {
        let xml = Data("""
        <?xml version="1.0"?><root><device><friendlyName>EOS RP</friendlyName><modelName>Canon EOS RP</modelName>
        <serviceList><service><serviceType>urn:schemas-canon-com:service:ICPO-WFTEOSSystemService:1</serviceType>
        </service></serviceList></device></root>
        """.utf8)
        XCTAssertTrue(CanonUPnP.descriptionComplete(xml))
        let d = CanonUPnP.parseDescription(xml)
        XCTAssertEqual(d.mode, .eosUtility)
        XCTAssertEqual(d.modelName, "Canon EOS RP")
        XCTAssertEqual(CanonUPnP.parseDescription(Data("<root><X_accessURL>x</X_accessURL></root>".utf8)).mode, .ccapi)
        XCTAssertTrue(CanonUPnP.searchRequest().hasSuffix("ICPO-WFTEOSSystemService:1\r\n\r\n"))
        XCTAssertEqual(SubnetProbe.candidates(forLocalIPv4: "192.168.1.5").count, 253)
    }

    func testLevelRecord() {
        var w = ByteWriter()
        w.u32(16); w.u32(0x0e); w.u32(6000); w.u32(4000)
        w.u32(24); w.u32(0x10); w.u32(2); w.u32(0); w.u32(2800); w.u32(35900)
        XCTAssertEqual(LiveViewFrame.level(w.data), CameraLevel(roll: 28, pitch: -1))
        XCTAssertNil(LiveViewFrame.level(w.data.prefix(16)))
    }
}

final class CardOverPTPTests: XCTestCase {
    func testObjectInfoParsing() {
        var w = ByteWriter()
        w.u32(0x0001_0001); w.u16(0x3801); w.u16(0); w.u32(8_123_456)
        w.u16(0x3808); w.u32(9_000); w.u32(160); w.u32(120)
        w.u32(6240); w.u32(4160); w.u32(24); w.u32(0x0090_0000)
        w.u16(0); w.u32(0); w.u32(0)
        func ptpString(_ s: String) {
            let units = Array(s.utf16) + [0]
            w.u8(UInt8(units.count)); units.forEach { w.u16($0) }
        }
        ptpString("IMG_0001.JPG"); ptpString("20261219T114250"); ptpString(""); w.u8(0)
        let info = PTPObjectInfo.parse(w.data)
        XCTAssertEqual(info?.filename, "IMG_0001.JPG")
        XCTAssertEqual(info?.size, 8_123_456)
        XCTAssertEqual(info?.imageWidth, 6240)
        XCTAssertEqual(info?.isFolder, false)
        XCTAssertNotNil(info?.captureDate)
    }

    func testUInt32Array() {
        var w = ByteWriter()
        w.u32(3); w.u32(7); w.u32(8); w.u32(9)
        XCTAssertEqual(PTPObjectInfo.uint32Array(w.data), [7, 8, 9])
    }

    func testEmbeddedJPEGPicksLargest() {
        func jpeg(_ payload: Int) -> [UInt8] {
            // SOI, APP0 (len 16), SOS (len 8) + entropy data with a stuffed FF00, EOI.
            var b: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10] + Array(repeating: 0x11, count: 14)
            b += [0xFF, 0xDA, 0x00, 0x08] + Array(repeating: 0x22, count: 6)
            b += Array(repeating: 0x33, count: payload) + [0xFF, 0x00] + [0x44]
            b += [0xFF, 0xD9]
            return b
        }
        let small = jpeg(5_000), big = jpeg(20_000)
        let file = Data([0x00, 0x01] + small + Array(repeating: 0xAA, count: 100) + big + [0x09])
        XCTAssertEqual(EmbeddedJPEG.largest(in: file)?.count, big.count)
        XCTAssertNil(EmbeddedJPEG.largest(in: Data(Array(big.prefix(big.count - 2)))))
    }
}

final class FocusTests: XCTestCase {
    private func block(_ type: UInt32, _ words: [UInt32]) -> Data {
        var w = ByteWriter()
        w.u32(UInt32(8 + words.count * 4)); w.u32(type)
        words.forEach { w.u32($0) }
        return w.data
    }

    func testAFFramesAndSensorFromRPLog() {
        // As the EOS RP sent them over USB on 2026-12-19.
        var payload = block(0x0E, [0x1860, 0x1034])
        payload.append(block(0x08, [1, 0x12, 1, 0x11A2, 0x04DC, 0x138, 0x137]))
        payload.append(block(0x07, [2]))
        let sensor = LiveViewFrame.sensorSize(payload)
        XCTAssertEqual(sensor?.width, 6240)
        XCTAssertEqual(sensor?.height, 4148)
        let frames = LiveViewFrame.afFrames(payload)
        XCTAssertEqual(frames, [CameraAFFrame(status: 18, x: 4514, y: 1244, width: 312, height: 311)])
        XCTAssertEqual(frames?.first?.isFocused, true)
        XCTAssertEqual(LiveViewFrame.afActive(payload), true)
        XCTAssertNil(LiveViewFrame.afFrames(block(0x0E, [1, 1])))
    }

    func testTouchPointInSensorPixels() {
        let (x, y) = TouchAF.sensorPoint(normalizedX: 0.5, y: 1.0, sensor: (6240, 4148))
        XCTAssertEqual(x, 3120)
        XCTAssertEqual(y, 4147)
    }
}

final class AFGridTests: XCTestCase {
    func testFaceTrackingGridShowsOnlyFocusedCells() {
        // EOS RP, Face + Tracking, 2026-12-19: 143 zone cells, status 16 or 0, a few 17/18 after AF.
        var grid = (0..<143).map { i in CameraAFFrame(status: i % 2 == 0 ? 16 : 0, x: UInt32(i) * 10, y: 0, width: 400, height: 400) }
        XCTAssertTrue(CameraAFFrame.visible(grid).isEmpty)
        grid[5].status = 18
        grid[6].status = 17
        XCTAssertEqual(CameraAFFrame.visible(grid).count, 2)
        // 1-point: the waiting frame (16) is the AF point and is drawn.
        let one = [CameraAFFrame(status: 16, x: 3000, y: 1954, width: 240, height: 240)]
        XCTAssertEqual(CameraAFFrame.visible(one), one)
    }

    func testCanonFolderList() {
        func entry(_ handle: UInt32, _ format: UInt16, _ size: UInt32, _ name: String, _ time: UInt32) -> [UInt8] {
            var e = [UInt8](repeating: 0, count: 64)
            func put32(_ v: UInt32, _ o: Int) { for i in 0..<4 { e[o + i] = UInt8((v >> (8 * UInt32(i))) & 0xFF) } }
            put32(handle, 0); put32(0x0002_0001, 4)
            e[8] = UInt8(format & 0xFF); e[9] = UInt8(format >> 8)
            put32(size, 20)
            for (i, c) in name.utf8.enumerated() { e[32 + i] = c }
            put32(time, 48)
            var out = [UInt8]()
            let total = UInt32(e.count + 4)
            for i in 0..<4 { out.append(UInt8((total >> (8 * UInt32(i))) & 0xFF)) }
            return out + e
        }
        var data: [UInt8] = [2, 0, 0, 0]
        data += entry(0x9000_0001, 0x3001, 0, "100CANON", 0)
        data += entry(0x9100_0002, 0xB103, 25_000_000, "IMG_0001.CR3", 1_766_000_000)
        let list = CanonFolderList.parse(Data(data))
        XCTAssertEqual(list?.count, 2)
        XCTAssertEqual(list?[0].isFolder, true)
        XCTAssertEqual(list?[1].filename, "IMG_0001.CR3")
        XCTAssertEqual(list?[1].size, 25_000_000)
        XCTAssertEqual(list?[1].time, 1_766_000_000)
        XCTAssertNil(CanonFolderList.parse(Data([5, 0, 0, 0, 1, 2])))
    }
}
