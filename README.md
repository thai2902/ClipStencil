# ClipStencil

ClipStencil là ứng dụng iPhone để dựng video theo mẫu có thể tái sử dụng. Thu hoặc nhập lời thoại để định nhịp cho từng đoạn, gán clip vào các slot rồi xuất một video MP4. Khi cần nhiều phiên bản, chọn một album Photos cho mỗi slot và để ứng dụng ghép, xuất hàng loạt theo cùng mẫu.

## Cách dùng

1. **Tạo mẫu.** Chọn **Create template**, đặt tên và thu lời thoại hoặc nhập bản ghi từ Files. Mỗi đoạn lời thoại tạo một slot video theo thời lượng của đoạn đó. Trong **Template editor**, bạn có thể cắt, sắp xếp, ghép hoặc thu lại các đoạn, phát từ slot đang chọn và thêm nhạc nền hoặc hiệu ứng âm thanh từ tệp của mình.
2. **Xuất một video.** Mở mẫu đã lưu và chọn **Create project**. Gán một clip từ Photos cho mỗi slot, chỉnh phần clip sẽ dùng và cách vừa khung, rồi xem trước. **Export** lưu MP4 vào album Photos. Bạn cũng có thể chia sẻ tệp hoặc lưu vào Files, và mở lại project để thay clip sau.
3. **Xuất hàng loạt.** Chọn **Bulk export** từ mẫu. Tìm và chọn một album có video cho mỗi slot, chọn cách ghép rồi xem danh sách đầu ra trước khi xuất vào Photos. Có thể dùng album theo ngày hoặc tạo album mới, chia số video mỗi album và xem lịch sử xuất.

| Cách ghép | ClipStencil chọn clip như thế nào |
| --- | --- |
| **Ghép theo dòng** | Lấy clip cùng thứ tự ở mỗi album. Số video tối đa bằng số clip trong album ngắn nhất. |
| **Ghép chéo** | Tạo nhiều tổ hợp và tránh lặp cùng một cặp clip ở cùng vị trí giữa hai slot liền kề trong một lượt ghép. |

Ứng dụng lưu mẫu, project và media đã nhập trong vùng lưu trữ của app. Việc dựng và xuất diễn ra trên iPhone, không cần tài khoản hay máy chủ của ClipStencil. Photos có thể cần mạng để tải video nguồn từ iCloud.

## Build từ mã nguồn

Cần macOS, Xcode có iOS SDK hỗ trợ Swift 6 và iPhone chạy iOS 18 trở lên để chạy app. Dự án đã được build với Xcode 27.2.

```sh
git clone https://github.com/thai2902/ClipStencil.git
cd ClipStencil
open ClipStencil.xcodeproj
```

Trong Xcode, chọn scheme **ClipStencil**. Để chạy trên iPhone, chọn Apple Developer Team của bạn trong **Signing & Capabilities** và dùng bundle identifier riêng nếu cần. Chọn iPhone đã kết nối rồi bấm **Run**. Cấp quyền micro để thu lời thoại và quyền Photos để đọc album hoặc lưu video.

Để kiểm tra build mà không cần kết nối iPhone:

```sh
xcodebuild -project ClipStencil.xcodeproj -scheme ClipStencil \
  -configuration Debug -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

## Cấu trúc mã nguồn

| Thư mục | Vai trò |
| --- | --- |
| [`ClipStencil/Presentation`](ClipStencil/Presentation) | Giao diện SwiftUI cho thư viện, trình sửa mẫu, project và Bulk Export. |
| [`ClipStencil/Application`](ClipStencil/Application) | Quản lý thư viện và điều phối dựng video. |
| [`ClipStencil/Domain`](ClipStencil/Domain) | Mô hình preset, mẫu, project, `RenderPlan`, quy tắc ghép và chia album đầu ra. |
| [`ClipStencil/Infrastructure`](ClipStencil/Infrastructure) | Lưu trữ cục bộ, nhập và lưu video qua PhotoKit, thu âm và dựng video bằng AVFoundation. |
| [`ClipStencil/Resources/presets.json`](ClipStencil/Resources/presets.json) | Preset đi kèm ứng dụng. |
| [`Tests`](Tests) | Kiểm tra logic ghép âm thanh, project, lịch sử xuất và chia album. |

## Đóng góp

Mở [GitHub Issue](https://github.com/thai2902/ClipStencil/issues) để báo lỗi hoặc đề xuất tính năng. Với lỗi nhập, xem trước hoặc xuất video, hãy ghi phiên bản iOS, mẫu iPhone, các bước tái hiện và kết quả mong đợi. Pull request nên mô tả thay đổi và cách đã kiểm tra. Xem [ghi chú phát triển](DEVELOPMENT.md) để chạy kiểm tra chia album và xác minh thu âm trên iPhone thật.

## Giấy phép

Mã nguồn đang được công khai trên GitHub. Dự án chưa chọn giấy phép mã nguồn mở.
