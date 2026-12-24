import AVKit
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ProjectEditor: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    let projectID: UUID
    let preset: VideoPreset
    let library: ProjectLibrary
    private struct Inspector: Identifiable {
        let track: TimelineTrack
        let itemID: String?
        var id: String { itemID ?? track.rawValue }
    }

    @State private var inspector: Inspector?
    @State private var playheadMs = 0
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var previewRevision: Date?
    @State private var previewUpdating = false
    @State private var previewError: String?
    @State private var playing = false
    @State private var player: AVPlayer?
    @State private var playbackSession: VoiceAudioSession?
    @State private var output: URL?
    @State private var savedToPhotos = false
    @State private var showExportOptions = false
    @State private var pendingSaveURL: URL?
    @State private var savedAlbumName: String?

    private var coordinator: RenderCoordinator { RenderCoordinator(store: library.store) }
    private var project: VideoProject? { library.projects.first { $0.id == projectID } }

    private var allSlotsAvailable: Bool {
        guard let project else { return false }
        return preset.slots.allSatisfy { slot in
            project.assignment(for: slot.id).flatMap {
                library.store.mediaURL(for: $0.mediaReference)
            } != nil
        }
    }

    var body: some View {
        Group {
            if let project {
                editor(for: project)
            } else {
                ContentUnavailableView("Project unavailable", systemImage: "film")
            }
        }
        .navigationTitle(preset.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    pausePreview()
                    pendingSaveURL = nil
                    showExportOptions = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .accessibilityLabel("Export MP4")
                .disabled(busy || player == nil || previewRevision != project?.updatedAt || !allSlotsAvailable)
            }
            .studioToolbarItem()
        }
        .projectError(Binding(
            get: { inspector == nil ? errorMessage : nil },
            set: { errorMessage = $0 }
        ))
        .background(StudioColor.background.ignoresSafeArea())
        .studioNavigation()
        .sheet(isPresented: $showExportOptions) {
            ExportAlbumSettingsSheet(isBulk: false) { plan, _ in
                let existingOutput = pendingSaveURL
                showExportOptions = false
                run {
                    try await ExportAlbumWriter.requestAccess()
                    VideoExportWakeLock.begin()
                    defer { VideoExportWakeLock.end() }
                    savedToPhotos = false
                    savedAlbumName = nil
                    if existingOutput == nil { try await export() }
                    guard let url = existingOutput ?? output else { return }
                    savedAlbumName = try await ExportAlbumWriter(plan: plan).save(video: url, outputIndex: 0)
                    savedToPhotos = true
                }
            }
        }
        .sheet(item: $inspector) { selection in
            InspectorSheet(busy: busy, content: { inspectorContent(selection) })
                .interactiveDismissDisabled(busy)
                .projectError($errorMessage)
        }
        .task(id: project?.updatedAt) {
            await refreshPreview()
        }
        .task(id: player) {
            guard let player else { return }
            let (times, continuation) = AsyncStream<CMTime>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let observer = player.addPeriodicTimeObserver(
                forInterval: CMTime(value: 1, timescale: 10), queue: .main
            ) { time in
                continuation.yield(time)
            }
            defer {
                player.removeTimeObserver(observer)
                continuation.finish()
            }
            for await time in times {
                let seconds = time.seconds
                guard self.player === player, playing, seconds.isFinite else { continue }
                playheadMs = min(preset.durationMs, max(0, Int(seconds * 1_000)))
                if playheadMs >= preset.durationMs { pausePreview() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { event in
            guard let finishedItem = event.object as? AVPlayerItem,
                  finishedItem === player?.currentItem else { return }
            playheadMs = preset.durationMs
            pausePreview()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
            if event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                pausePreview()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { pausePreview() }
        }
        .onDisappear { pausePreview() }
    }

    private func editor(for project: VideoProject) -> some View {
        let tracks = timelineItems(for: project)
        let videoItems = tracks[.video, default: []]
        let assignedCount = videoItems.filter(\.hasMedia).count
        let firstEmptySlot = videoItems.first { !$0.hasMedia }
        let layout = verticalSizeClass == .compact
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            : AnyLayout(VStackLayout(spacing: 12))

        return layout {
            preview(assignedCount: assignedCount, firstEmptySlot: firstEmptySlot)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .studioCard()

            VStack(spacing: 8) {
                ProjectTimeline(
                    durationMs: preset.durationMs, fps: preset.canvas.fps, playheadMs: playheadMs,
                    tracks: tracks, playing: playing,
                    canPlay: player != nil && previewRevision == project.updatedAt && !busy,
                    togglePlayback: togglePlayback, seek: { position in
                        pausePreview()
                        seek(position)
                    }, select: selectTrack
                )
                .disabled(busy)
                renderControls()
            }
            .frame(maxWidth: verticalSizeClass == .compact ? 460 : .infinity)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func selectTrack(_ track: TimelineTrack, item: TimelineItem?) {
        pausePreview()
        if let item, track == .video || track.isTemplateTrack { seek(item.startMs) }
        inspector = Inspector(track: track, itemID: item?.id)
    }

    private func preview(assignedCount: Int, firstEmptySlot: TimelineItem?) -> some View {
        ZStack {
            assignedCount == 0 ? StudioColor.surface : Color.black
            if assignedCount > 0, let player {
                TimelinePlaybackSurface(player: player)
                    .accessibilityLabel("Video preview")
            }
            if previewUpdating {
                ProgressView()
                    .padding(12)
                    .studioCard(fill: StudioColor.raised)
                    .accessibilityLabel("Updating preview")
            } else if let previewError {
                VStack(spacing: 8) {
                    Text(previewError).font(.footnote).multilineTextAlignment(.center)
                    Button("Retry Preview") { run { await refreshPreview() } }
                        .buttonStyle(StudioButtonStyle())
                }
                .padding()
            } else if assignedCount == 0, let firstEmptySlot {
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 8) {
                        StudioGlyph(symbol: player == nil ? "play.rectangle" : "waveform")
                        Text(player == nil ? "Add video to preview" : "Audio preview ready")
                            .font(.headline)
                        Text("\(assignedCount) of \(preset.slots.count) slots assigned")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(StudioColor.muted)
                        addFirstClip(firstEmptySlot)
                    }
                    .padding(12)
                    addFirstClip(firstEmptySlot)
                }
                .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func addFirstClip(_ item: TimelineItem) -> some View {
        Button {
            selectTrack(.video, item: item)
        } label: {
            Label("Add clip", systemImage: "plus")
        }
        .buttonStyle(StudioButtonStyle(prominent: true))
        .disabled(busy)
    }

    @ViewBuilder
    private func renderControls() -> some View {
        if busy || savedToPhotos || output != nil {
            HStack(spacing: 8) {
                if busy {
                    ProgressView("Working…")
                        .font(.footnote)
                } else if savedToPhotos {
                    Label(savedAlbumName.map { "Saved to \($0)" } ?? "Saved to Photos", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(StudioColor.mint)
                }
                Spacer(minLength: 0)
                if let output {
                    Menu("Save", systemImage: "square.and.arrow.down") {
                        ShareLink(item: output) { Label("Share or Save to Files", systemImage: "square.and.arrow.up") }
                        Button("Save to Photos", systemImage: "photo") {
                            pendingSaveURL = output
                            showExportOptions = true
                        }
                    }
                    .frame(minHeight: 44)
                    .disabled(busy)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func refreshPreview() async {
        guard !Task.isCancelled else { return }
        previewError = nil
        guard let snapshot = project else { return }
        let hasVideo = preset.slots.contains { slot in
            snapshot.assignment(for: slot.id).flatMap {
                library.store.mediaURL(for: $0.mediaReference)
            } != nil
        }
        guard hasVideo || snapshot.hasPreviewAudio else {
            player = nil
            previewUpdating = false
            return
        }

        previewUpdating = true
        do {
            let prepared = try await coordinator.prepare(project: snapshot, preset: preset, purpose: .preview)
            guard !Task.isCancelled, project?.updatedAt == snapshot.updatedAt else { return }
            let updatedPlayer = AVPlayer(playerItem: prepared.playerItem(showsVideo: hasVideo))
            let position = min(playheadMs, max(0, preset.durationMs - (1_000 / preset.canvas.fps)))
            updatedPlayer.seek(to: time(position), toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
            player = updatedPlayer
            previewRevision = snapshot.updatedAt
            previewUpdating = false
        } catch {
            guard !Task.isCancelled, project?.updatedAt == snapshot.updatedAt else { return }
            player = nil
            previewError = error.localizedDescription
            previewUpdating = false
        }
    }

    private func togglePlayback() {
        guard let player else { return }
        if playing {
            pausePreview()
            return
        }
        do {
            playbackSession = try VoiceAudioSession(capturing: false, requireOutputVolume: false)
            if playheadMs >= preset.durationMs { seek(0) }
            playing = true
            player.play()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func pausePreview() {
        player?.pause()
        playing = false
        playbackSession?.restore()
        playbackSession = nil
    }

    private func seek(_ milliseconds: Int) {
        playheadMs = min(preset.durationMs, max(0, milliseconds))
        player?.seek(to: time(playheadMs), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func time(_ milliseconds: Int) -> CMTime {
        CMTime(value: Int64(milliseconds), timescale: 1_000)
    }

    private func timelineItems(for project: VideoProject) -> [TimelineTrack: [TimelineItem]] {
        var start = 0
        let video = preset.slots.map { slot in
            let item = TimelineItem(
                id: slot.id, title: slot.name, startMs: start, durationMs: slot.durationMs,
                hasMedia: project.assignment(for: slot.id).flatMap {
                    library.store.mediaURL(for: $0.mediaReference)
                } != nil
            )
            start += slot.durationMs
            return item
        }
        var tracks: [TimelineTrack: [TimelineItem]] = [.video: video]
        for (track, clip) in [(TimelineTrack.audio, project.audio), (.overlay, project.overlay)] {
            guard let clip else { continue }
            tracks[track] = [TimelineItem(
                id: clip.mediaReference, title: clip.name, startMs: clip.startMs,
                durationMs: clip.duration(in: preset.durationMs),
                hasMedia: library.store.mediaURL(for: clip.mediaReference) != nil
            )]
        }
        for placement in project.templateAudio(in: preset) {
            guard let start = placement.startMs, start < preset.durationMs else { continue }
            let clip = placement.clip
            tracks[placement.track, default: []].append(TimelineItem(
                id: clip.id.uuidString, title: clip.name, startMs: start,
                durationMs: min(clip.durationMs, preset.durationMs - start),
                hasMedia: library.store.templateMediaURL(for: clip.mediaReference) != nil
            ))
        }
        return tracks
    }

    @ViewBuilder
    private func inspectorContent(_ selection: Inspector) -> some View {
        if let project {
            if selection.track.isTemplateTrack {
                templateAudioInspector(selection, project: project)
            } else if selection.track == .video,
                      let slot = preset.slots.first(where: { $0.id == selection.itemID }) {
                let assignment = project.assignment(for: slot.id)
                let available = assignment.flatMap { library.store.mediaURL(for: $0.mediaReference) } != nil
                Section(slot.name + " · " + slot.durationLabel) {
                    if assignment != nil && !available { Text("Clip unavailable").foregroundStyle(.secondary) }
                    VideoPickerButton(title: available ? "Replace video" : "Choose video") { item in
                        run { try await importClip(item, for: slot) }
                    }
                    if let assignment, available { overrides(for: slot, assignment: assignment) }
                }
                .disabled(busy)
            } else {
                accessoryInspector(selection.track, clip: selection.track == .audio ? project.audio : project.overlay)
            }
            if busy { ProgressView("Importing…") }
        }
    }

    private func templateAudioInspector(_ selection: Inspector, project: VideoProject) -> some View {
        let placements = project.templateAudio(in: preset).filter { placement in
            placement.track == selection.track &&
                (selection.itemID == nil || placement.clip.id.uuidString == selection.itemID)
        }
        return Section(selection.track.title) {
            ForEach(placements, id: \.clip.id) { placement in
                LabeledContent {
                    if let start = placement.startMs {
                        Text("\(Double(start) / 1_000, format: .number.precision(.fractionLength(0...3))) s")
                            .monospacedDigit()
                    }
                } label: {
                    Text(placement.clip.name)
                    Text("From template")
                }
            }
        }
    }

    @ViewBuilder
    private func accessoryInspector(_ track: TimelineTrack, clip: TrackClip?) -> some View {
        let replacing = clip != nil
        Section(track.title) {
            if let clip {
                Text(clip.name)
                LabeledContent("Starts at", value: (Double(clip.startMs) / 1_000).formatted(.number.precision(.fractionLength(1))) + " s")
                Button("Move to playhead") {
                    var updated = clip
                    updated.startMs = accessoryStartMs
                    do { try setAccessory(updated, for: track) } catch { errorMessage = error.localizedDescription }
                }
                .disabled(clip.startMs == accessoryStartMs)
            }
            if track == .audio {
                AudioPickerButton(title: replacing ? "Replace audio" : "Import audio from Files") { result in
                    run { try await importAudio(result.get(), replacing: clip) }
                }
            } else {
                VideoPickerButton(title: replacing ? "Replace overlay" : "Choose overlay video") { item in
                    run {
                        guard let video = try await item.loadTransferable(type: ImportedVideo.self) else {
                            throw ProjectError.invalidVideo
                        }
                        try await importAccessory(video.url, name: "Overlay video", track: .overlay, replacing: clip)
                    }
                }
            }
            if replacing {
                Button("Remove from timeline", role: .destructive) {
                    do { try setAccessory(nil, for: track) } catch { errorMessage = error.localizedDescription }
                }
            }
        }
        .disabled(busy)
    }

    private var accessoryStartMs: Int {
        let frameMs = 1_000 / Double(preset.canvas.fps)
        let frame = min(floor(Double(playheadMs) / frameMs), ceil(Double(preset.durationMs) / frameMs) - 1)
        return max(0, Int((frame * frameMs).rounded()))
    }

    private func importAudio(_ source: URL, replacing clip: TrackClip?) async throws {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let temporary = URL.temporaryDirectory.appending(path: UUID().uuidString)
            .appendingPathExtension(source.pathExtension)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await Task.detached {
            try FileManager.default.copyItem(at: source, to: temporary)
        }.value
        try await importAccessory(temporary, name: source.lastPathComponent, track: .audio, replacing: clip)
    }

    private func importAccessory(_ url: URL, name: String, track: TimelineTrack, replacing clip: TrackClip?) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let duration = try await coordinator.renderer.sourceDurationMs(at: url, mediaType: track == .audio ? .audio : .video)
        let reference = try library.store.adoptMedia(at: url)
        let trackClip = TrackClip(
            mediaReference: reference, name: name,
            startMs: clip?.startMs ?? accessoryStartMs, sourceDurationMs: duration
        )
        do {
            try setAccessory(trackClip, for: track)
        } catch {
            library.store.removeMedia(reference)
            throw error
        }
    }

    private func setAccessory(_ clip: TrackClip?, for track: TimelineTrack) throws {
        guard var project else { throw ProjectError.compositionFailed }
        let previous: TrackClip?
        switch track {
        case .audio:
            previous = project.audio
            project.audio = clip
        case .overlay:
            previous = project.overlay
            project.overlay = clip
        case .video, .templateVoice, .templateAudio:
            return
        }
        project.updatedAt = Date()
        try library.save(project)
        resetPreview()
        if let previous, previous.mediaReference != clip?.mediaReference {
            library.store.removeMedia(previous.mediaReference)
        }
    }

    @ViewBuilder
    private func overrides(for slot: VideoSlot, assignment: ClipAssignment) -> some View {
        if slot.allowedOverrides.contains(.trim) {
            Picker("Auto Trim", selection: Binding(
                get: { assignment.settingsOverrides.trim ?? slot.defaultSettings.trim },
                set: { value in update(assignment) { $0.trim = value } }
            )) {
                ForEach(TrimAnchor.allCases) { Text($0.rawValue.capitalized).tag($0) }
            }
        }
        if slot.allowedOverrides.contains(.crop) {
            Picker("Framing", selection: Binding(
                get: { assignment.settingsOverrides.crop ?? slot.defaultSettings.crop },
                set: { value in update(assignment) { $0.crop = value } }
            )) {
                ForEach(CropMode.allCases) { Text($0.rawValue.capitalized).tag($0) }
            }
        }
    }

    private func update(_ assignment: ClipAssignment, change: (inout SettingsOverrides) -> Void) {
        guard var project else { return }
        var updated = assignment
        change(&updated.settingsOverrides)
        project.assign(updated)
        do {
            try library.save(project)
            resetPreview()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importClip(_ item: PhotosPickerItem, for slot: VideoSlot) async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let imported: ImportedVideo
        if (authorization == .authorized || authorization == .limited),
           let id = item.itemIdentifier,
           let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
            imported = try await ImportedVideo.currentVersion(of: asset)
        } else {
            guard let selected = try await item.loadTransferable(type: ImportedVideo.self) else {
                throw ProjectError.invalidVideo
            }
            imported = selected
        }
        defer { try? FileManager.default.removeItem(at: imported.url) }
        let availableMs = try await coordinator.renderer.sourceDurationMs(at: imported.url)
        guard availableMs > 0 else { throw ProjectError.invalidVideo }

        guard var project else { return }
        let previous = project.assignment(for: slot.id)
        let reference = try library.store.adoptMedia(at: imported.url)
        project.assign(ClipAssignment(
            slotId: slot.id, mediaReference: reference, settingsOverrides: previous?.settingsOverrides ?? .init()
        ))
        do {
            try library.save(project)
        } catch {
            library.store.removeMedia(reference)
            throw error
        }
        resetPreview()
        if let previous {
            library.store.removeMedia(previous.mediaReference)
        }
    }

    private func resetPreview() {
        pausePreview()
        player = nil
        previewRevision = nil
        previewError = nil
        previewUpdating = true
        if let output { try? FileManager.default.removeItem(at: output) }
        output = nil
        savedToPhotos = false
    }

    private func export() async throws {
        guard let project, previewRevision == project.updatedAt, allSlotsAvailable else { return }
        pausePreview()
        let composition = try await coordinator.prepare(project: project, preset: preset, purpose: .export)
        let url = URL.temporaryDirectory.appending(path: "ClipStencil-\(UUID().uuidString).mp4")
        do {
            try await composition.export(to: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        if let output { try? FileManager.default.removeItem(at: output) }
        output = url
        savedToPhotos = false
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await operation()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct InspectorSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let busy: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            List {
                content()
                    .listRowBackground(StudioColor.surface)
                    .background(DisableScrollBounce())
            }
            .listStyle(.plain)
            .studioForm()
            .navigationTitle("Clip settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(busy)
                }
                .studioToolbarItem()
            }
        }
        .presentationCornerRadius(0)
        .presentationDetents([.height(250), .large])
    }
}

private struct VideoPickerButton: View {
    let title: String
    let onPick: (PhotosPickerItem) -> Void
    @State private var selection: PhotosPickerItem?

    var body: some View {
        PhotosPicker(title, selection: $selection, matching: .videos, preferredItemEncoding: .current)
            .onChange(of: selection) { _, item in
                guard let item else { return }
                selection = nil
                onPick(item)
            }
    }
}

private struct AudioPickerButton: View {
    let title: String
    let onPick: (Result<URL, any Error>) -> Void
    @State private var presented = false

    var body: some View {
        Button(title) { presented = true }
            .fileImporter(isPresented: $presented, allowedContentTypes: [.audio], onCompletion: onPick)
    }
}

private struct TimelinePlaybackSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlaybackView {
        PlaybackView()
    }

    func updateUIView(_ view: PlaybackView, context: Context) {
        view.playerLayer.player = player
    }

    final class PlaybackView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
