# Canon Custom Connect

App iOS (SwiftUI) để chụp tethering với Canon EOS RP: chụp xong là ảnh về iPhone ngay, không phải rút thẻ hay chờ Canon Camera Connect.

> **Trạng thái:** v0.3, chỉ kết nối bằng cáp USB-C. Bản v0.1 và v0.2 đã chạy trên EOS RP thật (anh Huy thử ngày 17/12/2026). Bản v0.3 bỏ Wi-Fi và Bluetooth, làm lại màn Chụp theo bố cục app chụp từ xa quen thuộc, thêm thước cân bằng, ảnh mẫu style tự chọn, nhật ký chẩn đoán trong app và logo. Các phần mới của v0.3 **chưa thử trên máy thật**.

### Tính năng và mức độ sẵn sàng

| Tính năng | Kết nối | Trạng thái | Ghi chú |
|---|---|---|---|
| Chụp đến đâu ảnh về đến đó, JPEG trước, RAW sau | USB-C | Chạy trên RP (v0.1) | Sự kiện PTP của Canon và hàng đợi ưu tiên JPEG |
| Chụp không cần thẻ, ảnh lưu thẳng vào điện thoại | USB-C | Chạy trên RP (v0.1) | Cần bật "Nhả màn trập không cần thẻ" trên máy |
| Live view, chỉnh tốc độ, khẩu, ISO, bù sáng, cân bằng trắng | USB-C | Chạy trên RP (v0.1) | v0.3: hàng Tv, Av, ±, ISO và hàng WB, đo sáng, AF, chế độ chụp liên tiếp, Picture Style dưới live view; chạm vào ô để mở vòng xoay giá trị |
| Màn Chụp dọc và ngang | USB-C | Mới (v0.3), chưa thử | Dọc: live view trên, bảng điều khiển tối bên dưới. Ngang: cột nút trái, live view giữa, bảng điều khiển phải. Có nút phóng to x1/x5/x10, lật gương, nút AF riêng |
| Thước cân bằng (electronic level) | USB-C | Mới (v0.3), chưa thử | Bật trong Cài đặt của màn Chụp. Hiện góc nghiêng ngang và ngóc lên/cúi xuống, xanh khi cân. Tạm dùng cảm biến của iPhone, nên chỉ đúng khi iPhone gắn cố định trên máy ảnh. App đã gửi lệnh xin dữ liệu cân bằng của máy ảnh (0x913E) và ghi lại dữ liệu lạ để giải mã ở bản sau |
| Khung lấy nét tại điểm chạm | USB-C | Mới (v0.2), chưa thử | Trắng khi đang lấy nét, xanh khi máy nhận lệnh, cam khi lỗi. Màu dựa trên phản hồi của lệnh nửa nút chụp, chưa đọc được vùng AF thật của máy |
| Thông tin kiểu Canon trên live view | Mọi | Mới (v0.2), chưa thử | Chế độ chụp, AF, đo sáng, số ảnh còn lại, pin, Tv, Av, thang EV, ISO, WB. Pin qua USB lấy từ iOS; mã chế độ chụp cần hiệu chỉnh theo log |
| Ảnh trên thẻ: nhóm theo ngày, chọn nhiều, chọn cả ngày, nhập hàng loạt | USB-C | Mới (v0.2), chưa thử | Lọc JPEG, RAW, Video. Ảnh nhập được lưu vào Ảnh nếu bật "Lưu vào Ảnh" |
| Chạm để chụp, chạm để lấy nét | USB-C | Chạy trên RP (v0.1) | |
| Lưới bố cục: 1/3, tỉ lệ vàng, xoắn ốc, 1:1, 4:5, 16:9 | Mọi | Đã viết | |
| Style màu trên live view, ảnh mẫu cho từng style | Mọi | Mới (v0.3), chưa thử | Nút "Chọn ảnh mẫu" lấy ảnh từ thư viện Ảnh của anh; mọi ô style được vẽ lại trên ảnh đó. Có sẵn một cảnh do app tự vẽ và tuỳ chọn dùng ảnh vừa chụp. Repo không chứa ảnh của bên thứ ba |
| Chế độ lưu: chỉ gốc, gốc + style, chỉ bản style | Mọi | Mới (v0.2), chưa thử | "Chỉ bản style": chỉ JPEG đã áp style vào Ảnh, file gốc vẫn giữ trong app |
| Quay live view thành video khi không có thẻ | USB-C | Đã viết | Chế độ VIDEO trên màn Chụp. Video H.264 không tiếng, **không phải Full HD**: xem mục Video |
| Chỉnh RAW (CR3) trên điện thoại | Không cần máy | Đã viết | |
| Thư viện hơn 500 style | Không cần máy | Đã viết, có unit test | 540 style gốc do app tự sinh (LUT). Nhập thêm file `.cube` |
| Nhật ký chẩn đoán | USB-C | Mới (v0.3) | Tab Kết nối > Nhật ký chẩn đoán: xem và chia sẻ file log ngay trên iPhone, không cần Mac |

### Phần cứng cần có

