# Canon Custom Connect

App iOS (SwiftUI) để chụp tethering với Canon EOS RP: chụp xong là ảnh về iPhone ngay, không phải rút thẻ hay chờ Canon Camera Connect.

> **Trạng thái:** v0.9.0. Kết nối bằng cáp USB-C (chạy trên EOS RP thật từ v0.1) hoặc Wi-Fi ở chế độ Remote control (EOS Utility) (v0.5 đã ghép đôi và mở phiên được trên RP ngày 19/12/2026). v0.5.1 sửa live view Wi-Fi lúc được lúc không, tự nối lại khi máy ảnh tắt rồi bật, và thêm chế độ ưu tiên tốc độ live view qua Wi-Fi. v0.5.2 thêm áp style cho ảnh có sẵn trong thư viện và tuỳ chọn máy ảnh tự tắt. v0.5.3 cho xem ảnh trên thẻ qua Wi-Fi và lưu bản 3MP (danh sách thẻ qua Wi-Fi đã chạy trên RP). v0.5.4 sửa chạm lấy nét, hiện khung AF thật của máy, sửa live view Wi-Fi không lên hình, thumbnail video qua cáp và thêm biểu tượng AF, chụp liên tiếp. v0.5.4 đã chạy trên RP qua cáp (chạm lấy nét đúng chỗ, video có trong danh sách thẻ). v0.5.5 chỉ vẽ ô AF đã nét khi bám mặt hoặc vùng (RP gửi lưới 143 ô), đổi vòng chọn thông số sang biểu tượng, thử lại khi máy báo bận và cho thông báo tự ẩn sau 4 giây. v0.5.6 sửa lỗi máy ảnh báo BUSY khi live view chuyển về màn hình máy (vòng lặp live view cũ vẫn chạy), chỉ đọc thẻ khi mở tab Thẻ, mở sẵn ngày mới nhất, làm lại tab Ảnh và tab Style (ảnh lớn, giữ để xem gốc, so sánh tách đôi, toàn màn hình), gọn tab Kết nối với nút (i); v0.5.6 đã chạy trên RP. v0.5.7 trả nút AF về nhấn nửa cò (lệnh DoAf mới ở v0.5.4 làm máy ảnh báo BUSY), chỉ còn một khung AF trên live view, tab Style xoay ngang có cột chọn style bên phải, và làm mờ các nút cần máy ảnh khi chưa kết nối. v0.5.8 bỏ bản trùng: ảnh đã lưu vào Ảnh của iPhone thì tab Ảnh đọc thẳng từ Ảnh, app không giữ bản thứ hai (chỉ giữ bộ nhớ đệm tối đa 120 MB cho ảnh vừa xem), thêm nút "Dọn bản trùng với Ảnh" cho ảnh từ các bản cũ. v0.5.8 đã chạy trên RP. v0.6 dịch toàn bộ giao diện sang tiếng Anh (mặc định), thêm lựa chọn ngôn ngữ English / Tiếng Việt và đổi tab Kết nối thành tab Cài đặt. v0.6 đã chạy trên RP. v0.6.1 mở app vào tab Photos, đọc danh sách thẻ qua Wi-Fi bằng một lệnh cho mỗi thư mục (GetObjectInfoEx) thay vì từng tệp, ưu tiên tải ảnh hơn live view khi dùng Wi-Fi (live view mặc định trên màn hình máy ảnh), thêm lựa chọn cỡ ảnh lưu về (1MP, 3MP, 5MP, nguyên bản) và sửa chip style trùng màu. v0.6.1 đã chạy trên RP. v0.6.2 đọc danh sách thẻ qua cáp USB-C bằng cùng cách nhanh như Wi-Fi, cho vuốt ngón tay để chọn nhiều ảnh (tab Photos và Card), và ẩn vòng chỉnh thông số khi thu gọn bảng trên live view. v0.6.2 đã chạy trên RP. v0.7 tự nối khi cắm cáp USB-C, thêm cử chỉ như app Ảnh (chụm lưới, phóng ảnh, vuốt xuống để đóng), bảng thông tin EXIF có biểu đồ histogram, chỉnh RAW với hồ sơ màu, Tự động, sao chép thiết lập và chuyển RAW hàng loạt, khử nhiễu chuyên sâu cho ảnh ISO cao, và dọn bộ nhớ (thủ công và tự động hằng tuần). v0.7 đã chạy trên RP (khử nhiễu dùng được). v0.7.1 đo nhiễu thật của từng ảnh (BayesShrink) và gợi ý mức theo ISO từ 6400, lưới đổi số cột ngay khi chụm, phóng ảnh không còn trượt sang ảnh khác, hiện ISO, tốc độ, khẩu kiểu Lightroom, thêm so sánh hai ảnh và gom nhóm ảnh gần giống kèm gợi ý ảnh tốt nhất. v0.7.2 thay bộ khử nhiễu bằng non-local means (Metal, Core Image) có đo nhiễu theo phương pháp Immerkær, ảnh sạch được giữ nguyên; xem trước kéo được khắp ảnh ở 100%; khử nhiễu hàng loạt; quét ảnh giống nhau chỉ phân tích ảnh mới. v0.7.3 đo nhiễu ở hai cỡ (hạt mịn và hạt thô kiểu JPEG) và khử thêm hạt thô ở nửa độ phân giải, bộ lọc nhạy hơn. v0.7.4 và 0.7.5 sửa lỗi Khử nhiễu đôi khi không mở được ảnh (bộ nhớ đệm xoá ngay bản vừa chép từ Ảnh vì tệp mang ngày chụp cũ). v0.7.6 thêm bước thứ hai kiểu BM3D (lấy kết quả lần đầu làm chuẩn để so vùng, cửa sổ 11x11), mạnh hơn nhiều ở mức cao. v0.8: nhập từ thẻ nhận ra tệp đã nhập (bỏ qua hoặc nhập lại), tuỳ chọn album riêng khi lưu vào Ảnh (iOS không cho app lưu vào Thư viện chia sẻ), ảnh giống nhau chấm điểm ánh sáng và duyệt bằng cách vuốt. v0.8.1: giảm tải khi dùng (khung live view chỉ vẽ lại phần hình, hỏi máy ảnh thưa hơn khi không ở màn chụp, dừng live view khi app chạy nền), phát video bằng trình phát của iOS, khử nhiễu và style sửa thẳng ảnh gốc trong Ảnh (hoàn nguyên được) hoặc lưu ảnh mới. v0.9: thiết kế lại toàn bộ app; **chưa thử trên máy thật**.

