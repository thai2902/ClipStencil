import Foundation

@MainActor
struct RenderCoordinator {
    let store: ProjectStore
    let renderer = VideoRenderer()

    func prepare(
        project: VideoProject,
        preset: VideoPreset,
        purpose: RenderPurpose = .export
    ) async throws -> VideoRenderer.Composition {
        var segments: [RenderSegment] = []
        for slot in preset.slots {
            guard let assignment = project.assignment(for: slot.id) else {
                segments.append(RenderSegment(
                    source: nil, startMs: 0, sourceDurationMs: 0,
                    outputDurationMs: slot.durationMs, crop: slot.defaultSettings.crop, mute: true
                ))
                continue
            }
            guard let url = store.mediaURL(for: assignment.mediaReference) else {
                throw ProjectError.unavailableClip(slot.name)
            }
            let availableMs = try await renderer.sourceDurationMs(at: url)
            let duration = min(availableMs, requiredDuration(for: slot))
            let settings = slot.defaultSettings
            let trim = slot.allowedOverrides.contains(.trim) ? assignment.settingsOverrides.trim : nil
            let crop = slot.allowedOverrides.contains(.crop) ? assignment.settingsOverrides.crop : nil
            segments.append(RenderSegment(
                source: url,
                startMs: (trim ?? settings.trim).offset(in: availableMs - duration),
                sourceDurationMs: duration,
                outputDurationMs: slot.durationMs,
                crop: crop ?? settings.crop,
                mute: !purpose.includesSourceAudio(for: settings)
            ))
        }
        let template = project.templateSnapshot
        var audio = try project.templateAudio(in: preset).map { placement -> RenderAudioClip in
            let clip = placement.clip
            guard let source = store.templateMediaURL(for: clip.mediaReference) else {
                throw TemplateError.unavailableMedia(clip.name)
            }
            guard let start = placement.startMs,
                  start < preset.durationMs, clip.durationMs > 0,
                  clip.durationMs <= preset.durationMs - start,
                  clip.sourceStartMs >= 0, clip.sourceStartMs < clip.sourceDurationMs,
                  clip.durationMs <= clip.sourceDurationMs - clip.sourceStartMs,
                  (0...1).contains(clip.volume) else {
                throw TemplateError.invalidTemplate
            }
            return RenderAudioClip(clip: RenderTrackClip(
                source: source, startMs: start, durationMs: clip.durationMs,
                sourceStartMs: clip.sourceStartMs
            ), volume: Float(clip.volume), isRecording: clip.kind == .recording)
        }
        if let projectAudio = try resolve(project.audio, durationMs: preset.durationMs) {
            audio.append(RenderAudioClip(clip: projectAudio, volume: 1))
        }
        let overlay: RenderTrackClip?
        if let projectOverlay = project.overlay {
            overlay = try resolve(projectOverlay, durationMs: preset.durationMs)
        } else {
            overlay = try resolve(template?.overlay, durationMs: preset.durationMs, templateMedia: true)
        }
        return try await renderer.compose(RenderPlan(
            segments: segments, canvas: preset.canvas, outputSettings: preset.exportSettings,
            audio: audio, overlay: overlay, purpose: purpose
        ))
    }

    private func resolve(_ clip: TrackClip?, durationMs: Int, templateMedia: Bool = false) throws -> RenderTrackClip? {
        guard let clip else { return nil }
        let source = templateMedia
            ? store.templateMediaURL(for: clip.mediaReference) : store.mediaURL(for: clip.mediaReference)
        guard let source else { throw TemplateError.unavailableMedia(clip.name) }
        guard clip.startMs >= 0, clip.startMs < durationMs, clip.sourceDurationMs > 0 else {
            throw ProjectError.compositionFailed
        }
        return RenderTrackClip(source: source, startMs: clip.startMs, durationMs: clip.duration(in: durationMs))
    }

    @discardableResult
    func requiredDuration(for slot: VideoSlot) -> Int {
        Int((Double(slot.durationMs) * slot.defaultSettings.speed).rounded(.up))
    }
}
