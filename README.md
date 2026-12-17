# Canon Custom Connect

App iOS (SwiftUI) để chụp tethering với Canon EOS RP: chụp xong là ảnh về iPhone ngay, không phải rút thẻ hay chờ Canon Camera Connect.

> **Trạng thái:** bản đầu (v0.1). Code đã được biên dịch tự động trên GitHub Actions (macOS), nhưng **chưa thử trên máy ảnh và iPhone thật**. Những phần chưa kiểm chứng được ghi rõ trong bảng dưới.

### Tính năng và mức độ sẵn sàng

| Tính năng | Kết nối | Trạng thái | Ghi chú |
|---|---|---|---|
| Chụp đến đâu ảnh về đến đó, JPEG trước, RAW sau | USB-C | Đã viết, chưa thử máy thật | Dùng sự kiện PTP của Canon (RequestObjectTransfer, ObjectAddedEx) và hàng đợi ưu tiên JPEG |
| Chụp không cần thẻ, ảnh lưu thẳng vào điện thoại | USB-C | Đã viết, chưa thử máy thật | Đặt CaptureDestination = Host. Cần bật "Nhả màn trập không cần thẻ" trên máy |
| Xem và tải ảnh cũ trên thẻ | USB-C | Đã viết, chưa thử máy thật | Dùng danh mục file của ImageCaptureCore |
| Live view, chỉnh tốc độ, khẩu, ISO, bù sáng, cân bằng trắng | USB-C | Đã viết, chưa thử máy thật | Live view khoảng 960×640, tốc độ khung hình phụ thuộc cáp và máy |
| Chạm để chụp | USB-C | Đã viết, chưa thử máy thật | |
| Chạm để lấy nét | USB-C | Thử nghiệm | Lệnh TouchAfPosition của EOS RP chưa được kiểm chứng; nếu không chạy, app dùng AF giữa khung |
| Lưới bố cục: 1/3, tỉ lệ vàng, xoắn ốc, 1:1, 4:5, 16:9 | Mọi | Đã viết | Vẽ trên điện thoại, không phụ thuộc máy ảnh |
| Áp style màu lên live view, tự lưu thêm bản đã áp style | Mọi | Đã viết | Bản style chỉ tạo cho file JPEG |
| Quay live view thành video khi không có thẻ | USB-C | Đã viết, chưa thử máy thật | Video H.264 không có tiếng, độ phân giải bằng live view |
| Chỉnh RAW (CR3) trên điện thoại | Không cần máy | Đã viết | CR3 của EOS RP nằm trong danh sách RAW Apple hỗ trợ |
| Thư viện hơn 500 style | Không cần máy | Đã viết, có unit test | 540 style gốc do app tự sinh (LUT), không chép Picture Style của Canon. Nhập thêm file `.cube` của riêng anh |
| Kết nối Wi-Fi | Wi-Fi | Thử nghiệm, có thể không kết nối được | Xem mục Wi-Fi bên dưới |

### Phần cứng cần có

- **iPhone 15 trở lên (cổng USB-C):** cắm thẳng cáp USB-C to USB-C vào EOS RP.
- **iPhone cũ (Lightning):** cần Apple Lightning to USB 3 Camera Adapter (loại có cổng sạc) cùng cáp USB-A to USB-C.
- **EOS RP:** cổng USB 2.0 Hi-Speed (Type-C), Wi-Fi chỉ 2,4 GHz.

Ước tính chưa đo: JPEG về trong khoảng 0,3 đến 0,5 giây, CR3 khoảng 1 đến 1,5 giây qua USB. Qua Wi-Fi một file RAW có thể mất 10 đến 30 giây.

### Wi-Fi: vì sao còn hạn chế

Có hai đường:

1. **PTP/IP (cổng TCP 15740):** app đã có code kết nối, nhưng Canon dùng thêm một bước ghép đôi riêng chưa được công bố. Vì vậy chế độ Wi-Fi trong app là thử nghiệm.
2. **Canon CCAPI (HTTP):** EOS RP có trong danh sách máy hỗ trợ, nhưng phải kích hoạt qua chương trình Canon CAP (đăng ký miễn phí, duyệt 2 đến 4 tuần, trang Canon châu Á yêu cầu người đăng ký là pháp nhân) và chạy công cụ kích hoạt trên máy tính. Đây là lộ trình cho bản sau, chưa có trong code.

### Cấu trúc code

```
Packages/EOSCore/        Logic thuần, có unit test: PTP container, mã lệnh Canon,
                         đọc sự kiện, hàng đợi JPEG trước, PTP/IP, 540 style và LUT
CanonConnect/Transport/  USB qua ImageCaptureCore, Wi-Fi PTP/IP qua Network.framework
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

### Cài lên iPhone (chưa làm, cần anh chọn)

File `.ipa` từ CI chưa được ký nên chưa cài thẳng được. Các cách:

- **Apple Developer Program (99 USD/năm):** ký và phát hành qua TestFlight, app dùng lâu dài.
- **Apple ID miễn phí + Sideloadly hoặc AltStore trên Windows:** tự ký bằng tài khoản của anh, phải ký lại mỗi 7 ngày.

Cả hai đều dùng tài khoản Apple của anh, nên bước này để anh quyết định. Hướng dẫn cách dùng Apple ID miễn phí và Sideloadly trên Windows: [docs/INSTALL.md](docs/INSTALL.md). Nếu mượn được máy Mac, dùng Xcode để vừa cài vừa xem nhật ký khi thử máy ảnh: [docs/INSTALL-MAC.md](docs/INSTALL-MAC.md).

### Những điều chưa kiểm chứng

- Chưa chạy trên EOS RP thật. Mã lệnh và vị trí dữ liệu trong sự kiện Canon lấy từ libgphoto2 và Wireshark; có thể cần chỉnh sau lần thử đầu.
- Quyền điều khiển máy ảnh qua ImageCaptureCore trên iOS (gửi lệnh PTP) được Apple ghi trong tài liệu và đã có app trên App Store làm được, nhưng app này chưa tự thử.
- Chạm để lấy nét, chế độ lưu "Cả hai" (thẻ và điện thoại) và Wi-Fi đều là thử nghiệm.
- Tốc độ truyền ở trên là ước tính.

### Nguồn tham khảo

- Apple: ImageCaptureCore (`ICCameraDevice.requestSendPTPCommand`), danh sách RAW hỗ trợ (support.apple.com/127493)
- libgphoto2 / libmtp `ptp.h`: mã lệnh và sự kiện Canon EOS
- Wireshark PTP/IP dissector, CIPA DC-005 (PTP/IP)
- Canon Europe: thông số EOS RP; camerahacks/canon-api: danh sách máy hỗ trợ CCAPI

Picture Style là thương hiệu của Canon. App này không chứa file `.pf2`/`.pf3` nào của Canon hay bên thứ ba.
