import AVFoundation
import Observation

@MainActor
@Observable
final class TimelineVoiceCapture {
    private(set) var isBusy = false
    private(set) var isRecording = false
    private(set) var elapsed = 0.0
    private(set) var levels: [Float] = []
    var errorMessage: String?

    private var recorder: VoiceCapture?
    private var work: Task<Void, Never>?
    private var awaitingPermission = false

    func begin(reduceNoise: Bool, onSave: @escaping (URL, Int) throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        awaitingPermission = true
        elapsed = 0
        levels = []
        work = Task {
            await captureTake(reduceNoise: reduceNoise, onSave: onSave)
            awaitingPermission = false
            await releaseCapture()
            isBusy = false
            work = nil
        }
    }

    private func captureTake(reduceNoise: Bool, onSave: @escaping (URL, Int) throws -> Void) async {
        let allowed = await AVAudioApplication.requestRecordPermission()
        awaitingPermission = false
        guard !Task.isCancelled, isBusy else { return }
        guard allowed else {
            errorMessage = "Allow microphone access in Settings to record a voice track."
            return
        }

        let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let active = try VoiceCapture(url: url, reduceNoise: reduceNoise)
            recorder = active
            isRecording = true
            let clock = ContinuousClock()
            var lastProgress = clock.now
            while isRecording, !Task.isCancelled {
                let progress = active.progress()
                if let error = progress.error { throw error }
                if progress.seconds > elapsed { lastProgress = clock.now }
                if lastProgress.duration(to: clock.now) >= .seconds(3) {
                    throw VoiceCaptureError.noSamples
                }
                elapsed = progress.seconds
                if levels.count == 32 { levels.removeFirst() }
                levels.append(progress.level)
                if elapsed >= 600 { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            await active.finish()
            if let error = active.progress().error { throw error }
            let duration = try VoiceCapture.durationMs(at: url)
            guard !Task.isCancelled, duration >= 100 else { return }
            try await VoiceCapture.validateAudio(at: url)
            try Task.checkCancellation()
            try onSave(url, min(duration, 600_000))
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
        await releaseCapture()
    }

    func finish() {
        if isRecording {
            recorder?.stop()
            isRecording = false
        } else if awaitingPermission {
            work?.cancel()
        }
    }

    func cancel() {
        work?.cancel()
        recorder?.stop()
        isRecording = false
    }

    private func releaseCapture() async {
        if let recorder { await recorder.finish() }
        recorder = nil
        isRecording = false
    }
}