### Giao diện v0.9

- **Ba tab:** Chụp, Thư viện, Style. Cài đặt mở từ nút ở góc màn Chụp. App mở vào màn Chụp, đúng cách bố trí dùng lần trước. Màu chủ đạo chọn được.
- **Chụp:** live view không bị che, bốn thông số lớn, bộ thiết lập một chạm (Dùng lần trước, Trẻ em trong nhà, Du lịch, Phố đêm, tự lưu), và vùng chụp một tay: chạm để chụp, giữ để chụp liên tiếp, vuốt để bù sáng.
- **App và máy ảnh cùng đổi:** khi nối, app hiện đúng thiết lập của máy ảnh và không gửi gì. Sau đó thay đổi mới nhất được giữ, dù ở app hay ở máy.
- **Thư viện:** ảnh trên điện thoại và trên thẻ ở một chỗ, thẻ báo số ảnh chưa nhập và nhập bằng một nút.
- **Sửa ảnh:** một màn hình cho một hoặc nhiều ảnh, RAW hoặc JPEG.
- **Xoá chỉ hỏi một lần:** ảnh bỏ khi đang xem hoặc so sánh được ẩn ngay, có Hoàn tác, rồi xoá chung một lần khi đóng. Hộp thoại của iOS khi xoá ảnh trong Ảnh không tắt được, nên app không hỏi thêm; tệp chỉ có trong app và ảnh trên thẻ thì app hỏi một lần.

### Tính năng và mức độ sẵn sàng

