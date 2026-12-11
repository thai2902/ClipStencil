import AVFoundation
import UIKit

@MainActor
struct VideoRenderer {
    @MainActor
    struct Composition {
        let asset: AVMutableComposition
        let video: AVMutableVideoComposition
        let audioMix: AVAudioMix?

        func playerItem(showsVideo: Bool = true) -> AVPlayerItem {
            let item = AVPlayerItem(asset: asset)
            if showsVideo { item.videoComposition = video }
            item.audioMix = audioMix
            return item
        }

        func export(to url: URL, openingTitle: OpeningVideoTitle? = nil) async throws {
            if let openingTitle {
                addOpeningFrame(openingTitle)
            }
            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality),
                  session.supportedFileTypes.contains(.mp4) else {
                throw ProjectError.exportUnavailable
            }
            session.videoComposition = video
            session.audioMix = audioMix
            session.shouldOptimizeForNetworkUse = true
            try await session.export(to: url, as: .mp4)
        }

        private func addOpeningFrame(_ title: OpeningVideoTitle) {
            let frame = video.frameDuration
            asset.insertEmptyTimeRange(CMTimeRange(start: .zero, duration: frame))
            for instruction in video.instructions {
                guard let instruction = instruction as? AVMutableVideoCompositionInstruction else { continue }
                instruction.timeRange = CMTimeRange(
                    start: instruction.timeRange.start + frame, duration: instruction.timeRange.duration
                )
            }
            let opening = AVMutableVideoCompositionInstruction()
            opening.timeRange = CMTimeRange(start: .zero, duration: frame)
            opening.backgroundColor = UIColor.black.cgColor
            opening.layerInstructions = []
            video.instructions.insert(opening, at: 0)

            let size = video.renderSize
            let container = CALayer()
            container.frame = CGRect(origin: .zero, size: size)
            let image = CALayer()
            image.frame = container.bounds
            container.addSublayer(image)

            let label = CALayer()
            label.frame = container.bounds
            label.contents = titleImage(title, size: size)
            label.opacity = 0
            let visible = CAKeyframeAnimation(keyPath: "opacity")
            visible.values = [1, 1, 0, 0]
            visible.keyTimes = [0, 0.5, 0.5, 1]
            visible.calculationMode = .discrete
            visible.beginTime = AVCoreAnimationBeginTimeAtZero
            visible.duration = frame.seconds * 2
            visible.isRemovedOnCompletion = false
            visible.fillMode = .both
            label.add(visible, forKey: "opening")
            container.addSublayer(label)
            video.animationTool = AVVideoCompositionCoreAnimationTool(
                postProcessingAsVideoLayer: image, in: container
            )
        }

