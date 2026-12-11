import AVFoundation

final class VoiceCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let noiseReductionPreference = "reduceRecordingNoise"

    private static let sessionQueue = DispatchQueue(label: "ClipStencil.microphone.session")
    private let sampleQueue = DispatchQueue(label: "ClipStencil.microphone.samples")
    private let session = AVCaptureSession()
    private let url: URL
    private let reduceNoise: Bool
    private var noiseReduction: GentleNoiseReduction?
    private var audioSession: VoiceAudioSession?
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var stopped = false
    private var seconds = 0.0
    private var level: Float = 0
    private var failure: Error?
    private var maximumPeak: Float = 0
    private var sourceHasData = false

    init(url: URL, reduceNoise: Bool = false) throws {
        self.url = url
        self.reduceNoise = reduceNoise
        super.init()
        Self.sessionQueue.async { self.start() }
    }

    // Capture owns its audio session. Starting and stopping must be serialized, including
    // session restoration, so a previous take cannot deactivate the next take's microphone.
    private func start() {
        lock.lock()
        let shouldStart = !stopped
        lock.unlock()
        guard shouldStart else { return }
        do {
            audioSession = try VoiceAudioSession(capturing: true)
            guard let microphone = AVCaptureDevice.default(for: .audio) else {
                throw VoiceCaptureError.noInput
            }
            let input = try AVCaptureDeviceInput(device: microphone)
            let output = AVCaptureAudioDataOutput()
            session.automaticallyConfiguresApplicationAudioSession = false
            guard session.canAddInput(input) else { throw VoiceCaptureError.noInput }
            session.addInput(input)
            guard session.canAddOutput(output) else { throw VoiceCaptureError.noSamples }
            session.addOutput(output)
            output.setSampleBufferDelegate(self, queue: sampleQueue)
            session.startRunning()
        } catch {
            lock.lock()
            failure = error
            lock.unlock()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        lock.lock()
        defer { lock.unlock() }
        let count = CMSampleBufferGetNumSamples(sampleBuffer)
        guard !stopped, failure == nil, count > 0 else { return }

        do {
            guard let description = CMSampleBufferGetFormatDescription(sampleBuffer) else {
                throw VoiceCaptureError.noSamples
            }
            let format = AVAudioFormat(cmAudioFormatDescription: description)
            #if DEBUG
            if let block = CMSampleBufferGetDataBuffer(sampleBuffer), !sourceHasData,
               CMBlockBufferGetDataLength(block) > 0 {
                var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
                let status = bytes.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
                }
                sourceHasData = status == noErr && bytes.contains { $0 != 0 }
            }
            if file == nil { print("VoiceCapture format: \(format), connection power=\(connection.audioChannels.map(\.averagePowerLevel))") }
            #endif
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
                throw VoiceCaptureError.noSamples
            }
            buffer.frameLength = AVAudioFrameCount(count)
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sampleBuffer, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList
            )
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }

            if reduceNoise {
                if noiseReduction?.sampleRate != format.sampleRate {
                    noiseReduction = GentleNoiseReduction(sampleRate: format.sampleRate)
                }
                noiseReduction?.apply(to: buffer)
            }
            try write(buffer)
        } catch {
            failure = error
        }
    }

    // The caller holds the sample lock while updating both the file and the meter.
    private func write(_ buffer: AVAudioPCMBuffer) throws {
        let format = buffer.format
        if file == nil {
            var settings = format.settings
            settings[AVLinearPCMIsNonInterleaved] = false
            file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        }
        try file?.write(from: buffer)
        seconds += Double(buffer.frameLength) / format.sampleRate
        let peak = Self.peak(in: buffer)
        maximumPeak = max(maximumPeak, peak)
        sourceHasData = sourceHasData || peak > 0
        level = min(1, sqrt(peak))
    }

    func progress() -> (seconds: Double, level: Float, error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        return (seconds, level, failure)
    }

    func stop() {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        file = nil
        #if DEBUG
        print("VoiceCapture PCM: seconds=\(seconds), peak=\(maximumPeak), sourceNonzero=\(sourceHasData)")
        #endif
        lock.unlock()
        Self.sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.audioSession?.restore()
            self.audioSession = nil
        }
    }

    func finish() async {
        stop()
        await withCheckedContinuation { continuation in
            Self.sessionQueue.async { continuation.resume() }
        }
    }

    nonisolated private static func peak(in buffer: AVAudioPCMBuffer) -> Float {
        var peak: Float = 0
        for channel in 0..<Int(buffer.format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) {
                let index = frame * buffer.stride
                let value: Float
                if let data = buffer.floatChannelData {
                    value = data[channel][index]
                } else if let data = buffer.int16ChannelData {
                    value = Float(data[channel][index]) / 32_768
                } else if let data = buffer.int32ChannelData {
                    value = Float(data[channel][index]) / 2_147_483_648
                } else { continue }
                if value.isFinite { peak = max(peak, abs(value)) }
            }
        }
        return peak
    }

    nonisolated static func durationMs(at url: URL) throws -> Int {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, file.fileFormat.sampleRate > 0 else {
            throw VoiceCaptureError.noSamples
        }
        return Int(Double(file.length) * 1_000 / file.fileFormat.sampleRate)
    }

    nonisolated static func validateAudio(at url: URL) async throws {
        let check = Task.detached(priority: .utility) {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8_192) else {
                throw VoiceCaptureError.noSamples
            }
            while file.framePosition < file.length {
                try Task.checkCancellation()
                try file.read(into: buffer)
                guard buffer.frameLength > 0 else { throw VoiceCaptureError.noSamples }
                // AVAudioFile fills the buffer during read. Inspect its channels afterwards.
                guard let channels = buffer.floatChannelData else { throw VoiceCaptureError.noSamples }
                for channel in 0..<Int(buffer.format.channelCount) {
                    for frame in 0..<Int(buffer.frameLength) {
                        guard channels[channel][frame * buffer.stride].isFinite else {
                            throw VoiceCaptureError.noSamples
                        }
                    }
                }
            }
        }
        try await withTaskCancellationHandler {
            try await check.value
        } onCancel: {
            check.cancel()
        }
    }
}

enum VoiceCaptureError: LocalizedError {
    case noInput
    case inputMuted
    case noSamples
    case noOutput
    case outputMuted
    case incompleteTake

    var errorDescription: String? {
        switch self {
        case .noInput: "No microphone is available. Check your iPhone or connected audio device."
        case .inputMuted: "The microphone is muted. Unmute it before recording."
        case .noSamples: "No usable microphone audio was captured. Please try recording again."
        case .noOutput: "No audio output is available. Check the iPhone speaker or headphones."
        case .outputMuted: "Turn up the iPhone media volume and try listening again."
        case .incompleteTake: "This saved recording has no usable audio. Re-record this segment."
        }
    }
}

