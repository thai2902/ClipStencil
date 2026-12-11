import SwiftUI

struct ExportAlbumSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let isBulk: Bool
    var bulkReview: BulkExportDraft? = nil
    var presetID: String = ""
    let onConfirm: (ExportAlbumPlan, BulkDuplicatePolicy) -> Void

    @State private var mode = ExportAlbumMode.daily
    @State private var startDate = Date()
    @State private var videosPerAlbumText = "10"
    @State private var duplicatePolicy = BulkDuplicatePolicy.skip

    private var outputCount: Int? {
        bulkReview?.outputCount(for: duplicatePolicy)
    }

    private var videosPerAlbum: Int? { Int(videosPerAlbumText.trimmingCharacters(in: .whitespaces)) }

    private var plan: ExportAlbumPlan? {
        let needsQuota = isBulk && outputCount != 0
        if needsQuota, videosPerAlbum == nil { return nil }
        return try? ExportAlbumPlan(mode: mode, startDate: startDate,
                                    videosPerAlbum: needsQuota ? videosPerAlbum : nil)
    }

    var body: some View {
        NavigationStack {
            List {
                if let bulkReview {
                    Section(bulkReview.mode.title) {
                        LabeledContent("Tổng số tổ hợp", value: bulkReview.combinations.count.formatted())
                        LabeledContent("File đã tồn tại", value: bulkReview.duplicateCount.formatted())
                        LabeledContent {
                            Text(bulkReview.outputCount(for: duplicatePolicy), format: .number)
                                .fontWeight(.semibold)
                                .foregroundStyle(StudioColor.accent)
                        } label: {
                            Text("Số video sẽ xuất").fontWeight(.semibold)
                        }
                    }
                    .listRowBackground(StudioColor.surface)
                }
                if let bulkReview, !bulkReview.existing.isEmpty {
                    Section {
                        Picker("File đã tồn tại", selection: $duplicatePolicy) {
                            ForEach(BulkDuplicatePolicy.allCases) { policy in
                                Text(policy.title).tag(policy)
                            }
                        }
                        ForEach(bulkReview.combinations.filter { bulkReview.existing.contains($0) }, id: \.self) { item in
                            Text(item.fileName(presetID: presetID))
                                .font(.caption.monospaced())
                        }
                    } header: {
                        Text("\(bulkReview.duplicateCount) file trùng")
                    } footer: {
                        Text(duplicatePolicy == .skip
                             ? "Giữ các file trùng và chỉ xuất những tổ hợp chưa có file."
                             : "Thay file trùng sau khi video mới lưu thành công. Photos có thể yêu cầu xác nhận thay video cũ.")
                    }
                    .listRowBackground(StudioColor.surface)
                }
                if outputCount != 0 {
                    Section {
                        Picker("Lưu vào Photos", selection: $mode) {
                            ForEach(ExportAlbumMode.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        DatePicker(isBulk ? "Ngày bắt đầu phân phối" : "Ngày album",
                                   selection: $startDate, displayedComponents: .date)
                        if isBulk {
                            LabeledContent("Video mỗi album") {
                                TextField("Số video", text: $videosPerAlbumText)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(minWidth: 60)
                                    .accessibilityLabel("Video mỗi album")
                            }
                            if (videosPerAlbum ?? 0) <= 0 {
                                Text("Nhập số video lớn hơn 0.").foregroundStyle(.red)
                            }
                        }
                    } footer: {
                        Text(mode == .daily
                             ? "Thêm vào album OUT theo ngày đã có; ngày chưa có album sẽ được tạo mới."
                             : "Tạo album OUT riêng cho lần xuất này, kể cả khi đã có album trùng tên.")
                    }
                    .listRowBackground(StudioColor.surface)
                    if let plan, let first = try? plan.albumTitle(for: 0) {
                        Section("Phân phối") {
                            Label(first, systemImage: "photo.on.rectangle")
                                .font(.headline.monospaced())
                                .foregroundStyle(StudioColor.accent)
                            if isBulk {
                                Text("Mỗi \(videosPerAlbum ?? 0) video của batch này chuyển sang ngày kế tiếp. Không tính video đã có trong album; album cuối nhận phần còn lại.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                if let outputCount, outputCount > 0,
                                   let last = try? plan.albumTitle(for: outputCount - 1) {
                                    Text("\(outputCount) video · \(plan.albumCount(for: outputCount)) album · \(first) → \(last)")
                                        .font(.footnote)
                                }
                            }
                        }
                        .listRowBackground(StudioColor.surface)
                    }
                }
            }
            .listStyle(.plain)
            .studioForm()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Album xuất")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { dismiss() }
                }
                .studioToolbarItem()
                ToolbarItem(placement: .confirmationAction) {
                    Button(outputCount == 0 ? "Xác nhận bỏ qua" : "Xuất và lưu") {
                        guard let plan else { return }
                        onConfirm(plan, duplicatePolicy)
                    }
                    .disabled(plan == nil)
                }
                .studioToolbarItem()
            }
        }
        .presentationCornerRadius(0)
    }
}
