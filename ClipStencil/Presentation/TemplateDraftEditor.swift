import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct TemplateDraftEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(VoiceCapture.noiseReductionPreference) private var reduceNoise = false
    @State var draft: VideoTemplate
    let library: ProjectLibrary

    @State private var importKind: TemplateAudioClip.Kind = .music
    @State private var recordingRequest: TemplateRecordingRequest?
    @State private var capture = TimelineVoiceCapture()
    @GestureState private var holdingRecord = false
    @State private var startedByHold = false
    @State private var importing = false
    @State private var loading = false
    @State private var confirmClose = false
    @State private var errorMessage: String?
    @State private var selectedRecording: UUID?
    @State private var playback: AVPlayer?
    @State private var playbackSession: VoiceAudioSession?
    @State private var playbackTask: Task<Void, Never>?
    @State private var playbackNotice: String?
    @State private var playhead: (slotID: UUID, offsetMs: Int)?
    @State private var reachedPlaybackEnd = false

    private var recordings: [TemplateRecordingSlot] { draft.recordingSlots.filter { $0.take != nil } }

    private var playheadProgress: Double {
        guard let playhead,
              let take = recordings.first(where: { $0.id == playhead.slotID })?.take,
              take.durationMs > 0 else { return 0 }
        return min(1, Double(playhead.offsetMs) / Double(take.durationMs))
    }

    private var selectedIndex: Int? {
        draft.recordingSlots.firstIndex { $0.id == selectedRecording && $0.take != nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Template name", systemImage: "waveform")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(StudioColor.accent)
                            .accessibilityHidden(true)
                        TextField("Template name", text: $draft.preset.name)
                            .font(.title2.bold())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .studioCard()

                    Toggle("Reduce noise while recording", isOn: $reduceNoise)
                        .padding(16)
                        .studioCard()
                        .disabled(capture.isBusy)

                    if let index = selectedIndex, let clip = draft.recordingSlots[index].take {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Selected slot")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            selectedSettings(index, clip: clip)
                        }
                        .padding(16)
                        .studioCard()
                    }
                    if !draft.audio.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Additional audio")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            audioSettings
                        }
                        .padding(16)
                        .studioCard()
                    }
                }
                .padding(16)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .background { DisableScrollBounce() }
            }
            .background(StudioColor.background.ignoresSafeArea())
            .studioNavigation()
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                closeDragHandle
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    recordingTimeline
                    HStack(spacing: 4) {
                        recordButton
                        Button(role: .destructive, action: removeSelectedRecording) {
                            TemplateActionLabel("Delete", icon: "trash")
                        }
                        .accessibilityLabel("Delete selected slot")
                        .disabled(selectedIndex == nil || capture.isBusy)
                        TemplateActionBar {
                            templateActions
                        }
                        .disabled(capture.isBusy)
                    }
                }
                .background(StudioColor.surface)
            }
            .disabled(loading)
            .navigationTitle("Template editor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close template editor", systemImage: "xmark", action: requestClose)
                        .labelStyle(.iconOnly)
                        .disabled(loading || capture.isBusy)
                }
                .studioToolbarItem()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: saveTemplate)
                        .fontWeight(.semibold)
                        .disabled(loading || capture.isBusy || recordings.isEmpty)
                }
                .studioToolbarItem()
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
                let kind = importKind
                loading = true
                Task {
                    defer { loading = false }
                    do {
                        try await addAudio(from: result.get(), kind: kind)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            .sheet(item: $recordingRequest) { request in
                TemplateRecordingSheet(request: request) { url, duration in
                    try saveRecording(url, duration: duration, request: request)
                }
                .presentationDetents([.height(240), .large])
            }
            .alert("Close template editor?", isPresented: $confirmClose) {
                Button("Keep Editing", role: .cancel) {}
                Button("Discard and Close", role: .destructive) { dismiss() }
            } message: {
                Text("Any unsaved changes will be discarded.")
            }
            .projectError($errorMessage)
        }
        .presentationCornerRadius(0)
        .interactiveDismissDisabled()
        .onChange(of: holdingRecord) { _, holding in
            if holding {
                guard !capture.isBusy else { return }
                startedByHold = true
                startNewRecording()
            } else if startedByHold {
                startedByHold = false
                capture.finish()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                capture.cancel()
                stopPlayback()
            }
        }
        .onChange(of: capture.errorMessage) { _, message in
            if let message {
                errorMessage = message
                capture.errorMessage = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
            if event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                stopPlayback()
                capture.cancel()
            }
        }
        .onDisappear {
            stopPlayback()
            capture.cancel()
        }
    }

    private var recordingTimeline: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Voice timeline")
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            if recordings.isEmpty && !capture.isBusy {
                Text("Hold Record or import a voice clip to create the first video slot.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else {
                Text("\(recordings.count) video slots · \(Double(recordings.compactMap(\.take).reduce(0) { $0 + $1.durationMs }) / 1_000, format: .number.precision(.fractionLength(2))) s")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 5)
                RecordingTimeline(
                    clips: recordings, store: library.store, selected: selectedRecording,
                    liveCapture: capture.isBusy ? capture : nil,
                    playheadSlotID: playhead?.slotID ?? recordings.first?.id,
                    playheadProgress: playheadProgress, isPlaying: playbackTask != nil,
                    onSelect: selectRecording, onTrim: trim, onMove: moveRecording
                )
                .disabled(capture.isBusy)
                if let playbackNotice {
                    Text(playbackNotice)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func selectedSettings(_ index: Int, clip: TemplateAudioClip) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Slot name", text: $draft.recordingSlots[index].name)
                .textFieldStyle(.plain)
                .padding(10)
                .frame(minHeight: 44)
                .studioCard(fill: StudioColor.background)
            Text("In \(clip.sourceStartMs) ms · Out \(clip.sourceStartMs + clip.durationMs) ms")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if let take = Binding($draft.recordingSlots[index].take) {
                LabeledContent("Volume") {
                    Slider(value: take.volume).accessibilityLabel("Segment volume")
                }
            }
        }
    }

    private var audioSettings: some View {
        ForEach($draft.audio) { $clip in
            DisclosureGroup(clip.name) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Placement", selection: $clip.slotID) {
                        Text("Timeline").tag(nil as String?)
                        ForEach(draft.preset.slots) { slot in
                            Text(slot.name).tag(Optional(slot.id))
                        }
                    }
                    numberField("Start position (ms)", value: $clip.positionMs)
                    numberField("Source start (ms)", value: $clip.sourceStartMs)
                    numberField("Duration (ms)", value: $clip.durationMs)
                    LabeledContent("Volume") {
                        Slider(value: $clip.volume).accessibilityLabel("Volume")
                    }
                    Button("Remove audio", systemImage: "trash", role: .destructive) {
                        let id = clip.id
                        draft.audio.removeAll { $0.id == id }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var recordButton: some View {
        Image(systemName: capture.isRecording ? "stop.fill" : "mic.fill")
            .font(.headline)
            .foregroundStyle(capture.isRecording ? Color.white : Color.red)
            .frame(width: 44, height: 44)
            .background(StudioColor.recording)
            .overlay { Rectangle().strokeBorder(.red) }
        .frame(width: 56, height: 52)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($holdingRecord) { _, holding, _ in holding = true })
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(capture.isRecording ? "Stop recording" : "Record new slot")
        .accessibilityHint("Touch and hold to record")
        .accessibilityAction {
            if capture.isBusy { capture.finish() } else { startNewRecording() }
        }
    }

    private func startNewRecording() {
        guard !loading, !capture.isBusy, scenePhase == .active else { return }
        stopPlayback()
        let request = TemplateRecordingRequest(slot: TemplateRecordingSlot(name: "Slot \(recordings.count + 1)"))
        capture.begin(reduceNoise: reduceNoise) { url, duration in
            try saveRecording(url, duration: duration, request: request)
        }
    }

    private func removeSelectedRecording() {
        guard !capture.isBusy, let index = selectedIndex else { return }
        stopPlayback()
        let removed = draft.recordingSlots.remove(at: index)
        if playhead?.slotID == removed.id {
            playhead = nil
            reachedPlaybackEnd = false
        }
        selectedRecording = nil
        playbackNotice = nil
    }

    @ViewBuilder
    private var templateActions: some View {
        Button {
            beginImport(.recording)
        } label: {
            TemplateActionLabel("Import voice", icon: "waveform.badge.plus")
        }
        Button {
            if playbackTask == nil {
                playFromPlayhead()
            } else {
                stopPlayback()
            }
        } label: {
            TemplateActionLabel(
                playbackTask == nil ? "Play" : "Pause",
                icon: playbackTask == nil ? "play.fill" : "pause.fill"
            )
        }
        .accessibilityLabel(playbackTask == nil ? "Play from playhead" : "Pause playback")
        .disabled(recordings.isEmpty)
        if let index = selectedIndex {
            let slot = draft.recordingSlots[index]
            Button {
                stopPlayback()
                recordingRequest = TemplateRecordingRequest(slot: slot)
            } label: {
                TemplateActionLabel("Re-record", icon: "mic")
            }
            if let next = nextRecording(after: index) {
                Button {
                    Task { await merge(index, next) }
                } label: {
                    TemplateActionLabel("Merge next", icon: "link")
                }
            }
        }
        Menu {
            Button("Music") { beginImport(.music) }
            Button("Sound effect") { beginImport(.soundEffect) }
        } label: {
            TemplateActionLabel("Add audio", icon: "music.note")
        }
    }

    private var closeDragHandle: some View {
        Rectangle()
            .fill(StudioColor.muted)
            .frame(width: 32, height: 3)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(StudioColor.background)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 20).onEnded { gesture in
                let movement = gesture.translation
                if movement.height > 40, movement.height > abs(movement.width) {
                    requestClose()
                }
            })
            .accessibilityHidden(true)
    }

    private func requestClose() {
        guard !capture.isBusy, !loading else { return }
        confirmClose = true
    }

    private func saveTemplate() {
        do {
            var template = draft
            try template.applyRecordingTimeline()
            try library.saveTemplate(template)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func trim(_ id: UUID, leading: Bool, start: Int, end: Int, delta: Int) {
        guard let index = draft.recordingSlots.firstIndex(where: { $0.id == id }),
              var take = draft.recordingSlots[index].take else { return }
        selectRecording(id)
        let lower = leading ? min(max(0, start + delta), end - 1) : start
        let upper = leading ? end : max(start + 1, min(take.sourceDurationMs, end + delta))
        take.sourceStartMs = lower
        take.durationMs = upper - lower
        draft.recordingSlots[index].take = take
    }

    private func moveRecording(_ id: UUID, to destination: UUID) -> Bool {
        guard id != destination,
              let origin = draft.recordingSlots.firstIndex(where: { $0.id == id }),
              let target = draft.recordingSlots.firstIndex(where: { $0.id == destination }) else { return false }
        selectRecording(id)
        let recording = draft.recordingSlots.remove(at: origin)
        draft.recordingSlots.insert(recording, at: target)
        return true
    }

    private func nextRecording(after index: Int) -> Int? {
        draft.recordingSlots.indices.first { $0 > index && draft.recordingSlots[$0].take != nil }
    }

    private func merge(_ first: Int, _ second: Int) async {
        guard !loading, let left = draft.recordingSlots[first].take,
              let right = draft.recordingSlots[second].take else { return }
        loading = true
        defer { loading = false }
        stopPlayback()
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try await RecordingMerge.export([left, right], store: library.store, to: file)
            let sourceDuration = try await VideoRenderer().sourceDurationMs(at: file, mediaType: .audio)
            let reference = try library.store.copyTemplateMedia(from: file)
            let slot = draft.recordingSlots[first]
            draft.recordingSlots[first].take = TemplateAudioClip(
                id: slot.id, name: slot.name, kind: .recording, mediaReference: reference,
                sourceDurationMs: sourceDuration, sourceStartMs: 0,
                durationMs: min(sourceDuration, left.durationMs + right.durationMs),
                positionMs: 0, volume: 1
            )
            draft.recordingSlots.remove(at: second)
            selectRecording(slot.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func selectRecording(_ id: UUID) {
        stopPlayback()
        selectedRecording = id
        playhead = (id, 0)
        reachedPlaybackEnd = false
    }

    private func playFromPlayhead() {
        let slots = recordings
        guard !slots.isEmpty else { return }
        if reachedPlaybackEnd {
            playhead = nil
            reachedPlaybackEnd = false
        }
        let start = playhead
        let firstIndex = slots.firstIndex { $0.id == start?.slotID } ?? 0
        playbackNotice = nil
        playbackTask = Task {
            guard !Task.isCancelled else { return }
            var spans: [(id: UUID, offsetMs: Int, audio: RenderAudioClip)] = []
            var skipped: [String] = []
            var cursor = 0
            for slot in slots[firstIndex...] {
                guard let take = slot.take else { continue }
                guard let file = library.store.templateMediaURL(for: take.mediaReference),
                      let fileDuration = try? VoiceCapture.durationMs(at: file),
                      fileDuration >= 100 || file.pathExtension.lowercased() != "m4a" else {
                    skipped.append(slot.name)
                    continue
                }
                let duration = min(take.durationMs, fileDuration - take.sourceStartMs)
                guard duration > 0 else {
                    skipped.append(slot.name)
                    continue
                }
                let offset = slot.id == start?.slotID ? start?.offsetMs ?? 0 : 0
                guard offset < duration else { continue }
                let clip = RenderTrackClip(
                    source: file, startMs: cursor, durationMs: duration - offset,
                    sourceStartMs: take.sourceStartMs + offset
                )
                spans.append((slot.id, offset, RenderAudioClip(clip: clip, volume: Float(take.volume), isRecording: true)))
                cursor += clip.durationMs
            }

            if !skipped.isEmpty {
                playbackNotice = "Skipped unavailable recordings: \(skipped.joined(separator: ", "))."
            }
            guard !spans.isEmpty else {
                stopPlayback()
                return
            }

            do {
                let item = try await RecordingAudioMix.playerItem(for: spans.map(\.audio))
                try Task.checkCancellation()
                playbackSession = try VoiceAudioSession(capturing: false)
                let player = AVPlayer(playerItem: item)
                playback = player
                player.play()

                let clock = ContinuousClock()
                var lastProgress = clock.now
                var previousTime = -1
                var current = 0
                while !Task.isCancelled {
                    if item.status == .failed { throw item.error ?? ProjectError.invalidAudio }
                    let time = player.currentTime().seconds
                    if time.isFinite {
                        let elapsed = Int((time * 1_000).rounded())
                        if elapsed > previousTime { lastProgress = clock.now }
                        previousTime = elapsed
                        while current + 1 < spans.count, elapsed >= spans[current + 1].audio.clip.startMs {
                            current += 1
                        }
                        let span = spans[current]
                        let clip = span.audio.clip
                        if playhead?.slotID != span.id {
                            selectedRecording = span.id
                        }
                        let finished = elapsed >= cursor
                        let progress = finished ? clip.durationMs : max(0, elapsed - clip.startMs)
                        playhead = (span.id, span.offsetMs + progress)
                        if finished {
                            reachedPlaybackEnd = true
                            break
                        }
                    }
                    if clock.now - lastProgress > .seconds(3) { throw ProjectError.invalidAudio }
                    try await Task.sleep(for: .milliseconds(33))
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
            if !Task.isCancelled { stopPlayback() }
        }
    }

    private func stopPlayback() {
        playbackTask?.cancel()
        playbackTask = nil
        playback?.pause()
        playback = nil
        playbackSession?.restore()
        playbackSession = nil
    }

    private func saveRecording(_ url: URL, duration: Int, request: TemplateRecordingRequest) throws {
        let reference = try library.store.copyTemplateMedia(from: url)
        var slot = request.slot
        slot.take = TemplateAudioClip(
            id: slot.id, name: slot.name, kind: .recording,
            mediaReference: reference, sourceDurationMs: duration, sourceStartMs: 0,
            durationMs: duration, positionMs: 0, volume: slot.take?.volume ?? 1
        )
        if let index = draft.recordingSlots.firstIndex(where: { $0.id == slot.id }) {
            draft.recordingSlots[index] = slot
        } else {
            draft.recordingSlots.append(slot)
        }
        selectRecording(slot.id)
        playbackNotice = nil
    }

    private func numberField(_ title: String, value: Binding<Int>) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
        }
    }

    private func beginImport(_ kind: TemplateAudioClip.Kind) {
        stopPlayback()
        importKind = kind
        importing = true
    }

    private func addAudio(from url: URL, kind: TemplateAudioClip.Kind) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let duration = try await VideoRenderer().sourceDurationMs(at: url, mediaType: .audio)
        let reference = try library.store.copyTemplateMedia(from: url)
        let clip = TemplateAudioClip(
            id: UUID(), name: url.lastPathComponent, kind: kind,
            mediaReference: reference, sourceDurationMs: duration, sourceStartMs: 0,
            durationMs: duration, positionMs: 0, volume: 1
        )
        if kind == .recording {
            draft.recordingSlots.append(TemplateRecordingSlot(take: clip))
            selectRecording(clip.id)
        } else {
            draft.audio.append(clip)
        }
    }
}
