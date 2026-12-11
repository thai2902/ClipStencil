import AVFoundation

enum RecordingMerge {
    @MainActor
    static func export(_ clips: [TemplateAudioClip], store: ProjectStore, to output: URL) async throws {
        let inputs = try clips.map { clip in
            guard let url = store.templateMediaURL(for: clip.mediaReference) else {
                throw TemplateError.unavailableMedia(clip.name)
            }
            return (clip, url)
        }
        try await Task.detached(priority: .userInitiated) {
            guard let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false
            ) else { throw ProjectError.invalidAudio }
            var fileSettings = format.settings
            fileSettings[AVLinearPCMIsNonInterleaved] = false
            let destination = try AVAudioFile(forWriting: output, settings: fileSettings,
                                              commonFormat: .pcmFormatFloat32, interleaved: false)
            for (clip, url) in inputs {
                try append(clip, from: url, to: destination, format: format)
            }
        }.value
    }

    private static func append(_ clip: TemplateAudioClip, from url: URL, to destination: AVAudioFile,
                               format: AVAudioFormat) throws {
        let source = try AVAudioFile(forReading: url)
        let inputFormat = source.processingFormat
        let firstFrame = AVAudioFramePosition(Double(clip.sourceStartMs) * inputFormat.sampleRate / 1_000)
        let inputFrames = AVAudioFramePosition(Double(clip.durationMs) * inputFormat.sampleRate / 1_000)
        guard firstFrame >= 0, inputFrames > 0, firstFrame + inputFrames <= source.length,
              let converter = AVAudioConverter(from: inputFormat, to: format),
              let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: 4096),
              let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096),
              let channels = converted.floatChannelData else { throw ProjectError.invalidAudio }

        source.framePosition = firstFrame
        var remainingInput = inputFrames
        var remainingOutput = AVAudioFramePosition(clip.durationMs) * 48
        while remainingOutput > 0 {
            var conversionError: NSError?
            var readError: Error?
            let status = converter.convert(to: converted, error: &conversionError) { packets, status in
                guard remainingInput > 0 else {
                    status.pointee = .endOfStream
                    return nil
                }
                do {
                    let frames = AVAudioFrameCount(min(remainingInput, Int64(min(packets, input.frameCapacity))))
                    try source.read(into: input, frameCount: frames)
                    guard input.frameLength > 0 else { throw ProjectError.invalidAudio }
                    remainingInput -= Int64(input.frameLength)
                    status.pointee = .haveData
                    return input
                } catch {
                    readError = error
                    status.pointee = .endOfStream
                    return nil
                }
            }
            if let readError { throw readError }
            if status == .error { throw conversionError ?? ProjectError.invalidAudio }

            let frames = min(Int64(converted.frameLength), remainingOutput)
            if frames > 0 {
                converted.frameLength = AVAudioFrameCount(frames)
                for channel in 0..<Int(format.channelCount) {
                    for index in 0..<Int(frames) { channels[channel][index] *= Float(clip.volume) }
                }
                try destination.write(from: converted)
                remainingOutput -= frames
            } else if status == .endOfStream {
                // Resampling may round the decoded range by a few samples.
                let padding = min(remainingOutput, Int64(converted.frameCapacity))
                guard padding < 48 else { throw ProjectError.invalidAudio }
                converted.frameLength = AVAudioFrameCount(padding)
                for channel in 0..<Int(format.channelCount) {
                    for index in 0..<Int(padding) { channels[channel][index] = 0 }
                }
                try destination.write(from: converted)
                remainingOutput -= padding
            } else if status != .inputRanDry {
                throw ProjectError.invalidAudio
            }
        }
    }
}
