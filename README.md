# Canon Custom Connect

App iOS (SwiftUI) để chụp tethering với Canon EOS RP: chụp xong là ảnh về iPhone ngay, không phải rút thẻ hay chờ Canon Camera Connect.

> **Trạng thái:** v0.2. Bản v0.1 đã chạy được trên EOS RP thật qua cáp USB-C (anh Huy thử ngày 17/12/2026). Bản v0.2 làm lại giao diện theo góp ý sau lần thử đó và **chưa thử lại trên máy thật**.

### Tính năng và mức độ sẵn sàng

| Tính năng | Kết nối | Trạng thái | Ghi chú |
|---|---|---|---|
| Chụp đến đâu ảnh về đến đó, JPEG trước, RAW sau | USB-C | Chạy trên RP (v0.1) | Sự kiện PTP của Canon và hàng đợi ưu tiên JPEG |
| Chụp không cần thẻ, ảnh lưu thẳng vào điện thoại | USB-C | Chạy trên RP (v0.1) | Cần bật "Nhả màn trập không cần thẻ" trên máy |
| Live view, chỉnh tốc độ, khẩu, ISO, bù sáng, cân bằng trắng | USB-C | Chạy trên RP (v0.1) | v0.2 đổi sang dải chip và vòng xoay giá trị kiểu app Camera của iPhone |
| Màn hình chụp xoay ngang | Mọi | Mới (v0.2), chưa thử | Live view chiếm hết chiều cao, nút chụp và chế độ ẢNH/VIDEO bên phải |
| Khung lấy nét tại điểm chạm | USB-C | Mới (v0.2), chưa thử | Trắng khi đang lấy nét, xanh khi máy nhận lệnh, cam khi lỗi. Màu dựa trên phản hồi của lệnh nửa nút chụp, chưa đọc được vùng AF thật của máy |
| Thông tin kiểu Canon trên live view | Mọi | Mới (v0.2), chưa thử | Chế độ chụp, AF, đo sáng, số ảnh còn lại, pin, Tv, Av, thang EV, ISO, WB. Pin qua USB lấy từ iOS; mã chế độ chụp và pin qua Wi-Fi cần hiệu chỉnh theo log |
| Ảnh trên thẻ: nhóm theo ngày, chọn nhiều, chọn cả ngày, nhập hàng loạt | USB-C | Mới (v0.2), chưa thử | Lọc JPEG, RAW, Video. Ảnh nhập được lưu vào Ảnh nếu bật "Lưu vào Ảnh" |
| Chạm để chụp, chạm để lấy nét | USB-C | Chạy trên RP (v0.1) | |
| Lưới bố cục: 1/3, tỉ lệ vàng, xoắn ốc, 1:1, 4:5, 16:9 | Mọi | Đã viết | |
| Style màu trên live view, ảnh mẫu cho từng style | Mọi | Mới (v0.2) | Ảnh mẫu là cảnh do app tự vẽ, không dùng ảnh của bên thứ ba |
| Chế độ lưu: chỉ gốc, gốc + style, chỉ bản style | Mọi | Mới (v0.2), chưa thử | "Chỉ bản style": chỉ JPEG đã áp style vào Ảnh, file gốc vẫn giữ trong app |
| Quay live view thành video khi không có thẻ | USB-C | Đã viết | Chế độ VIDEO trên màn Chụp. Video H.264 không tiếng |
| Chỉnh RAW (CR3) trên điện thoại | Không cần máy | Đã viết | |
| Thư viện hơn 500 style | Không cần máy | Đã viết, có unit test | 540 style gốc do app tự sinh (LUT). Nhập thêm file `.cube` |
| Kết nối Wi-Fi | Wi-Fi | Thử nghiệm | Có hướng dẫn từng bước và tự dò IP máy ảnh. Xem mục Wi-Fi |
| Bluetooth | Bluetooth | Chỉ dò | Tìm máy ảnh và ghi danh sách dịch vụ Bluetooth vào log. Không bật được Wi-Fi |

### Phần cứng cần có

