# Kiến trúc

### Luồng tổng quát

```
EOS RP ──USB-C──> ImageCaptureCore (ICCameraDevice.requestSendPTPCommand)
                       │
                PTPTransport (giao thức chung, một giao dịch một lúc)
                       │
                CanonEOSSession
                 ├─ SetRemoteMode(1), SetEventMode(1)
                 ├─ poll GetEvent mỗi 200 ms, KeepDeviceOn mỗi 20 s
                 ├─ đổi thông số qua SetDevicePropValueEx
                 ├─ live view: EVFOutputDevice=PC, GetViewFinderData
                 └─ chụp: RemoteReleaseOn/Off
                       │
        ┌──────────────┼────────────────────┐
 CaptureCoordinator   AppModel (live view)  CardBrowser
  TransferQueue        LookStore (LUT)       mediaFiles + tải về
  JPEG trước RAW       LiveViewRecorder
  Lưu vào Ảnh          GridOverlay
  Bản style
```

### Tầng truyền dẫn

`PTPTransport` là một giao thức nhỏ: gửi một lệnh PTP (mã lệnh, tối đa 5 tham số, dữ liệu gửi kèm nếu có) và nhận về mã phản hồi cùng dữ liệu. Từ v0.3 chỉ còn USB; giao thức vẫn giữ để phần logic Canon tách khỏi phần cứng và dễ kiểm thử.

- **USB:** `ICDeviceBrowser` tìm máy, xin quyền điều khiển (`requestControlAuthorization`) và quyền đọc nội dung, mở phiên, rồi gửi lệnh qua `requestSendPTPCommand`. Có khóa (`AsyncLock`) để mỗi lúc chỉ một giao dịch.

Mọi lệnh và phản hồi được ghi vào `DebugLog`, một bộ đệm vòng 3000 dòng trong app. Màn Nhật ký chẩn đoán cho xem và chia sẻ file log ngay trên iPhone.

### Thước cân bằng (đã bỏ ở v0.4)

Bản v0.3 dùng cảm biến của iPhone, không đúng khi iPhone cầm tay, nên v0.4 bỏ khỏi giao diện. Máy ảnh có lệnh `SetRequestRollingPitchingLevel` (0x913E) nhưng Canon không công bố dữ liệu trả về và libgphoto2 chưa giải mã. Nút "Ghi dữ liệu cân bằng của máy ảnh" trong Nhật ký chẩn đoán bật lệnh này 20 giây và ghi mọi dữ liệu lạ vào log, để thử giải mã khi có mẫu thật.

### Live view, nút chụp và AF (v0.4)

- `evfOutputDevice` (0xD1B0): 1 máy ảnh, 2 điện thoại, 3 cả hai. Chế độ "Cả hai" giữ màn hình máy sáng nên nút trên máy vẫn dùng được; mọi thay đổi từ máy về qua sự kiện đổi thông số như thường.
- Nút chụp: chạm xuống gửi `RemoteReleaseOn(3)` (nhấn hết), thả tay gửi `RemoteReleaseOff(3)`. Ở chế độ chụp liên tiếp, máy chụp liên tục trong lúc giữ.
- Pin: `BatteryPower` (0xD111) là mã mức (0 thấp, 5 25%, 1 50%, 4 75%, 2 100%), nên app hiện theo vạch thay vì số phần trăm.
- AF: `FocusMode` (0xD108) cho One Shot hoặc Servo, `LvAfSystem` (0xD1BA) cho kiểu AF. Khi máy không gửi danh sách giá trị cho phép, app dùng danh sách dự phòng và để máy từ chối giá trị sai.

### Phiên Canon

Canon EOS không gửi sự kiện PTP chuẩn mà để máy tính hỏi bằng `GetEvent` (0x9116). Kết quả là chuỗi bản ghi (kích thước, loại, dữ liệu). `CanonEventParser` đọc các loại: có file mới, yêu cầu tải file, đổi thông số, đổi danh sách giá trị cho phép.

Khi chọn lưu vào điện thoại, app đặt `CaptureDestination = 4` và báo dung lượng trống bằng `PCHDDCapacity`. Máy ảnh sau đó gửi `RequestObjectTransfer` cho từng file; app tải bằng `GetObject` rồi xác nhận `TransferComplete`.

### JPEG trước, RAW sau

Ở chế độ RAW+JPEG, hai sự kiện có thể đến cùng lượt poll. `TransferQueue` bỏ trùng và xếp JPEG lên trước, nên ảnh xem được hiện trên điện thoại sớm nhất, file CR3 tải ngay sau.

### Style màu

Mỗi style là một `LookRecipe` gồm các tham số (phơi sáng, tương phản, nâng đen, nén vùng sáng, bão hoà, ấm lạnh, tint, tách tông vùng tối và vùng sáng, đen trắng). `LUTBuilder` biến công thức thành bảng màu 3D (25×25×25) cho `CIColorCubeWithColorSpace`. 12 họ × 45 biến thể sinh từ hạt ngẫu nhiên cố định, nên lần nào mở app cũng ra cùng 540 style. File `.cube` anh nhập vào dùng cùng đường áp màu.

### Chỉnh RAW

`CIRAWFilter` (iOS 15+) đọc CR3, chỉnh phơi sáng, nhiệt màu, độ nét, giảm nhiễu trên dữ liệu RAW. Sau đó là các bộ lọc Core Image cho vùng sáng tối, đường cong 5 điểm, bão hoà, vibrance và style. Xem trước ở 1/4 độ phân giải; xuất ra JPEG P3 đầy đủ và lưu vào Ảnh.

### Kiểm thử

`Packages/EOSCore` chứa toàn bộ phần logic không phụ thuộc phần cứng và có unit test chạy trên CI. Phần còn lại (ImageCaptureCore, live view, AVAssetWriter) cần máy ảnh và iPhone thật.
