# Cài và thử app bằng Xcode trên máy Mac (Apple ID miễn phí)

Cách này build thẳng từ mã nguồn lên iPhone, và Xcode hiện nhật ký (log) của app khi anh cắm EOS RP. Nhật ký này giúp sửa lỗi lần thử đầu nhanh hơn nhiều so với chỉ xem màn hình. App ký bằng Apple ID miễn phí vẫn chỉ dùng được 7 ngày.

### 1. Chuẩn bị máy Mac (làm một lần)

1. Cài **Xcode** từ App Store (khá nặng, nên tải trước). Mở Xcode một lần để nó cài thêm thành phần.
2. Mở Terminal, cài XcodeGen (công cụ tạo file project từ `project.yml`):

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
brew install xcodegen
```

Nếu máy đã có Homebrew thì bỏ qua dòng đầu.

### 2. Lấy mã nguồn và tạo project

```bash
cd ~/Desktop
git clone https://github.com/huynguyen305/canon_custom_connect.git
cd canon_custom_connect
xcodegen generate
open CanonConnect.xcodeproj
```

### 3. Ký bằng Apple ID của anh

1. Xcode > **Settings > Accounts**, bấm **+**, đăng nhập Apple ID của anh (không dùng Apple ID của chủ máy Mac).
2. Ở cột trái chọn project **CanonConnect**, chọn target **CanonConnect**, tab **Signing & Capabilities**.
3. Tick **Automatically manage signing**, ở **Team** chọn "Tên anh (Personal Team)".
4. Nếu Xcode báo bundle identifier đã bị dùng, đổi thành ví dụ `com.huynguyen305.canonconnect2`.

### 4. Cài lên iPhone

1. Cắm iPhone vào Mac, mở khoá, bấm **Tin cậy**.
2. Trên iPhone: **Cài đặt > Quyền riêng tư & Bảo mật > Chế độ nhà phát triển**, bật và khởi động lại.
3. Trên thanh trên cùng của Xcode, chọn iPhone của anh làm nơi chạy, bấm nút **Run** (hoặc Cmd+R).
4. Lần đầu iPhone có thể báo nhà phát triển không tin cậy: vào **Cài đặt > Cài đặt chung > VPN & Quản lý thiết bị**, chọn Apple ID của anh, bấm **Tin cậy**, rồi bấm Run lại.

### 5. Chạy qua Wi-Fi để cổng iPhone trống cho máy ảnh

iPhone chỉ có một cổng, mà cổng đó phải cắm máy ảnh. Vì vậy cho Xcode nói chuyện với iPhone qua Wi-Fi:

1. Khi iPhone vẫn đang cắm Mac: Xcode > **Window > Devices and Simulators**, chọn iPhone, tick **Connect via network**. Mac và iPhone phải cùng mạng Wi-Fi.
2. Rút cáp khỏi Mac. Trong danh sách thiết bị, iPhone vẫn hiện với biểu tượng mạng.
3. Bấm **Run** lại để app chạy dưới sự theo dõi của Xcode.

### 6. Thử với EOS RP và lấy nhật ký

1. Mở vùng console: **View > Debug Area > Activate Console** (Shift+Cmd+C). Ở ô lọc góc dưới, gõ `CanonConnect`.
2. Cắm cáp USB-C từ EOS RP vào iPhone, bật máy ảnh.
3. Trong app: tab **Kết nối** > **Kết nối qua cáp USB-C**, cho phép các quyền iOS hỏi.
4. Sang tab **Chụp**: bật live view, chọn nơi lưu **Điện thoại**, chụp 2 đến 3 tấm (nếu được thì một tấm RAW+JPEG).
5. Bấm vào console, Cmd+A rồi Cmd+C, dán vào một file text và gửi lại để sửa.

Nhật ký ghi từng lệnh gửi tới máy ảnh, mã máy ảnh trả lời, và nội dung sự kiện (ví dụ "có ảnh mới"). Nhật ký không chứa ảnh hay thông tin tài khoản.