- **iPhone 15 trở lên (cổng USB-C):** cắm thẳng cáp USB-C to USB-C vào EOS RP.
- **iPhone cũ (Lightning):** cần Apple Lightning to USB 3 Camera Adapter (loại có cổng sạc) cùng cáp USB-A to USB-C.
- **EOS RP:** cổng USB 2.0 Hi-Speed (Type-C), Wi-Fi chỉ 2,4 GHz.

Ước tính chưa đo: JPEG về trong khoảng 0,3 đến 0,5 giây, CR3 khoảng 1 đến 1,5 giây qua USB. Qua Wi-Fi một file RAW có thể mất 10 đến 30 giây.

### Wi-Fi: cách dùng và giới hạn

App dùng chế độ "Điều khiển từ xa (EOS Utility)" có sẵn trên máy ảnh: máy ảnh tự phát Wi-Fi, iPhone vào mạng đó, rồi app nối vào cổng PTP/IP 15740 giống EOS Utility. Trong tab Kết nối có hướng dẫn từng bước và nút tự dò IP máy ảnh (thử lần lượt các địa chỉ trong mạng, vì iOS chặn dò multicast nếu app không có quyền đặc biệt của Apple).

Giới hạn còn lại:

1. **Ghép đôi:** Canon có bước ghép đôi riêng chưa được công bố. App gửi tên iPhone và một mã định danh cố định, nhưng chưa thử trên RP.
2. **Bật Wi-Fi qua Bluetooth:** Canon Camera Connect làm được nhờ lệnh Bluetooth riêng của Canon, chưa có tài liệu công khai. App chỉ dò Bluetooth ở chế độ đọc để thu thông tin, không ghi vào máy ảnh.
3. **Canon CCAPI (HTTP):** phải kích hoạt qua chương trình Canon CAP. Chưa có trong code.

### Cấu trúc code

```
Packages/EOSCore/        Logic thuần, có unit test: PTP container, mã lệnh Canon,
                         đọc sự kiện, hàng đợi JPEG trước, PTP/IP, 540 style và LUT
CanonConnect/Transport/  USB qua ImageCaptureCore, Wi-Fi PTP/IP qua Network.framework, dò IP máy ảnh
CanonConnect/Bluetooth/  Dò máy ảnh Canon qua Bluetooth (chỉ đọc)
CanonConnect/Canon/      Phiên làm việc với EOS: remote mode, poll sự kiện, live view, chụp
CanonConnect/Capture/    Tải ảnh, lưu vào Ảnh, bản style, quay video live view
CanonConnect/Card/       Duyệt và tải ảnh trên thẻ
CanonConnect/Editing/    Chỉnh RAW bằng CIRAWFilter
CanonConnect/Styles/     Kho style và nhập .cube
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

- Các phần mới của v0.2 chưa chạy trên máy thật (xem bảng).
- Mã chế độ chụp (0xD105, 0xD138) và pin qua Wi-Fi (0xD111) lấy từ libgphoto2, cần đối chiếu log trên RP.
- Màu khung lấy nét dựa trên phản hồi lệnh nửa nút chụp, không phải vùng AF máy ảnh báo về.
- Chế độ lưu "Cả hai" (thẻ và điện thoại) và Wi-Fi đều là thử nghiệm.
- Tốc độ truyền ở trên là ước tính.

### Nguồn tham khảo

- Apple: ImageCaptureCore (`ICCameraDevice.requestSendPTPCommand`), danh sách RAW hỗ trợ (support.apple.com/127493)
- libgphoto2 / libmtp `ptp.h`: mã lệnh và sự kiện Canon EOS
- Wireshark PTP/IP dissector, CIPA DC-005 (PTP/IP)
- Canon: hướng dẫn "Connecting to a Computer via Wi-Fi" trên cam.start.canon (các bước EOS Utility)
- Canon Europe: thông số EOS RP; camerahacks/canon-api: danh sách máy hỗ trợ CCAPI

Picture Style là thương hiệu của Canon. App này không chứa file `.pf2`/`.pf3` nào của Canon hay bên thứ ba.
