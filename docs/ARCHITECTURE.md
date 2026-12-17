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

### Thước cân bằng

`LevelMonitor` đọc vector trọng lực từ CoreMotion 30 lần mỗi giây. `LevelMath` (EOSCore, có unit test) đổi vector đó thành góc nghiêng ngang (roll) và góc ngóc/cúi (pitch) theo hướng màn hình đang xoay. Vì đây là cảm biến của iPhone nên chỉ đúng khi iPhone gắn trên máy ảnh. Song song, app gửi `SetRequestRollingPitchingLevel` (0x913E) và ghi lại mọi khối dữ liệu live view có loại khác JPEG để tìm dữ liệu cân bằng của chính máy ảnh.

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
