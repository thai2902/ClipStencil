# ClipStencil — Project Summary

**Cập nhật:** 20/11/2026  
**Trạng thái:** Đã chốt định hướng Phase 1; chưa triển khai  
**Nền tảng ưu tiên:** iOS  
**Định vị:** Preset-Based Video Mixing App

## 1. Product Vision

ClipStencil giúp người dùng sản xuất video theo mẫu mà không cần tự chỉnh sửa timeline như các video editor truyền thống. Người dùng chọn một preset, gán video vào các slot theo yêu cầu, xem trước và xuất video hoàn chỉnh.

**Điểm khác biệt:** template xác định trước nhịp video, thời lượng và cách xử lý mỗi clip; thao tác của người dùng được rút gọn thành chọn video và xuất bản.

## 2. Chế độ sản phẩm

| Chế độ | Input | Output | Phạm vi |
|---|---|---|---|
| **Single Mode** | 1 clip/slot | 1 video | **Phase 1** |
| **Bulk/Batch Mode** | 1 album/collection/slot, tự chọn clip theo mixing rules | Nhiều video | Phase sau; chưa triển khai |

**Quyết định Phase 1:** sử dụng **preset có sẵn**, chưa có Template Designer. Chỉ triển khai Single Mode; không triển khai album-per-slot, mixing rules hay batch export.

## 3. Luồng người dùng Phase 1

1. Mở **Preset Gallery**, duyệt preset theo tên, thumbnail, độ dài, số slot và tỷ lệ khung hình.
2. Chọn preset để tạo **Video Project**.
3. Tại **Clip Assignment**, gán **đúng một video cho mỗi slot** thông qua iOS PhotosPicker; có thể thay hoặc đổi thứ tự clip khi phù hợp.
4. Áp dụng thiết lập slot mặc định; chỉ chỉnh những thuộc tính preset cho phép override.
5. **Preview** video cuối cùng, kiểm tra đủ slot và thời lượng.
6. **Export** một video MP4; lưu vào Photos hoặc Files.
7. Có thể mở lại project đã lưu để thay clip và export lại.

### Màn hình cốt lõi

- **Preset Gallery:** danh sách preset và thông tin ngắn.
- **Project / Clip Assignment:** preview, slot list, progress đã gán, picker, cài đặt được phép chỉnh.
- **Preview & Export:** playback, validation, export settings, progress, lưu/chia sẻ kết quả.

## 4. Slot và tính năng MVP

Mỗi `VideoSlot` quy định vị trí và **thời lượng đầu ra cố định** trong video. Các thuộc tính ưu tiên:

| Nhóm | Phase 1 (ưu tiên P0) | Có thể để sau (P1+) |
|---|---|---|
| Timing | Duration, auto trim Start/Center/End, manual trim, speed | Smart trim, advanced looping |
| Visual | Crop Fit/Fill, brightness, contrast, saturation | Keyframes, overlays phức tạp |
| Audio | Mute nguồn | Nhạc nền, mix audio nâng cao |
| Output | MP4/H.264, preset resolution/FPS | Nhiều codec/format |
| Timeline | Các slot nối tiếp | Multi-track, transitions nâng cao |

**Nguyên tắc:** thời lượng đầu ra không phụ thuộc độ dài video nguồn. Engine phải xác định clip cần lấy trong nguồn dựa trên duration và speed, đồng thời áp dụng chính sách lỗi/fallback nếu nguồn quá ngắn.

## 5. Domain / Data Model

```text
VideoPreset (immutable)
  id, schemaVersion, name, thumbnail, canvas, slots[], exportSettings

VideoSlot
  id, name, durationMs, defaultSettings, allowedOverrides

VideoProject (mutable)
  id, presetId, assignments[], updatedAt

ClipAssignment
  slotId, mediaReference, trimStartMs?, settingsOverrides

RenderPlan (immutable snapshot)
  resolvedSegments[], outputSettings, totalDurationMs

RenderJob
  id, renderPlan, status, progress, outputPath?
```

