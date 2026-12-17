import Foundation
import CoreBluetooth
import os

/// READ-ONLY Bluetooth probe for Canon cameras.
///
/// It finds nearby Canon bodies and lists the Bluetooth services and characteristics they
/// expose, and logs them (category "ble"). It never writes to the camera, so it cannot pair,
/// change settings or turn Wi-Fi on. Canon's command for switching Wi-Fi on over Bluetooth
/// is not public; this probe collects what is needed to study it safely.
@MainActor
final class CanonBLEScanner: NSObject, ObservableObject {
    struct Found: Identifiable {
        let id: UUID
        let name: String
        var rssi: Int
        let peripheral: CBPeripheral
    }

    @Published private(set) var state = "Chưa bật"
    @Published private(set) var found: [Found] = []
    @Published private(set) var details: [String] = []
    @Published private(set) var isScanning = false

    static let canonCompanyID: UInt16 = 0x01A9
    /// Base of Canon's service UUIDs (seen in open-source Canon BLE projects).
    static let canonUUIDSuffix = "-0000-1000-0000-D8492FFFA821"
    private static let log = Logger(subsystem: "CanonConnect", category: "ble")

    private var central: CBCentralManager?
    private var inspecting: CBPeripheral?

    func startScan() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
            state = "Đang bật Bluetooth…"
            return // scanning starts once the manager reports poweredOn
        }
        beginScanIfReady()
    }

    func stopScan() {
        central?.stopScan()
        isScanning = false
        if let p = inspecting { central?.cancelPeripheralConnection(p) }
        inspecting = nil
    }

    func inspect(_ item: Found) {
        central?.stopScan()
        isScanning = false
        details = ["Đang kết nối \(item.name)…"]
        inspecting = item.peripheral
        item.peripheral.delegate = self
        central?.connect(item.peripheral)
    }

    private func beginScanIfReady() {
        guard let central, central.state == .poweredOn else { return }
        found = []
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        isScanning = true
        state = "Đang tìm máy ảnh Canon (bật Bluetooth trên máy ảnh)…"
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, self.isScanning else { return }
            self.central?.stopScan()
            self.isScanning = false
            self.state = self.found.isEmpty ? "Không thấy máy ảnh Canon nào." : "Đã tìm xong."
        }
    }

    nonisolated static func isCanon(name: String?, advertisement: [String: Any]) -> Bool {
        if let data = advertisement[CBAdvertisementDataManufacturerDataKey] as? Data, data.count >= 2 {
            let company = UInt16(data[data.startIndex]) | UInt16(data[data.startIndex + 1]) << 8
            if company == canonCompanyID { return true }
        }
        if let uuids = advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID],
           uuids.contains(where: { $0.uuidString.uppercased().hasSuffix(canonUUIDSuffix) }) {
            return true
        }
        let n = (name ?? "").uppercased()
        return n.contains("EOS") || n.contains("CANON")
    }
}

extension CanonBLEScanner: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        Task { @MainActor in
            switch s {
            case .poweredOn: self.beginScanIfReady()
            case .unauthorized: self.state = "Chưa cho phép Bluetooth. Vào Cài đặt > Canon Connect > Bluetooth."
            case .poweredOff: self.state = "Bluetooth trên iPhone đang tắt."
            default: self.state = "Bluetooth chưa sẵn sàng."
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard Self.isCanon(name: name, advertisement: advertisementData) else { return }
        let manufacturer = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
            .map { $0.map { String(format: "%02X", $0) }.joined() } ?? "-"
        Self.log.info("found \(name ?? "?", privacy: .public) rssi \(RSSI.intValue) mfr \(manufacturer, privacy: .public)")
        let rssi = RSSI.intValue
        Task { @MainActor in
            if let i = self.found.firstIndex(where: { $0.id == peripheral.identifier }) {
                self.found[i].rssi = rssi
            } else {
                self.found.append(Found(id: peripheral.identifier, name: name ?? "Canon", rssi: rssi, peripheral: peripheral))
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
        Task { @MainActor in self.details.append("Đã kết nối. Đang đọc danh sách dịch vụ…") }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in self.details.append("Không kết nối được: \(error?.localizedDescription ?? "?")") }
    }
}

extension CanonBLEScanner: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: service)
        }
        if let error {
            Task { @MainActor in self.details.append("Lỗi đọc dịch vụ: \(error.localizedDescription)") }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        var lines = ["Dịch vụ \(service.uuid.uuidString)"]
        for c in service.characteristics ?? [] {
            var props: [String] = []
            if c.properties.contains(.read) { props.append("read") }
            if c.properties.contains(.write) { props.append("write") }
            if c.properties.contains(.writeWithoutResponse) { props.append("write-nr") }
            if c.properties.contains(.notify) { props.append("notify") }
            if c.properties.contains(.indicate) { props.append("indicate") }
            lines.append("  • \(c.uuid.uuidString) [\(props.joined(separator: ","))]")
        }
        for line in lines { Self.log.info("\(line, privacy: .public)") }
        Task { @MainActor in self.details.append(contentsOf: lines) }
    }
}
