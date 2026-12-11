import AVFoundation
import SwiftUI

struct TemplateRecordingRequest: Identifiable {
    let slot: TemplateRecordingSlot

    var id: UUID { slot.id }
}

struct TemplateRecordingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(VoiceCapture.noiseReductionPreference) private var reduceNoise = false
    let request: TemplateRecordingRequest
    let onSave: (URL, Int) throws -> Void

    @State private var recorder: VoiceCapture?
    @State private var player: AVAudioPlayer?
    @State private var file: URL?
    @State private var durationMs = 0
    @State private var elapsed = 0.0
    @State private var levels: [Float] = []
    @State private var requesting = false
    @State private var audioSession: VoiceAudioSession?
    @State private var errorMessage: String?

    private let maximumDurationMs = 600_000
    private let minimumDurationMs = 100

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if requesting {
                    ProgressView()
                        .frame(height: 32)
                        .accessibilityLabel("Preparing recording")
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Toggle("Reduce noise while recording", isOn: $reduceNoise)
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .disabled(requesting || recorder != nil)
                    waveform
                    TemplateActionBar {
                        recordingActions
                    }
                }
            }
            .background(StudioColor.background.ignoresSafeArea())
            .studioNavigation()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .disabled(requesting)
                }
                .studioToolbarItem()
            }
            .projectError($errorMessage)
        }
        .presentationCornerRadius(0)
        .interactiveDismissDisabled(requesting || recorder != nil)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { interrupt() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
            if event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                interrupt()
            }
        }
        .task(id: recorder != nil) {
            guard let active = recorder else { return }
            let clock = ContinuousClock()
            var lastProgress = clock.now
            var previousElapsed = 0.0
            while !Task.isCancelled {
                let progress = active.progress()
                if let error = progress.error {
                    clearTake()
                    errorMessage = error.localizedDescription
                    return
                }
                elapsed = progress.seconds
                if elapsed > previousElapsed {
                    previousElapsed = elapsed
                    lastProgress = clock.now
                } else if lastProgress.duration(to: clock.now) >= .seconds(3) {
                    clearTake()
                    errorMessage = VoiceCaptureError.noSamples.localizedDescription
                    return
                }
                if levels.count == 48 { levels.removeFirst() }
                levels.append(progress.level)
                if elapsed * 1_000 >= Double(maximumDurationMs) { break }
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            if recorder === active { finish() }
        }
        .task(id: player != nil) {
            guard let active = player else { return }
            while active.isPlaying {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            if player === active { stopPlayback() }
        }
        .onDisappear(perform: clearTake)
    }

    private var waveform: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(request.slot.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(durationMs > 0 ? Double(durationMs) / 1_000 : elapsed, format: .number.precision(.fractionLength(2))) s")
                    .font(.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(recorder == nil ? Color.primary : .red)
            }
            SwiftUI.Canvas { context, size in
                var path = Path()
                for index in 0..<48 {
                    let value = index < levels.count ? levels[index] : 0
                    let height = max(2, CGFloat(value) * size.height)
                    let x = (CGFloat(index) + 0.5) * size.width / 48
                    path.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                    path.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                }
                context.stroke(path, with: .color(recorder == nil ? .accentColor : .red),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            .frame(height: 44)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(StudioColor.raised)
    }

    @ViewBuilder
    private var recordingActions: some View {
        if recorder != nil {
            Button(action: finish) {
                TemplateActionLabel("Stop recording", icon: "stop.fill")
            }
            .tint(.red)
        } else {
            if durationMs > 0 {
                Button(action: saveTake) {
                    TemplateActionLabel("Use take", icon: "checkmark")
                }
            }
            if player != nil {
                Button(action: stopPlayback) {
                    TemplateActionLabel("Stop playback", icon: "stop.fill")
                }
            } else if durationMs > 0 {
                Button(action: listen) {
                    TemplateActionLabel("Listen", icon: "play.fill")
                }
            }
            Button(action: begin) {
                TemplateActionLabel(durationMs > 0 ? "Re-record" : "Record", icon: "mic.fill")
            }
            .tint(.red)
            .disabled(requesting)
        }
    }

    private func saveTake() {
        guard let file, durationMs > 0 else { return }
        do {
            try onSave(file, durationMs)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func begin() {
        requesting = true
        Task {
            defer { requesting = false }
            guard await AVAudioApplication.requestRecordPermission() else {
                errorMessage = "Allow microphone access in Settings to record a voice track."
                return
            }
            guard scenePhase == .active else { return }
            clearTake()
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("wav")
            file = url
            do {
                recorder = try VoiceCapture(url: url, reduceNoise: reduceNoise)
            } catch {
                clearTake()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func finish() {
        guard let recorder, let file else { return }
        recorder.stop()
        self.recorder = nil
        requesting = true
        Task {
            defer { requesting = false }
            do {
                await recorder.finish()
                if let error = recorder.progress().error { throw error }
                let sourceDuration = try VoiceCapture.durationMs(at: file)
                guard self.file == file else { return }
                guard sourceDuration >= minimumDurationMs else {
                    clearTake()
                    errorMessage = "The microphone captured less than 0.1 seconds. Please try recording again."
                    return
                }
                try await VoiceCapture.validateAudio(at: file)
                guard self.file == file else { return }
                durationMs = min(sourceDuration, maximumDurationMs)
            } catch {
                clearTake()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func listen() {
        guard let file else { return }
        do {
            audioSession = try VoiceAudioSession(capturing: false)
            let take = try AVAudioPlayer(contentsOf: file)
            guard take.play() else { throw ProjectError.invalidAudio }
            player = take
        } catch {
            releaseSession()
            errorMessage = error.localizedDescription
        }
    }

    private func interrupt() {
        if recorder != nil {
            clearTake()
            errorMessage = "Recording was interrupted. Start a new take when ready."
        } else if player != nil {
            stopPlayback()
        }
    }

    private func stopPlayback() {
        player?.stop()
        player = nil
        releaseSession()
    }

    private func clearTake() {
        recorder?.stop()
        recorder = nil
        stopPlayback()
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        durationMs = 0
        elapsed = 0
        levels = []
    }

    private func releaseSession() {
        audioSession?.restore()
        audioSession = nil
    }
}