- **iPhone 15 trở lên (cổng USB-C):** cắm thẳng cáp USB-C to USB-C vào EOS RP.
- **iPhone cũ (Lightning):** cần Apple Lightning to USB 3 Camera Adapter (loại có cổng sạc) cùng cáp USB-A to USB-C.
- **EOS RP:** cổng USB 2.0 Hi-Speed (Type-C).

Ước tính chưa đo: JPEG về trong khoảng 0,3 đến 0,5 giây, CR3 khoảng 1 đến 1,5 giây qua USB.

### Vì sao bỏ Wi-Fi và Bluetooth (v0.3)

Ở v0.2, Wi-Fi không kết nối được với RP và Bluetooth không bật được Wi-Fi của máy, vì bước ghép đôi và lệnh Bluetooth của Canon chưa có tài liệu công khai. Bản v0.3 bỏ hẳn cả hai, cùng quyền mạng cục bộ và quyền Bluetooth, để app gọn và chỉ dùng cáp.

### Video quay từ live view

Không phải Full HD. Video được ghép từ chính các khung hình live view mà máy ảnh gửi qua cáp, nên độ phân giải bằng live view của máy (với EOS RP khoảng 960×640, chưa đo trên máy thật) và số khung hình mỗi giây bằng tốc độ live view về được qua USB 2.0. Kích thước và số khung hình thật hiện trên nhãn REC khi quay và trong Cài đặt của màn Chụp. Muốn Full HD hoặc 4K thì máy ảnh phải tự quay vào thẻ nhớ; đó là việc có thể làm ở bản sau (bấm quay từ app, file nằm trên thẻ, tải về sau).

### Cấu trúc code

```
Packages/EOSCore/        Logic thuần, có unit test: PTP container, mã lệnh Canon,
                         đọc sự kiện, hàng đợi JPEG trước, 540 style và LUT, tính góc cân bằng
CanonConnect/Transport/  USB qua ImageCaptureCore, nhật ký chẩn đoán trong app
CanonConnect/Canon/      Phiên làm việc với EOS: remote mode, poll sự kiện, live view, zoom, chụp
CanonConnect/Level/      Thước cân bằng từ cảm biến iPhone (CoreMotion)
CanonConnect/Capture/    Tải ảnh, lưu vào Ảnh, bản style, quay video live view
CanonConnect/Card/       Duyệt và tải ảnh trên thẻ
CanonConnect/Editing/    Chỉnh RAW bằng CIRAWFilter
CanonConnect/Styles/     Kho style, nhập .cube, ảnh mẫu do anh chọn
CanonConnect/Assets.xcassets/  Logo app (tạo bằng tools/make_icon.py)
CanonConnect/UI/         Màn hình SwiftUI
```

Chi tiết trong [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### Build

Không cần Mac để kiểm tra code biên dịch: mỗi lần đẩy code, GitHub Actions chạy `swift test` cho EOSCore, sinh project bằng XcodeGen rồi build app cho iOS (không ký). File `.ipa` chưa ký nằm trong mục Artifacts của mỗi lần chạy.

Trên Mac:

```bash
brew install xcodegen
xcodegen generate
open CanonConnect.xcodeproj
```

### Cài lên iPhone

File `.ipa` từ CI chưa được ký nên chưa cài thẳng được. Các cách:

- **Apple Developer Program (99 USD/năm):** ký và phát hành qua TestFlight, app dùng lâu dài.
- **Apple ID miễn phí + Sideloadly hoặc AltStore trên Windows:** tự ký bằng tài khoản của anh, phải ký lại mỗi 7 ngày.

Cả hai đều dùng tài khoản Apple của anh, nên bước này để anh quyết định. Hướng dẫn cách dùng Apple ID miễn phí và Sideloadly trên Windows: [docs/INSTALL.md](docs/INSTALL.md). Nếu mượn được máy Mac, dùng Xcode để vừa cài vừa xem nhật ký khi thử máy ảnh: [docs/INSTALL-MAC.md](docs/INSTALL-MAC.md).

### Những điều chưa kiểm chứng

- Các phần mới của v0.3 chưa chạy trên máy thật (xem bảng).
- Mã chế độ chụp (0xD105, 0xD138), mã chế độ chụp liên tiếp (0xD106) và Picture Style (0xD110) lấy từ libgphoto2, cần đối chiếu log trên RP.
- Lệnh zoom live view (0x9158) và lệnh xin dữ liệu cân bằng (0x913E) chưa thử trên RP; định dạng dữ liệu cân bằng của Canon chưa có tài liệu.
- Màu khung lấy nét dựa trên phản hồi lệnh nửa nút chụp, không phải vùng AF máy ảnh báo về.
- Chế độ lưu "Cả hai" (thẻ và điện thoại) là thử nghiệm.
- Tốc độ truyền ở trên là ước tính.

### Nguồn tham khảo

- Apple: ImageCaptureCore (`ICCameraDevice.requestSendPTPCommand`), danh sách RAW hỗ trợ (support.apple.com/127493)
- libgphoto2 / libmtp `ptp.h`: mã lệnh và sự kiện Canon EOS
- Canon Europe: thông số EOS RP

Picture Style là thương hiệu của Canon. App này không chứa file `.pf2`/`.pf3` nào của Canon hay bên thứ ba.
