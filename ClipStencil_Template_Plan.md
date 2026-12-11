# Kế hoạch Template Editor cho ClipStencil iOS

Dựng template một lần rồi thay clip trong các slot để xuất đơn hoặc xuất batch. Nhạc, hiệu ứng âm thanh và từng bản ghi lời thoại thuộc về template và được dùng lại ở cả hai chế độ.

| Mốc | Việc thực hiện | Điều kiện nghiệm thu |
| --- | --- | --- |
| 1. Dữ liệu và lưu trữ | Lưu template riêng với preset có sẵn. Lưu canvas, slot, nhiều đoạn âm thanh và overlay. Quản lý file nhập và bản thu trong app. Ghim bản template khi tạo project để các lần chỉnh sửa sau không đổi project cũ. | Đọc lại được dữ liệu và file media sau khi mở lại app. Preset và project cũ vẫn dùng được. |
| 2. Preview và render | Dùng cùng timeline cho preview, xuất đơn và xuất batch. Trộn tiếng gốc, nhạc, hiệu ứng và lời thoại với vị trí, điểm cắt nguồn và âm lượng riêng. | Nhạc và lời thoại chồng lên nhau đúng thời điểm. Frame đánh số đầu batch dịch hình và tiếng cùng nhau. |
| 3. Dựng hình | Tạo mới hoặc nhân bản preset, đổi tên, chỉnh canvas/FPS, thêm/xóa/sắp xếp slot, chỉnh thời lượng, trim, crop, tốc độ và tiếng gốc. Dùng lại bố cục preview phía trên, timeline phía dưới. | Tạo và lưu template Hook → Demo → CTA, dùng clip mẫu để xem trước rồi mở lại để sửa. |
| 4. Âm thanh và ghi âm | Thêm hàng Âm thanh và Ghi âm. Nhập file, thu từ playhead, nghe lại, thu lại, di chuyển, cắt hai đầu và chỉnh âm lượng. Cảnh báo đoạn vượt biên. | Thu hai câu tách biệt trên cùng nhạc nền. Bản thu cũ còn nguyên nếu hủy thu lại hoặc micro bị ngắt. |
| 5. Sử dụng và nghiệm thu | Thư viện có Sửa, Tạo project và Xuất batch. Ghép theo dòng và ghép chéo dùng cùng nội dung template. Batch xuất tuần tự từng video. | Trên iPhone SE 2020, tạo/lưu/mở lại template, thay clip, xuất đơn và thử cả hai kiểu batch. Đối chiếu hình/tiếng ở đầu và tại điểm đổi slot, cùng album và hộp thoại kết quả. |

Nhạc nền có thể bám thời gian chung. Lời thoại có thể bám một slot và di chuyển theo slot, với điểm lệch riêng. Khi rút ngắn slot, hiển thị phần lời thoại vượt biên để người dùng kiểm tra trước khi lưu.

Mốc tích hợp đầu tiên là một template 3 slot, một nhạc nền và hai câu thoại, có thể mở lại và xuất đúng âm thanh trên iPhone SE 2020. Kiểm chứng luồng này trước khi làm waveform và thao tác kéo cắt chi tiết.