| Tính năng | Kết nối | Trạng thái | Ghi chú |
|---|---|---|---|
| Chụp đến đâu ảnh về đến đó, JPEG trước, RAW sau | USB-C | Chạy trên RP (v0.1) | Sự kiện PTP của Canon và hàng đợi ưu tiên JPEG |
| Chụp không cần thẻ, ảnh lưu thẳng vào điện thoại | USB-C | Chạy trên RP (v0.1) | Cần bật "Nhả màn trập không cần thẻ" trên máy |
| Live view, chỉnh tốc độ, khẩu, ISO, bù sáng, cân bằng trắng | USB-C | Chạy trên RP (v0.1) | v0.3: hàng Tv, Av, ±, ISO và hàng WB, đo sáng, AF, chế độ chụp liên tiếp, Picture Style dưới live view; chạm vào ô để mở vòng xoay giá trị |
| Màn Chụp dọc và ngang | USB-C | Mới (v0.3), chưa thử | Dọc: live view trên, bảng điều khiển tối bên dưới. Ngang: cột nút trái, live view giữa, bảng điều khiển phải. Có nút phóng to x1/x5/x10, lật gương, nút AF riêng |
| Live view hiện trên điện thoại, máy ảnh hoặc cả hai | USB-C | Mới (v0.4), chưa thử | Nút ở thanh trên màn Chụp và trong Cài đặt. "Cả hai" giữ màn hình máy ảnh sáng để vẫn bấm được nút và vòng xoay trên máy; app cập nhật theo giá trị máy báo về |
| Servo AF và kiểu AF | USB-C | Mới (v0.4), chưa thử | Ô AF chọn One Shot hoặc Servo; ô Kiểu AF chọn Khuôn mặt + Bám, 1 điểm, Vùng, Mở rộng, Điểm nhỏ. Máy từ chối giá trị không hỗ trợ và nhật ký ghi lại |
| Chụp liên tiếp | USB-C | Mới (v0.4), chưa thử | Đặt chế độ chụp liên tiếp rồi giữ nút chụp trên app; thả tay là dừng |
| Kết nối Wi-Fi (EOS Utility, PTP/IP) | Wi-Fi | Mới (v0.5), chưa thử | Dò máy (SSDP và mô tả UPnP cổng 49152) rồi mới ghép đôi trên cổng 15740, đúng trình tự EOS Utility. Ảnh tự về, live view và chỉnh thông số chạy như cáp nhưng chậm hơn |
| Tự nối lại Wi-Fi | Wi-Fi | Mới (v0.5.1), chưa thử | Khi máy ảnh ngừng trả lời quá 8 giây (tắt máy, máy ngủ, ra khỏi vùng sóng), app báo nhẹ trên màn Chụp và thử lại mỗi 3 giây trong 15 phút, cứ 8 lần thì dò lại cả mạng phòng khi máy đổi địa chỉ. Giữ nguyên mã ghép đôi nên máy không hỏi lại |
| Wi-Fi: ưu tiên tốc độ live view | Wi-Fi | Mới (v0.5.1), chưa thử | Khi bật, app hỏi sự kiện máy ảnh khoảng mỗi giây thay vì 5 lần mỗi giây để kênh lệnh dành cho khung hình, và giải mã hình ở cạnh dài 1024 điểm ảnh. Máy ảnh không có lệnh chọn chất lượng live view, nên dung lượng mỗi khung không đổi |
| Xem ảnh trên thẻ qua Wi-Fi | Wi-Fi | Mới (v0.5.3), chưa thử | Đọc danh sách bằng lệnh PTP chuẩn (GetObjectHandles, GetObjectInfo), thư mục mới nhất trước, danh sách hiện dần. Thumbnail (GetThumb) tải theo thứ tự ảnh đang hiện trên màn hình và lưu lại trên điện thoại. Chạm ảnh: RAW đọc ảnh xem trước nhúng trong 1,5 MB đầu file; JPEG phải tải cả file rồi thu nhỏ để xem |
| Lưu bản 3MP | Mọi | Mới (v0.5.3), chưa thử | Nút Lưu 3MP cạnh Lưu nguyên bản, và lựa chọn khi nhập nhiều ảnh. JPEG: tải cả file rồi thu về 2121 x 1414, giữ EXIF. RAW qua Wi-Fi: dùng ảnh xem trước nhúng (khoảng 1,7MP), không tải cả file |
| Chạm lấy nét và khung AF của máy | Mọi | Sửa (v0.5.4), chưa thử | Log ngày 19/12 cho thấy app gửi toạ độ chạm theo thang 8192 x 8192 nên máy không dời điểm AF. Nay gửi TouchAfPosition [3, x, y] theo điểm ảnh cảm biến (khối 0x0e, RP 6240 x 4148), lấy nét bằng DoAf/AfCancel và đọc kết quả từ khung AF máy gửi (khối 0x08: 48 chờ, 17/18 đã nét). Khung AF thật của máy vẽ trên live view: trắng khi chờ, xanh khi nét |
| Xoá ảnh trên thẻ | Mọi | Mới (v0.5.5), chưa thử | Nút thùng rác trong màn xem ảnh (từng tệp) và khi Chọn (nhiều tệp, cả ngày). Luôn hỏi lại trước khi xoá. Qua cáp dùng ImageCaptureCore; qua Wi-Fi gửi DeleteObject của Canon (0x9105), máy từ chối thì dùng lệnh chuẩn (0x100B). Ảnh đang khoá bảo vệ (0x200F) được giữ lại và báo số lượng |
| Áp style cho ảnh trong thư viện | Không cần máy | Mới (v0.5.2), chưa thử | Tab Style: chọn tối đa 30 ảnh bất kỳ, app lưu thêm bản JPEG đã áp style vào Ảnh với ngày chụp của ảnh gốc |
| Máy ảnh tự tắt | Mọi | Mới (v0.5.2), chưa thử | Tab Kết nối: Theo cài đặt máy ảnh, 3 phút, 10 phút hoặc Không tự tắt. Đổi thuộc tính Auto power off (0xD114) khi nối, nhớ giá trị cũ và trả lại khi bấm Ngắt kết nối |
| Thước cân bằng của máy ảnh | Mọi | Mới (v0.5), chưa thử | Đọc khối 0x10 trong dữ liệu live view (nghiêng ngang, chúc ngóc, đơn vị 1/100 độ). Không dùng cảm biến điện thoại. Không hiện gì nếu máy không gửi |
| Khung lấy nét tại điểm chạm | USB-C | Mới (v0.2), chưa thử | Trắng khi đang lấy nét, xanh khi máy nhận lệnh, cam khi lỗi. Màu dựa trên phản hồi của lệnh nửa nút chụp, chưa đọc được vùng AF thật của máy |
| Thông tin kiểu Canon trên live view | Mọi | Mới (v0.2), chưa thử | Chế độ chụp, AF, đo sáng, số ảnh còn lại, pin, Tv, Av, thang EV, ISO, WB. v0.4: pin hiện theo vạch vì máy chỉ báo 4 mức qua USB (0xD111); mã chế độ chụp cần hiệu chỉnh theo log |
| Ảnh trên thẻ: nhóm theo ngày, thu gọn nhóm, xem trước, chọn nhiều, nhập hàng loạt | USB-C | v0.2 chạy trên RP; xem trước mới (v0.4), chưa thử | Chạm vào ảnh để xem trước (đọc ảnh xem trước trong file, chưa lưu gì), vuốt qua lại, nút "Tải về điện thoại" riêng. Nút Thu gọn ở thanh trên, chạm tiêu đề ngày để mở hoặc gập. Lọc JPEG, RAW, Video |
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

