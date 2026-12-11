import AVFoundation

@MainActor
enum RecordingAudioMix {
    private struct Lane {
        let track: AVMutableCompositionTrack
        let parameters: AVMutableAudioMixInputParameters
        var endMs = 0
    }

    static func playerItem(for recordings: [RenderAudioClip]) async throws -> AVPlayerItem {
        let asset = AVMutableComposition()
        let mix = AVMutableAudioMix()
        mix.inputParameters = try await insert(recordings, into: asset)
        let item = AVPlayerItem(asset: asset)
        item.audioMix = mix
        return item
    }

    static func insert(
        _ recordings: [RenderAudioClip], into asset: AVMutableComposition
    ) async throws -> [AVMutableAudioMixInputParameters] {
        let recordings = recordings.sorted { $0.clip.startMs < $1.clip.startMs }
        let starts = Set(recordings.map(\.clip.startMs))
        let ends = Set(recordings.map { $0.clip.startMs + $0.clip.durationMs })
        var lanes: [Lane] = []
        for recording in recordings {
            try Task.checkCancellation()
            let clip = recording.clip
            let endMs = clip.startMs + clip.durationMs
            let joinsPrevious = ends.contains(clip.startMs)
            let joinsNext = starts.contains(endMs)
            let trim = VoiceEdges(clip: clip, checkHead: joinsPrevious, checkTail: joinsNext)
            let start = time(clip.startMs)
            let duration = time(clip.durationMs)
            let range = CMTimeRange(start: start, duration: duration)
            let audio = AVURLAsset(url: clip.source)
            guard let source = try await audio.loadTracks(withMediaType: .audio).first else {
                throw ProjectError.invalidAudio
            }
            let sourceRange = try await source.load(.timeRange)
            let requested = CMTimeRange(
                start: sourceRange.start + time(clip.sourceStartMs + trim.head),
                duration: time(clip.durationMs - trim.head - trim.tail)
            )
            guard requested.start >= sourceRange.start, requested.end <= sourceRange.end else {
                throw ProjectError.compositionFailed
            }

            let laneIndex = lanes.firstIndex { $0.endMs <= clip.startMs } ?? lanes.endIndex
            if laneIndex == lanes.endIndex {
                guard let track = asset.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
                ) else { throw ProjectError.compositionFailed }
                let parameters = AVMutableAudioMixInputParameters(track: track)
                parameters.audioTimePitchAlgorithm = .spectral
                lanes.append(Lane(track: track, parameters: parameters))
            }
            let lane = lanes[laneIndex]
            try lane.track.insertTimeRange(requested, of: source, at: start)
            if requested.duration != duration {
                lane.track.scaleTimeRange(CMTimeRange(start: start, duration: requested.duration), toDuration: duration)
            }
            applyGain(recording.volume, to: lane.parameters, over: range,
                      fadeIn: joinsPrevious, fadeOut: joinsNext)
            lanes[laneIndex].endMs = endMs
        }
        return lanes.map(\.parameters)
    }

    private static func applyGain(
        _ volume: Float, to parameters: AVMutableAudioMixInputParameters, over range: CMTimeRange,
        fadeIn: Bool, fadeOut: Bool
    ) {
        let fade = min(time(2), CMTimeMultiplyByRatio(range.duration, multiplier: 1, divisor: 2))
        if fadeIn {
            parameters.setVolumeRamp(fromStartVolume: 0, toEndVolume: volume,
                                     timeRange: CMTimeRange(start: range.start, duration: fade))
        } else {
            parameters.setVolume(volume, at: range.start)
        }
        if fadeOut {
            parameters.setVolumeRamp(fromStartVolume: volume, toEndVolume: 0,
                                     timeRange: CMTimeRange(start: range.end - fade, duration: fade))
        }
    }

    private static func time(_ milliseconds: Int) -> CMTime {
        CMTime(value: Int64(milliseconds), timescale: 1_000)
    }
}

private struct VoiceEdges {
    let head: Int
    let tail: Int

    init(clip: RenderTrackClip, checkHead: Bool, checkTail: Bool) {
        let budget = RecordingSeam.edgeBudgetMs(for: clip.durationMs)
        guard budget >= RecordingSeam.windowMs, checkHead || checkTail,
              let file = try? AVAudioFile(forReading: clip.source) else {
            head = 0
            tail = 0
            return
        }
        let rate = file.processingFormat.sampleRate
        let start = Int64(Double(clip.sourceStartMs) * rate / 1_000)
        let end = Int64(Double(clip.sourceStartMs + clip.durationMs) * rate / 1_000)
        let windowFrames = max(1, Int(rate * Double(RecordingSeam.windowMs) / 1_000))
        let windowCount = budget / RecordingSeam.windowMs + 1
        let frames = windowFrames * windowCount

        head = checkHead ? Self.readEdge(file, from: start, frames: frames, windowFrames: windowFrames,
                                        reversed: false, budget: budget) : 0
        tail = checkTail ? Self.readEdge(file, from: end - Int64(frames), frames: frames, windowFrames: windowFrames,
                                        reversed: true, budget: budget) : 0
    }

    private static func readEdge(
        _ file: AVAudioFile, from start: Int64, frames: Int, windowFrames: Int, reversed: Bool, budget: Int
    ) -> Int {
        guard start >= 0, start + Int64(frames) <= file.length,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames))
        else { return 0 }

        file.framePosition = start
        guard (try? file.read(into: buffer, frameCount: AVAudioFrameCount(frames))) != nil,
              Int(buffer.frameLength) == frames, let channels = buffer.floatChannelData else { return 0 }
        let peaks = stride(from: 0, to: frames, by: windowFrames).map { offset in
            var peak: Float = 0
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in offset..<(offset + windowFrames) {
                    let index = reversed ? frames - 1 - frame : frame
                    peak = max(peak, abs(channels[channel][index * buffer.stride]))
                }
            }
            return peak
        }
        return RecordingSeam.quietEdgeMs(peaks: peaks, budgetMs: budget)
    }
}
