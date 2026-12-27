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

`PTPTransport` là một giao thức nhỏ: gửi một lệnh PTP (mã lệnh, tối đa 5 tham số, dữ liệu gửi kèm nếu có) và nhận về mã phản hồi cùng dữ liệu. Có hai bản cài đặt: USB và Wi-Fi (từ v0.5). Phần logic Canon không biết mình đi qua đường nào, trừ chế độ điều khiển từ xa (Wi-Fi thử 5 trước).

- **USB:** `ICDeviceBrowser` tìm máy, xin quyền điều khiển (`requestControlAuthorization`) và quyền đọc nội dung, mở phiên, rồi gửi lệnh qua `requestSendPTPCommand`. Có khóa (`AsyncLock`) để mỗi lúc chỉ một giao dịch.

- **Wi-Fi (`PTPIPTransport`):** máy ảnh ở chế độ Remote control (EOS Utility). Trình tự: (1) SSDP M-SEARCH unicast tới máy cổng 1900 và GET `/upnp/CameraDevDesc.xml` cổng 49152 (thiếu bước này máy bỏ qua yêu cầu ghép đôi, nguyên nhân v0.2 hỏng); (2) Init_Command_Request với GUID cố định lưu trong UserDefaults và tên "CanonConnect", chờ tới 60 giây để người dùng bấm OK trên máy; (3) kênh sự kiện Init_Event_Request, tự trả lời Probe_Request; (4) GetDeviceInfo và OpenSession(0x41) với transaction 0. Sau đó mọi lệnh đi qua `execute` như USB, có `AsyncLock`. `WiFiFinder` dò cả mạng con qua cổng 49152 (không đụng cổng 15740), ưu tiên máy tự báo là EOS Utility. Phần phân tích gói và mô tả UPnP nằm trong `EOSCore/PTPIP.swift` và có kiểm thử.

- **Mất kết nối Wi-Fi (v0.5.1):** `PTPIPTransport` báo `onLinkLost` một lần khi một kết nối TCP hỏng, mất đường đi, kênh sự kiện đóng, hoặc một lệnh quá 8 giây không có byte nào (gửi cũng có hạn 8 giây). `AppModel` dọn phiên, hiện trạng thái chờ và thử lại: GET mô tả UPnP ở địa chỉ cũ, cứ 8 lần thì dò cả mạng, thấy máy ở chế độ EOS Utility thì SSDP rồi ghép đôi với cùng GUID. Live view chờ `CanonEOSSession.isReady` (sau remote mode, event mode và lần GetEvent đầu) vì trước đó RP trả 0x2003 cho InitiateViewfinder, và gửi lại EVF output nếu 1,5 giây không có khung hình.

Mọi lệnh và phản hồi được ghi vào `DebugLog`, một bộ đệm vòng 3000 dòng trong app. Màn Nhật ký chẩn đoán cho xem và chia sẻ file log ngay trên iPhone.

### Thước cân bằng (v0.5)

v0.4 bỏ thước dùng cảm biến iPhone. v0.5 đọc thước của chính máy ảnh: khi mở live view app gửi `SetRequestRollingPitchingLevel` (0x913E) = 1, rồi mỗi khung live view tìm khối loại 0x10; từ byte 8 là góc nghiêng ngang, byte 12 là góc chúc ngóc, đơn vị 1/100 độ (trên 180 là số âm). `LiveViewFrame.level` giải mã, `CanonEOSSession.cameraLevel` phát ra, `CameraLevelOverlay` vẽ. Không có khối thì không vẽ gì.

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

Khử nhiễu (`ProDenoise`, `Editing/Denoise.metal`): đo độ nhiễu của chính ảnh bằng phương pháp Immerkær trên 5 vùng, rồi chạy non-local means (patch 3x3, cửa sổ 7x7, h theo nhiễu đo được) cho độ sáng, làm mịn màu có giữ cạnh, và trả lại một phần hạt theo thanh Giữ chi tiết. Ảnh có nhiễu dưới khoảng 1/255 được giữ nguyên. Kernel Metal được build với `-fcikernel` / `-cikernel`.

Ảnh giống nhau (`SimilarGroups`, `SimilarIndex`): Vision feature print và điểm chất lượng của từng ảnh lưu ở Caches/similar-index.plist, lần quét sau chỉ phân tích ảnh mới.

### Kiểm thử

`Packages/EOSCore` chứa toàn bộ phần logic không phụ thuộc phần cứng và có unit test chạy trên CI. Phần còn lại (ImageCaptureCore, live view, AVAssetWriter) cần máy ảnh và iPhone thật.

## Phone library and Photos (v0.5.8)

A file is stored once. After `PhotoSaver` writes a shot to Photos it returns the asset's
local identifier; `CaptureCoordinator.adopt` then moves the app's copy into a small cache
(`Caches/FromPhotos`, capped at 120 MB, newest kept) and records the link in
`Captures/.photos-links.json`. The Ảnh tab shows those items from Photos
(`PHImageManager` for thumbnails and the viewer) and copies the original back with
`PHAssetResourceManager` only to share or edit RAW. Deleting such an item deletes it from
Photos (iOS confirms, it goes to Recently Deleted). Without read access to Photos the app
keeps its own copy, so nothing disappears. "Dọn bản trùng với Ảnh" matches copies left by
older versions to Photos by shooting time, pixel size and type, using a tiny colour
signature to tell a styled copy from its original.

## Languages (v0.6)

UI text is written in Vietnamese in the source and passed through `tr()` (App/L10n.swift).
When English is selected (the default), `tr()` looks the text up in `L10n.en`; values filled in
at run time are `%@` placeholders. Camera value names and look names come from EOSCore in
Vietnamese and are translated at display time (`trLabel`, `tr(look.name)`). The language lives
in UserDefaults (`appLanguage`); changing it in Settings rebuilds the tab view and also sets
`AppleLanguages`, so iOS permission prompts follow after the app is reopened
(Resources/en.lproj and vi.lproj hold the InfoPlist strings). To add a string: write
`tr("…")` and add the English entry to `L10n.en`; a missing entry shows the Vietnamese text.

## v0.9 screens and rules

- **Newest change wins:** `CanonEOSSession` stamps every property with `changeStamp`. `set()` retries while
  the camera is busy, but stops as soon as a newer change of the same property arrives from the app or the
  camera. Connecting sends no settings. `cameraChange` announces changes made on the camera.
- **Setups:** `SetupStore` applies built-in and saved groups of settings and keeps the previous session's values.
- **Deleting:** viewers and Compare put ids in `CaptureCoordinator.bin` (or `CardBrowser.bin`), which hides them.
  Closing sends one request through `.deleteOnce`: iOS asks for photos in Photos, the app asks for app-only files.
  App-only files are erased only after iOS has allowed the request.
- **Editing:** `EditSession` holds one set of edits for one or many photos of the same kind; `PhotoEditView` shows it.
- **Theme:** `Theme.shared.accent` is the user's color; `Palette` holds the fixed ones. Green is focus, red is delete/record.