### Wi-Fi (v0.5)

Bản v0.2 hỏng vì app gửi yêu cầu ghép đôi PTP/IP thẳng vào cổng 15740. Máy Canon bỏ qua yêu cầu đó nếu trước đó không có bước "dò máy" mà EOS Utility luôn làm: gửi SSDP M-SEARCH tìm dịch vụ `ICPO-WFTEOSSystemService` rồi đọc `/upnp/CameraDevDesc.xml` ở cổng 49152 (theo ghi nhận của dự án Groundglass trên EOS R6 Mark III). v0.5 làm đúng trình tự này.

Cách dùng: trên máy ảnh chọn Wi-Fi function > Remote control (EOS Utility) > Easy connection, cho iPhone vào mạng Wi-Fi máy ảnh phát, mở tab Kết nối và bấm Tìm máy ảnh trên Wi-Fi. Lần đầu bấm OK trên máy ảnh để ghép đôi. App giữ cố định mã thiết bị và tên "CanonConnect" để những lần sau máy kết nối lại không hỏi.

Giới hạn: iOS chỉ cho gửi SSDP multicast khi app có quyền đặc biệt của Apple mà Apple ID miễn phí không có, nên app gửi SSDP thẳng (unicast) tới địa chỉ máy ảnh. Nếu RP chỉ chấp nhận multicast thì cách này không đủ. Từ v0.5.3 xem ảnh trên thẻ qua Wi-Fi dùng lệnh PTP trực tiếp vì ImageCaptureCore không thấy máy ảnh qua Wi-Fi. RP chỉ có Wi-Fi 2.4 GHz nên live view qua Wi-Fi sẽ chậm hơn cáp (ước tính vài khung hình mỗi giây, chưa đo). Bluetooth không dùng: chế độ EOS Utility không cần Bluetooth. Chế độ Smartphone (Camera Connect) và CCAPI không được hỗ trợ.

