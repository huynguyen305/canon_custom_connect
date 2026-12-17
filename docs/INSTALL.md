# Cài app lên iPhone bằng Apple ID miễn phí và Sideloadly (Windows)

Cách này không tốn tiền. App ký bằng Apple ID miễn phí chỉ dùng được 7 ngày, sau đó phải ký lại (Sideloadly có chế độ tự làm mới nếu máy tính bật và iPhone cùng mạng). Mỗi Apple ID miễn phí cài tối đa 3 app tự ký cùng lúc.

### 1. Chuẩn bị máy Windows

1. Gỡ bản iTunes và iCloud tải từ Microsoft Store (nếu có).
2. Cài **iTunes** và **iCloud** bản tải từ trang của Apple (bản web). Sideloadly cần bản web, bản Microsoft Store sẽ không nhận iPhone.
3. Tải và cài Sideloadly từ sideloadly.io.

### 2. Tải file app

1. Mở trang Actions của repo, chọn lần build mới nhất có dấu tích xanh.
2. Ở mục **Artifacts**, tải `CanonConnect-unsigned` (cần đăng nhập GitHub).
3. Giải nén file zip để lấy `CanonConnect-unsigned.ipa`.

### 3. Ký và cài

1. Cắm iPhone vào máy tính, mở khoá iPhone, bấm **Tin cậy** máy tính này.
2. Mở Sideloadly, kéo file `.ipa` vào cửa sổ.
3. Nhập Apple ID, bấm **Start**, nhập mật khẩu Apple ID trong Sideloadly và mã xác thực hai bước nếu Apple hỏi.
4. Trên iPhone (iOS 16 trở lên): **Cài đặt > Quyền riêng tư & Bảo mật > Chế độ nhà phát triển**, bật lên và khởi động lại máy.
5. **Cài đặt > Cài đặt chung > VPN & Quản lý thiết bị**, chọn email Apple ID vừa dùng và bấm **Tin cậy**.

### 4. Thử lần đầu với EOS RP

1. Trên máy ảnh: Menu > Cài đặt chụp > **Nhả màn trập không cần thẻ: Bật** (nếu muốn chụp không thẻ). Tắt Wi-Fi của máy ảnh khi dùng cáp.
2. Cắm cáp USB-C từ máy ảnh vào iPhone, bật máy ảnh.
3. Mở app, vào tab **Kết nối**, bấm **Kết nối qua cáp USB-C**, cho phép quyền truy cập máy ảnh và Ảnh khi iOS hỏi.
4. Sang tab **Chụp**: live view tự bật. Bấm nút bánh răng để chọn nơi lưu **Điện thoại**, lưới, thước cân bằng, rồi chụp thử.

Nếu bước nào không chạy: tab **Kết nối > Nhật ký chẩn đoán**, bấm nút chia sẻ và gửi file log (qua Zalo, mail hoặc lưu vào Tệp).

### Lỗi thường gặp

- **Sideloadly báo không thấy thiết bị:** cài lại iTunes và iCloud bản web, khởi động lại máy, bấm Tin cậy trên iPhone, thử cáp hoặc cổng khác.
- **"Untrusted Developer" khi mở app:** làm bước 3.5.
- **Lỗi chữ ký hoặc provisioning profile:** chỉnh đúng ngày giờ trên cả máy tính và iPhone.
- **Hết 7 ngày, app không mở được:** kéo lại file `.ipa` vào Sideloadly và ký lại với cùng Apple ID.

Nguồn: hướng dẫn và FAQ trên sideloadly.io.
