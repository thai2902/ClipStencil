import AVFoundation
import AudioToolbox
import Photos
import SwiftUI

private struct Album: Identifiable {
    let id: String
    let name: String
    let assetIDs: [String]
}

private struct BulkOutput: Identifiable {
    let id = UUID()
    let url: URL
}

struct BulkEditor: View {
    let preset: VideoPreset
    let store: ProjectStore
    var template: VideoTemplate? = nil

    @AppStorage("bulkSelections") private var savedSelections = Data()
    @AppStorage("bulkOutputs") private var savedOutputs = Data()
    @State private var albums: [Album] = []
    @State private var albumKeyword = ""
    @State private var albumSlot: VideoSlot?
    @State private var selections: [String: String] = [:]
    @State private var authorization: PHAuthorizationStatus = .notDetermined
    @State private var loading = false
    @State private var exporting = false
    @State private var completed = 0
    @State private var batchTotal = 0
    @State private var planning = false
    @State private var outputs: [BulkOutput] = []
    @State private var errorMessage: String?
    @State private var batchResult: String?
    @State private var exportDraft: BulkExportDraft?
    @State private var history = BulkExportHistory()
    @State private var historyReady = false

    private let exportFiles = BulkExportFiles()
    private var journal: BulkExportJournal { store.bulkExportJournal }
    private var batches: [BulkExportBatch] { history.batches.filter { $0.presetID == preset.id } }

    private var selectedAlbums: [Album]? {
        let selected = preset.slots.compactMap { slot in
            albums.first { $0.id == selections[slot.id] }
        }
        return selected.count == preset.slots.count ? selected : nil
    }

    private var outputCount: Int {
        selectedAlbums?.map(\.assetIDs.count).min() ?? 0
    }