        private func titleImage(_ title: OpeningVideoTitle, size: CGSize) -> CGImage? {
            let scale = min(size.width, size.height)
            let width = size.width * 0.86
            let dateFont = UIFont.systemFont(ofSize: scale * 0.085, weight: .semibold)
            let projectFont = UIFont.systemFont(ofSize: scale * 0.10, weight: .bold)
            let projectLine = fitProjectLine(title.projectName, font: projectFont, width: width)
            let numberFont = UIFont.systemFont(ofSize: scale * 0.085, weight: .semibold)
            let gap = scale * 0.024
            let height = dateFont.lineHeight + projectLine.font.lineHeight + numberFont.lineHeight + 2 * gap
            let dateY = (size.height - height) / 2
            let projectY = dateY + dateFont.lineHeight + gap
            let numberY = projectY + projectLine.font.lineHeight + gap
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                drawCentered(title.date, font: dateFont, width: size.width, y: dateY)
                drawCentered(projectLine.text, font: projectLine.font, width: size.width, y: projectY)
                drawCentered(title.numberLabel, font: numberFont, width: size.width, y: numberY)
            }.cgImage
        }

        private func fitProjectLine(
            _ name: String, font: UIFont, width: CGFloat
        ) -> (text: String, font: UIFont) {
            let fullWidth = (name as NSString).size(withAttributes: [.font: font]).width
            if fullWidth <= width { return (name, font) }

            let fitted = font.withSize(max(font.pointSize * 0.6, font.pointSize * width / fullWidth * 0.99))
            let attributes: [NSAttributedString.Key: Any] = [.font: fitted]
            if (name as NSString).size(withAttributes: attributes).width <= width { return (name, fitted) }

            let characters = Array(name)
            var lower = 0
            var upper = characters.count
            while lower < upper {
                let count = (lower + upper + 1) / 2
                let candidate = String(characters.prefix(count)) + "…"
                if (candidate as NSString).size(withAttributes: attributes).width <= width {
                    lower = count
                } else {
                    upper = count - 1
                }
            }
            return (String(characters.prefix(lower)) + "…", fitted)
        }

        private func drawCentered(_ text: String, font: UIFont, width: CGFloat, y: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
            let line = text as NSString
            let x = (width - line.size(withAttributes: attributes).width) / 2
            line.draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
        }
    }

    private let timeScale: CMTimeScale = 60_000

    func sourceDurationMs(at url: URL, mediaType: AVMediaType = .video) async throws -> Int {
        let error: ProjectError = mediaType == .audio ? .invalidAudio : .invalidVideo
        guard let track = try await AVURLAsset(url: url).loadTracks(withMediaType: mediaType).first else {
            throw error
        }
        let range = try await track.load(.timeRange)
        let milliseconds = CMTimeConvertScale(range.duration, timescale: 1_000, method: .roundTowardZero)
        guard milliseconds.isNumeric, milliseconds.value > 0 else { throw error }
        return Int(milliseconds.value)
    }

    func compose(_ plan: RenderPlan) async throws -> Composition {
        let asset = AVMutableComposition()
        guard let videoTrack = asset.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw ProjectError.compositionFailed }

        let canvas = CGSize(width: plan.canvas.width, height: plan.canvas.height)
        var audioParameters: [AVAudioMixInputParameters] = try await RecordingAudioMix.insert(
            plan.audio.filter(\.isRecording), into: asset
        )
        for audio in plan.audio where !audio.isRecording {
            let (_, target) = try await insert(audio.clip, mediaType: .audio, into: asset)
            let parameters = AVMutableAudioMixInputParameters(track: target)
            parameters.setVolume(audio.volume, at: .zero)
            audioParameters.append(parameters)
        }
        let overlay = try await prepareOverlay(plan.overlay, canvas: canvas, in: asset)
        var cursor = CMTime.zero
        var previewAudioTrack: AVMutableCompositionTrack?
        var instructions: [AVMutableVideoCompositionInstruction] = []

        for segment in plan.segments {
            try Task.checkCancellation()
            guard let sourceURL = segment.source else {
                let emptyRange = CMTimeRange(start: cursor, duration: time(segment.outputDurationMs))
                videoTrack.insertEmptyTimeRange(emptyRange)
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = emptyRange
                instruction.backgroundColor = UIColor.black.cgColor
                instruction.layerInstructions = []
                instructions.append(instruction)
                cursor = cursor + emptyRange.duration
                continue
            }
            let source = AVURLAsset(url: sourceURL)
            let track = try await self.videoTrack(in: source)
            let (timeRange, size, orientation) = try await track.load(.timeRange, .naturalSize, .preferredTransform)
            let sourceStart = timeRange.start + time(segment.startMs)
            let outputDuration = time(segment.outputDurationMs)
            let sourceAudio = segment.mute ? nil : try await source.loadTracks(withMediaType: .audio).first
            let audioTimeRange = try await sourceAudio?.load(.timeRange)

            for slice in segment.playbackSlices {
                let sourceRange = CMTimeRange(start: sourceStart, duration: time(slice.sourceDurationMs))
                let destination = CMTimeRange(start: cursor + time(slice.outputOffsetMs),
                                              duration: time(slice.outputDurationMs))
                try videoTrack.insertTimeRange(sourceRange, of: track, at: destination.start)
                if sourceRange.duration != destination.duration {
                    videoTrack.scaleTimeRange(
                        CMTimeRange(start: destination.start, duration: sourceRange.duration),
                        toDuration: destination.duration
                    )
                }

                if plan.purpose == .preview, let sourceAudio, let audioTimeRange {
                    let audioRange = sourceRange.intersection(audioTimeRange)
                    if audioRange.isValid, audioRange.duration > .zero {
                        if previewAudioTrack == nil { previewAudioTrack = try addAudioTrack(to: asset) }
                        if let previewAudioTrack {
                            try insertPreviewAudio(audioRange, of: sourceAudio, into: previewAudioTrack,
                                                   matching: sourceRange, to: destination)
                        }
                    }
                }
            }

            if plan.purpose == .export, let sourceAudio, let audioTimeRange {
                let range = CMTimeRange(start: sourceStart, duration: time(segment.sourceDurationMs))
                let audioRange = range.intersection(audioTimeRange)
                if audioRange.isValid, audioRange.duration > .zero {
                    let target = try addAudioTrack(to: asset)
                    let audioStart = cursor + (audioRange.start - range.start)
                    try target.insertTimeRange(audioRange, of: sourceAudio, at: audioStart)
                    target.scaleTimeRange(
                        CMTimeRange(start: cursor, duration: range.duration), toDuration: outputDuration
                    )
                    audioParameters.append(sourceAudioParameters(for: target))
                }
            }

            let transform = try canvasTransform(size: size, orientation: orientation, canvas: canvas, crop: segment.crop)
            let end = cursor + outputDuration
            var boundaries = [cursor, end]
            if let overlay {
                boundaries += [overlay.range.start, overlay.range.end].filter { cursor < $0 && $0 < end }
                boundaries.sort()
            }
            for (start, stop) in zip(boundaries, boundaries.dropFirst()) {
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
                layer.setTransform(transform, at: start)
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = CMTimeRange(start: start, end: stop)
                instruction.layerInstructions = [layer]
                if let overlay, overlay.range.containsTime(start) {
                    instruction.layerInstructions.insert(overlay.layer, at: 0)
                }
                instructions.append(instruction)
            }
            cursor = cursor + outputDuration
        }

        let video = AVMutableVideoComposition()
        video.renderSize = canvas
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(plan.canvas.fps))
        video.instructions = instructions
        if let previewAudioTrack {
            audioParameters.append(sourceAudioParameters(for: previewAudioTrack))
        }
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = audioParameters
        return Composition(asset: asset, video: video, audioMix: audioParameters.isEmpty ? nil : audioMix)
    }

    private func insertPreviewAudio(
        _ audioRange: CMTimeRange,
        of sourceAudio: AVAssetTrack,
        into target: AVMutableCompositionTrack,
        matching videoRange: CMTimeRange,
        to destination: CMTimeRange
    ) throws {
        let start = CMTimeMapTimeFromRangeToRange(audioRange.start, fromRange: videoRange, toRange: destination)
        let end = CMTimeMapTimeFromRangeToRange(audioRange.end, fromRange: videoRange, toRange: destination)
        try target.insertTimeRange(audioRange, of: sourceAudio, at: start)
        let duration = end - start
        if duration != audioRange.duration {
            target.scaleTimeRange(CMTimeRange(start: start, duration: audioRange.duration), toDuration: duration)
        }
    }

    private func addAudioTrack(to asset: AVMutableComposition) throws -> AVMutableCompositionTrack {
        guard let track = asset.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw ProjectError.compositionFailed }
        return track
    }

    private func sourceAudioParameters(for track: AVMutableCompositionTrack) -> AVMutableAudioMixInputParameters {
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.setVolume(1, at: .zero)
        return parameters
    }

    private func insert(
        _ clip: RenderTrackClip, mediaType: AVMediaType, into asset: AVMutableComposition
    ) async throws -> (source: AVAssetTrack, target: AVMutableCompositionTrack) {
        let source = AVURLAsset(url: clip.source)
        guard let track = try await source.loadTracks(withMediaType: mediaType).first else {
            throw mediaType == .audio ? ProjectError.invalidAudio : ProjectError.invalidVideo
        }
        guard let target = asset.addMutableTrack(
            withMediaType: mediaType, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw ProjectError.compositionFailed }
        let range = try await track.load(.timeRange)
        let duration = time(clip.durationMs)
        let sourceOffset = time(clip.sourceStartMs)
        guard sourceOffset >= .zero, sourceOffset + duration <= range.duration else {
            throw ProjectError.compositionFailed
        }
        let clipRange = CMTimeRange(start: range.start + sourceOffset, duration: duration)
        try target.insertTimeRange(clipRange, of: track, at: time(clip.startMs))
        return (track, target)
    }

    private func prepareOverlay(
        _ clip: RenderTrackClip?, canvas: CGSize, in asset: AVMutableComposition
    ) async throws -> (layer: AVMutableVideoCompositionLayerInstruction, range: CMTimeRange)? {
        guard let clip else { return nil }
        let (source, target) = try await insert(clip, mediaType: .video, into: asset)
        let (size, orientation) = try await source.load(.naturalSize, .preferredTransform)
        let overlaySize = CGSize(width: canvas.width * 0.36, height: canvas.height * 0.27)
        let transform = try canvasTransform(size: size, orientation: orientation, canvas: overlaySize, crop: .fit)
            .concatenating(CGAffineTransform(
                translationX: canvas.width * 0.96 - overlaySize.width, y: canvas.height * 0.04
            ))
        let range = CMTimeRange(start: time(clip.startMs), duration: time(clip.durationMs))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: target)
        layer.setTransform(transform, at: range.start)
        return (layer, range)
    }

    private func videoTrack(in asset: AVURLAsset) async throws -> AVAssetTrack {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ProjectError.invalidVideo
        }
        return track
    }

    private func time(_ milliseconds: Int) -> CMTime {
        CMTime(value: Int64(milliseconds) * 60, timescale: timeScale)
    }

    private func canvasTransform(
        size: CGSize, orientation: CGAffineTransform, canvas: CGSize, crop: CropMode
    ) throws -> CGAffineTransform {
        let oriented = CGRect(origin: .zero, size: size).applying(orientation)
        guard oriented.width > 0, oriented.height > 0 else { throw ProjectError.invalidVideo }
        let xScale = canvas.width / oriented.width
        let yScale = canvas.height / oriented.height
        let scale = crop == .fill ? max(xScale, yScale) : min(xScale, yScale)
        let xOffset = (canvas.width - oriented.width * scale) / 2
        let yOffset = (canvas.height - oriented.height * scale) / 2
        return orientation
            .concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: xOffset, y: yOffset))
    }
}