- Template/preset **không chứa đường dẫn media của người dùng**.
- Clip assignments và overrides lưu riêng trong project.
- `RenderPlan` là đầu vào chung cho cả preview và export để giảm sai khác kết quả.
- Preset schema **không phụ thuộc AVFoundation**; định nghĩa rõ ngữ nghĩa các thông số (trim/speed/crop/brightness) để Android có thể thực hiện nhất quán.
- Lưu preset và project ở dạng JSON có version để hỗ trợ migration.

### Ví dụ preset JSON (rút gọn)

```json
{
  "schemaVersion": 1,
  "id": "product-review-15s",
  "canvas": { "width": 1080, "height": 1920, "fps": 30 },
  "slots": [
    {
      "id": "hook",
      "name": "Hook",
      "durationMs": 3000,
      "defaultSettings": {
        "trim": "center",
        "speed": 1.0,
        "crop": "fill",
        "mute": true
      },
      "allowedOverrides": ["trim", "crop"]
    }
  ],
  "exportSettings": { "container": "mp4", "videoCodec": "h264" }
}
```

*Lưu ý:* ví dụ JSON minh họa cấu trúc, chưa phải schema production hoàn chỉnh.

## 6. Kiến trúc iOS Phase 1

**Khuyến nghị:** **Native iOS = SwiftUI + AVFoundation**, offline-first, không cần backend.

```text
Presentation (SwiftUI)
  Preset Gallery | Project Editor | Media Picker | Preview | Export
          ↓
Application
  Preset Service | Project Service | Media Import | Render Coordinator
          ↓
Domain
  VideoPreset | VideoSlot | ClipAssignment | RenderPlan | Validation
          ↓
Infrastructure
  Bundled JSON Presets | File Storage | PhotosPicker/PhotoKit
  AVFoundation | Core Image / Metal (khi cần)
```

### Render Pipeline

`Validate → Resolve RenderPlan → Compose Segments → Apply Effects → Encode → Save/Share`

- **Picker:** PhotosPicker/PhotoKit.
- **Metadata & composition:** AVFoundation.
- **Effects:** ưu tiên những hiệu ứng engine hỗ trợ ổn định; dùng Core Image / Metal khi cần.
- **Preview:** AVPlayer + composition phù hợp; kiểm chứng hiệu ứng khớp export.
- **Export:** AVAssetExportSession hoặc AVAssetReader/Writer khi pipeline đòi hỏi kiểm soát sâu hơn.
- **Storage:** cân nhắc sao chép media về sandbox hoặc quản lý reference bền vững; không phụ thuộc URL tạm của PhotosPicker.

## 7. Android Roadmap & Cross-Platform Decision

**Quyết định:** **Native-first, contract-first**. Xây iOS ổn định trước, sau đó phát triển Android native thay vì đổi sang Flutter/KMP ngay ở Phase 1.

| Thành phần | iOS | Android tương lai |
|---|---|---|
| UI | SwiftUI | Jetpack Compose |
| Media selection | PhotosPicker | Android Photo Picker |
| Playback | AVPlayer | Media3 ExoPlayer |
| Composition/export | AVFoundation | Media3 Transformer / MediaCodec khi cần |
| Effects | Core Image / Metal | Media3 Effects / OpenGL |
| Logic chia sẻ | Preset JSON schema, rendering semantics, validation fixtures, acceptance tests | Cùng contract |

**Lý do:** chia sẻ Flutter/KMP UI vẫn không loại bỏ sự khác biệt media engine. Rủi ro trọng yếu là trim, codec, effects, duration, preview/export parity và thiết bị Android đa dạng. Chưa cần shared runtime; về Phase 2 có thể cân nhắc Rust core dùng chung cho render planning và deterministic mixing rules.