    var body: some View {
        List {
            StudioPageHeader(
                title: preset.name,
                subtitle: "Choose a Photos album for each video slot.",
                symbol: "square.stack.3d.up"
            )
            .padding(.vertical, 6)
            .listRowBackground(StudioColor.surface)

            Section {
                Text("Videos are ordered by date, oldest first.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if authorization == .limited {
                    Text("Only videos allowed in Photos settings are available.")
                        .font(.footnote)
                }
                ForEach(preset.slots) { slot in
                    Button {
                        albumSlot = slot
                    } label: {
                        LabeledContent(slot.name) {
                            HStack(spacing: 6) {
                                if let album = albums.first(where: { $0.id == selections[slot.id] }) {
                                    Text("\(album.name) (\(album.assetIDs.count))")
                                } else {
                                    Text("Choose album")
                                }
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            } header: {
                Text("Source albums")
            }
            .listRowBackground(StudioColor.surface)

            Section {
                if exporting || planning || loading {
                    ProgressView(
                        exporting ? "Exporting \(completed) of \(batchTotal)" :
                            planning ? "Đang tính số video…" : "Loading albums…"
                    )
                }
                Menu {
                    Button("Ghép theo dòng") {
                        Task { await prepareExport(mode: .column) }
                    }
                    Button("Ghép chéo") {
                        Task { await prepareExport(mode: .cross) }
                    }
                } label: {
                    Label("Export videos", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(StudioButtonStyle(prominent: true))
                .disabled(exporting || planning || loading || outputCount == 0 || !historyReady)
                Text("Ghép theo dòng: \(outputCount) videos. Ghép chéo: adjacent clip pairs are used once per batch.")
                    .font(.footnote)
                    .foregroundStyle(StudioColor.muted)
            } header: {
                Text("Output")
            }
            .listRowBackground(StudioColor.surface)

            if !batches.isEmpty {
                historySection
            }

            if !outputs.isEmpty {
                Section("Video xuất từ phiên bản cũ") {
                    ForEach(Array(outputs.enumerated()), id: \.element.id) { index, output in
                        ShareLink(item: output.url) {
                            Label("Video \(index + 1)", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                .listRowBackground(StudioColor.surface)
            }
        }
        .listStyle(.plain)
        .studioForm()
        .disabled(exporting || planning || loading)
        .navigationTitle("Bulk Export")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(exporting || planning || loading)
        .task {
            restoreSelections()
            restoreOutputs()
            await loadAlbums()
            do {
                try restoreHistory()
                historyReady = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .projectError($errorMessage)
        .sheet(item: $albumSlot) { slot in
            BulkAlbumPicker(
                title: slot.name,
                albums: albums,
                selectedID: selections[slot.id],
                keyword: $albumKeyword
            ) { albumID in
                selections[slot.id] = albumID
                saveSelections()
                albumSlot = nil
            }
        }
        .sheet(item: $exportDraft) { draft in
            ExportAlbumSettingsSheet(isBulk: true, bulkReview: draft, presetID: preset.id) { plan, policy in
                exportDraft = nil
                Task { await exportBatch(draft: draft, policy: policy, albumPlan: plan) }
            }
        }
        .alert("Xuất batch hoàn tất", isPresented: Binding(
            get: { batchResult != nil },
            set: { if !$0 { batchResult = nil } }
        )) {
            Button("OK", role: .cancel) { batchResult = nil }
        } message: {
            Text(batchResult ?? "")
        }
    }

    private func restoreSelections() {
        let all = (try? JSONDecoder().decode([String: [String: String]].self, from: savedSelections)) ?? [:]
        selections = all[preset.id] ?? [:]
    }

    private func saveSelections() {
        var all = (try? JSONDecoder().decode([String: [String: String]].self, from: savedSelections)) ?? [:]
        all[preset.id] = selections
        if let data = try? JSONEncoder().encode(all) {
            savedSelections = data
        }
    }

    private func restoreOutputs() {
        let all = (try? JSONDecoder().decode([String: [String]].self, from: savedOutputs)) ?? [:]
        outputs = (all[preset.id] ?? []).compactMap { relativePath in
            let url = URL.documentsDirectory.appending(path: relativePath)
            return FileManager.default.fileExists(atPath: url.path) ? BulkOutput(url: url) : nil
        }
    }

    private var historySection: some View {
        let latest = history.latest(for: preset.id)
        return Section("Lịch sử xuất") {
            ForEach(batches.reversed()) { batch in
                let saved = batch.items.filter(\.committed)
                DisclosureGroup {
                    ForEach(saved) { item in
                        let file = exportFiles.file(item.combination, presetID: batch.presetID)
                        if latest[item.combination]?.id != item.id {
                            Label("Video \(item.number) · Đã thay thế", systemImage: "arrow.trianglehead.clockwise")
                                .foregroundStyle(.secondary)
                        } else if exportFiles.exists(item.combination, presetID: batch.presetID) {
                            ShareLink(item: file) {
                                Label("Video \(item.number)", systemImage: "square.and.arrow.up")
                            }
                        } else {
                            Text("Video \(item.number) · File không còn")
                                .foregroundStyle(.secondary)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(batch.date, format: .dateTime.day().month().year().hour().minute())
                            .font(.subheadline.weight(.semibold))
                        Text("\(batch.mode.title) · \(saved.count)/\(batch.plannedCount) đã lưu · \(batch.skippedCount) bỏ qua · \(batch.status.title)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listRowBackground(StudioColor.surface)
    }

    private func restoreHistory() throws {
        history = try journal.load()
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        for batch in batches {
            var savedCount = batch.items.count { $0.committed }
            for item in batch.items where !item.committed {
                let found = PHAsset.fetchAssets(withLocalIdentifiers: [item.photoID], options: nil).firstObject != nil
                if !found, status == .limited { throw BatchAlbumError.previousUnavailable }
                if found {
                    try exportFiles.publish(id: item.id, combination: item.combination, presetID: batch.presetID)
                    savedCount += 1
                } else {
                    exportFiles.discard(id: item.id)
                }
                try journal.resolve(item.id, batchID: batch.id, saved: found)
            }
            if batch.status == .running {
                try journal.end(batch.id, completed: savedCount == batch.plannedCount)
            }
        }
        history = try journal.load()
    }

    private func loadAlbums() async {
        loading = true
        defer { loading = false }
        authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard authorization == .authorized || authorization == .limited else {
            errorMessage = "Allow access to Photos in Settings to select albums."
            return
        }
        var result: [Album] = []
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        collections.enumerateObjects { collection, _, _ in
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            let assets = PHAsset.fetchAssets(in: collection, options: options)
            var ordered: [(Date, String)] = []
            assets.enumerateObjects { asset, _, _ in
                ordered.append((asset.creationDate ?? .distantPast, asset.localIdentifier))
            }
            let ids = ordered.sorted {
                $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0
            }.map(\.1)
            if !ids.isEmpty {
                result.append(Album(id: collection.localIdentifier, name: collection.localizedTitle ?? "Album", assetIDs: ids))
            }
        }
        albums = result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func prepareExport(mode: BulkMixMode) async {
        guard let selectedAlbums, outputCount > 0, !exporting, !planning else { return }
        planning = true
        defer { planning = false }

        do {
            try restoreHistory()
            let assetIDs = selectedAlbums.map(\.assetIDs)
            let slotIDs = preset.slots.map(\.id)
            let files = exportFiles
            let presetID = preset.id
            let draft = await Task.detached(priority: .userInitiated) {
                let combinations = BulkMixPlanner.combinations(albums: assetIDs, mode: mode).map {
                    BulkCombination(slotIDs: slotIDs, assetIDs: $0)
                }
                let duplicates = Set(combinations.filter { files.exists($0, presetID: presetID) })
                return BulkExportDraft(mode: mode, combinations: combinations, existing: duplicates)
            }.value
            guard !draft.combinations.isEmpty else {
                errorMessage = "No valid combinations are available."
                return
            }
            exportDraft = draft
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func existing(in combinations: [BulkCombination]) -> Set<BulkCombination> {
        Set(combinations.filter { exportFiles.exists($0, presetID: preset.id) })
    }

    private func exportBatch(draft: BulkExportDraft, policy: BulkDuplicatePolicy, albumPlan: ExportAlbumPlan) async {
        guard !exporting, !planning else { return }
        guard existing(in: draft.combinations) == draft.existing else {
            errorMessage = "Danh sách file đã thay đổi. Mở lại Export videos để kiểm tra file trùng."
            return
        }

        let combinations = draft.selected(for: policy)
        let previous = history.latest(for: preset.id)
        let sourceIDs = Set(combinations.flatMap(\.assetIDs))
        if policy == .overwrite, draft.existing.contains(where: {
            guard let prior = previous[$0] else { return false }
            return sourceIDs.contains(prior.photoID)
        }) {
            errorMessage = "Một video cần xuất đè đang được dùng làm nguồn. Hãy chọn Bỏ qua hoặc đổi album nguồn."
            return
        }

        let batch = BulkExportBatch(
            presetID: preset.id, mode: draft.mode, plannedCount: combinations.count,
            skippedCount: draft.combinations.count - combinations.count
        )
        let checkpoint = journal
        let writer = ExportAlbumWriter(plan: albumPlan)
        exporting = true
        completed = 0
        batchTotal = combinations.count
        defer { exporting = false }

        if !combinations.isEmpty { VideoExportWakeLock.begin() }
        defer {
            if !combinations.isEmpty { VideoExportWakeLock.end() }
        }

        do {
            try checkpoint.begin(batch)
            if !combinations.isEmpty {
                try await ExportAlbumWriter.requestAccess()
            }
            for (index, combination) in combinations.enumerated() {
                try Task.checkCancellation()
                let title = try albumPlan.openingTitle(projectName: preset.name, for: index)
                let id = UUID()
                let video = try await renderOutput(combination: combination, title: title, id: id)
                let previousID = draft.existing.contains(combination) ? previous[combination]?.photoID : nil
                let number = title.number
                do {
                    try await writer.save(video: video, outputIndex: index, replacing: previousID) { photoID in
                        try checkpoint.stage(
                            BulkExportItem(id: id, combination: combination, number: number, photoID: photoID),
                            batchID: batch.id
                        )
                    }
                } catch {
                    try? checkpoint.resolve(id, batchID: batch.id, saved: false)
                    exportFiles.discard(id: id)
                    throw error
                }
                // Keep the checkpoint if Photos succeeds but publishing the file is interrupted.
                try exportFiles.publish(id: id, combination: combination, presetID: preset.id)
                try checkpoint.resolve(id, batchID: batch.id, saved: true)
                completed += 1
            }
            try checkpoint.end(batch.id, completed: true)
            history = try checkpoint.load()
            let details = writer.summary.isEmpty ? "" : "\n\(writer.summary)"
            batchResult = "Đã lưu \(completed) video vào Photos. Bỏ qua \(batch.skippedCount) tổ hợp.\(details)"
            if completed > 0 { AudioServicesPlaySystemSound(1007) }
        } catch {
            try? checkpoint.end(batch.id, completed: false)
            if let current = try? checkpoint.load() { history = current }
            errorMessage = "Đã dừng sau khi lưu \(completed)/\(batchTotal) video.\n\(error.localizedDescription)"
        }
    }

    private func renderOutput(combination: BulkCombination, title: OpeningVideoTitle, id: UUID) async throws -> URL {
        var imported: [String] = []
        defer { imported.forEach { store.removeMedia($0) } }
        do {
            try Task.checkCancellation()
            var project = VideoProject(presetId: preset.id, templateSnapshot: template)
            for (slot, assetID) in zip(preset.slots, combination.assetIDs) {
                let url = try await importVideo(id: assetID)
                let reference: String
                do {
                    reference = try store.adoptMedia(at: url)
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
                imported.append(reference)
                project.assign(ClipAssignment(slotId: slot.id, mediaReference: reference))
            }
            let composition = try await RenderCoordinator(store: store).prepare(project: project, preset: preset)
            let output = try exportFiles.prepare(id: id, combination: combination, presetID: preset.id)
            try await composition.export(to: output, openingTitle: title)
            return output
        } catch {
            exportFiles.discard(id: id)
            throw error
        }
    }

    private func importVideo(id: String) async throws -> URL {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw ProjectError.invalidVideo
        }
        return try await ImportedVideo.currentVersion(of: asset).url
    }
}

private struct BulkAlbumPicker: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let albums: [Album]
    let selectedID: String?
    @Binding var keyword: String
    let onSelect: (String?) -> Void

    private var filteredAlbums: [Album] {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return albums }
        return albums.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let matches = filteredAlbums
        NavigationStack {
            List {
                Section {
                    if matches.isEmpty {
                        Text(albums.isEmpty ? "No albums with videos" : "No matching albums")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(matches) { album in
                        let selected = selectedID == album.id
                        Button {
                            onSelect(album.id)
                        } label: {
                            HStack {
                                Text("\(album.name) (\(album.assetIDs.count))")
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(StudioColor.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    if albums.contains(where: { $0.id == selectedID }) {
                        Button("Clear album selection") { onSelect(nil) }
                    }
                }
                .listRowBackground(StudioColor.surface)
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Search albums", text: $keyword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !keyword.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { keyword = "" }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(StudioColor.raised, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(StudioColor.background)
            }
            .studioForm()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