### Video quay từ live view

Không phải Full HD. Video được ghép từ chính các khung hình live view mà máy ảnh gửi qua cáp, nên độ phân giải bằng live view của máy (với EOS RP khoảng 960×640, chưa đo trên máy thật) và số khung hình mỗi giây bằng tốc độ live view về được qua USB 2.0. Kích thước và số khung hình thật hiện trên nhãn REC khi quay và trong Cài đặt của màn Chụp. Muốn Full HD hoặc 4K thì máy ảnh phải tự quay vào thẻ nhớ; đó là việc có thể làm ở bản sau (bấm quay từ app, file nằm trên thẻ, tải về sau).

### Cấu trúc code

```
Packages/EOSCore/        Logic thuần, có unit test: PTP container, mã lệnh Canon,
                         đọc sự kiện, hàng đợi JPEG trước, 540 style và LUT
CanonConnect/Transport/  USB qua ImageCaptureCore, nhật ký chẩn đoán trong app
CanonConnect/Canon/      Phiên làm việc với EOS: remote mode, poll sự kiện, live view, zoom, chụp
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

- Các phần mới của v0.4 và v0.5 chưa chạy trên máy thật (xem bảng).
- Trình tự Wi-Fi lấy từ ghi nhận trên EOS R6 Mark III; RP đời cũ hơn có thể khác, nhất là bước SSDP unicast và chế độ điều khiển từ xa (app thử 5 trước, máy từ chối thì dùng 1).
- Khối cân bằng 0x10 trong live view được ghi nhận trên R6 Mark III, chưa biết RP có gửi không.
- Mã kiểu AF (0xD1BA), servo AF (0xD108) và chế độ xuất live view "Cả hai" (0xD1B0 = 3) lấy từ libgphoto2, chưa đối chiếu trên RP.
- Mã chế độ chụp (0xD105, 0xD138), mã chế độ chụp liên tiếp (0xD106) và Picture Style (0xD110) lấy từ libgphoto2, cần đối chiếu log trên RP.
- Lệnh zoom live view (0x9158) chưa thử trên RP.
- Màu khung lấy nét dựa trên phản hồi lệnh nửa nút chụp, không phải vùng AF máy ảnh báo về.
- Chế độ lưu "Cả hai" (thẻ và điện thoại) là thử nghiệm.
- Tốc độ truyền ở trên là ước tính.

### Nguồn tham khảo

- Apple: ImageCaptureCore (`ICCameraDevice.requestSendPTPCommand`), danh sách RAW hỗ trợ (support.apple.com/127493)
- libgphoto2 / libmtp `ptp.h`: mã lệnh và sự kiện Canon EOS
- CIPA DC-005 (PTP/IP) và dự án mã nguồn mở Groundglass (github.com/akhater/groundglass): trình tự dò máy và ghép đôi Wi-Fi kiểu EOS Utility, khối live view 0x10
- Apple Developer Forums: quyền multicast `com.apple.developer.networking.multicast`
- Canon Europe: thông số EOS RP

Picture Style là thương hiệu của Canon. App này không chứa file `.pf2`/`.pf3` nào của Canon hay bên thứ ba.
