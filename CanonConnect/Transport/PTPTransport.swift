import Foundation
import EOSCore

/// One PTP session to a camera: USB-C through ImageCaptureCore, or Wi-Fi through PTP/IP.
/// Implementations must run one transaction at a time.
protocol PTPTransport: AnyObject {
    var displayName: String { get }
    var kind: TransportKind { get }
    func execute(_ op: PTPOperation, sending: Data?) async throws -> (response: PTPResponse, data: Data)
    func close()
}

enum TransportKind: String {
    case usb = "USB-C"
    case wifi = "Wi-Fi"
}

enum TransportError: LocalizedError {
    case notConnected
    case badResponse
    case camera(code: UInt16, op: UInt16)
    case timeout
    case handshakeFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return tr("Chưa kết nối máy ảnh.")
        case .badResponse: return tr("Máy ảnh trả về dữ liệu không đọc được.")
        case let .camera(code, op): return String(format: tr("Máy ảnh từ chối lệnh 0x%04X (mã 0x%04X)."), op, code)
        case .timeout: return tr("Máy ảnh không phản hồi.")
        case let .handshakeFailed(why): return tr("Không bắt tay được với máy ảnh: %@", "\(why)")
        }
    }
}

/// FIFO async mutex so event polling, live view and downloads never interleave transactions.
actor AsyncLock {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func lock() async {
        if !locked {
            locked = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func unlock() {
        if waiters.isEmpty {
            locked = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

extension PTPTransport {
    /// Runs an operation and throws unless the camera answered OK.
    @discardableResult
    func run(_ code: UInt16, _ params: [UInt32] = [], sending: Data? = nil) async throws -> Data {
        let (resp, data) = try await execute(PTPOperation(code, params), sending: sending)
        guard resp.isOK else { throw TransportError.camera(code: resp.code, op: code) }
        return data
    }
}