**Mốc mở Android:** sau khi pipeline iOS và preset contract ổn định (không nhất thiết đợi mọi tính năng iOS hoàn thiện). Bắt đầu bằng Android technical spike: import 3 clip → trim → compose → export, đối chiếu cùng bộ fixture với iOS.

## 8. Edge Cases & Technical Risks

| Trường hợp/rủi ro | Hướng xử lý |
|---|---|
| Thiếu clip | Disable export, chỉ rõ slot chưa gán |
| Clip nguồn ngắn hơn yêu cầu | Báo lỗi hoặc fallback được preset định nghĩa; không tự tăng tốc vô hạn |
| Clip nguồn dài hơn | Auto trim đúng chiến lược |
| FPS, orientation, resolution khác nhau | Normalize theo output, crop/fit có chủ đích |
| HDR → SDR | Tone-map/convert có kiểm chứng |
| Media nguồn hết quyền truy cập / file tạm bị xóa | Reference bền vững hoặc app-managed copy; yêu cầu chọn lại khi cần |
| Preview không khớp export | Dùng chung RenderPlan, test output thực tế |
| Render chậm / thiếu RAM | Benchmark thiết bị thật, giảm độ phân giải preview, giới hạn tài nguyên |
| Export gián đoạn | Không mất project; export lại được |

## 9. Acceptance Criteria Phase 1

- [ ] Có thể chọn preset và tạo project.
- [ ] Mỗi slot được gán đúng một clip.
- [ ] Thay clip không ảnh hưởng assignments khác.
- [ ] Settings và thời lượng các slot được áp dụng đúng.
- [ ] Preview và export nhất quán về thứ tự, trim, crop và hiệu ứng.
- [ ] Xuất đúng **một** MP4, lưu vào Photos/Files.
- [ ] Project được lưu, mở lại và sửa tiếp.
- [ ] Chạy offline trên thiết bị iPhone thật.
- [ ] Xử lý rõ các trường hợp thiếu clip, clip ngắn, media không còn truy cập được.

## 10. Lộ trình triển khai đề xuất

1. **Vertical slice / PoC:** preset cố định 3 slot, Photos import, auto trim, compose và export trên iPhone thật.
2. **MVP data + UX:** JSON presets, gallery, project persistence, clip assignment, validation.
3. **Render fidelity:** speed, crop, color effects, preview/export consistency, format handling.
4. **Hardening:** export progress/cancel, errors, quality, codec/device testing.
5. **Android technical spike:** cùng contract/fixtures, Media3, đánh giá trade-off trước khi xây Android UI đầy đủ.
6. **Future Phase 2:** album-per-slot, mixing rules, deterministic combinations, duplicate rules, batch generation/export.

## 11. Những quyết định đã chốt và còn mở

**Đã chốt**
- Phase 1: iOS, **preset-only**, **single mode**, một clip/slot, một video/output.
- Preset schema độc lập nền tảng, tách preset/project/assignment/render plan.
- Định hướng native iOS trước và native Android sau; không bắt buộc Flutter/KMP.
- Bulk/batch mixing là hướng chiến lược dài hạn, không nằm trong Phase 1.

**Cần xác minh/chốt khi làm PoC**
- iOS minimum deployment target và danh sách iPhone hỗ trợ.
- Danh sách preset đóng gói ban đầu (đề xuất: Product Review, Daily Vlog, Before/After).
- Chính sách clip ngắn hơn slot (reject / freeze / loop / speed trong giới hạn).
- Bộ effect nào được cho phép override trong Phase 1.
- Chính xác cơ chế preview đạt parity với export và hiệu năng mục tiêu.
- Output resolution, FPS, codec và HDR support matrix cho MVP.

---

**Đề xuất bước tiếp theo:** thực hiện PoC 3-slot với SwiftUI + AVFoundation, chốt preset JSON schema v1 và bộ test fixture video trước khi triển khai đầy đủ UI.
