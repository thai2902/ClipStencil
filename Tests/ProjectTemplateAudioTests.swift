import Foundation

@main
struct ProjectTemplateAudioTests {
    static func main() throws {
        let settings = SlotSettings(trim: .start, crop: .fill, speed: 1, mute: true)
        let preset = VideoPreset(
            schemaVersion: 1, id: UUID().uuidString, name: "Test template", thumbnail: "film",
            canvas: Canvas(width: 1080, height: 1920, fps: 30),
            slots: [
                VideoSlot(id: "first", name: "First", durationMs: 1_000, defaultSettings: settings, allowedOverrides: []),
                VideoSlot(id: "second", name: "Second", durationMs: 2_000, defaultSettings: settings, allowedOverrides: [])
            ],
            exportSettings: ExportSettings(container: .mp4, videoCodec: .h264)
        )
        let music = TemplateAudioClip(
            id: UUID(), name: "Music", kind: .music, mediaReference: "music.m4a",
            sourceDurationMs: 3_000, sourceStartMs: 250, durationMs: 2_000, positionMs: 0,
            volume: 0.3
        )
        let voice = TemplateAudioClip(
            id: UUID(), name: "Voice", kind: .recording, mediaReference: "voice.m4a",
            sourceDurationMs: 2_000, sourceStartMs: 500, durationMs: 1_000, positionMs: 100,
            slotID: "second", volume: 0.8
        )
        let template = VideoTemplate(preset: preset, audio: [music, voice])
        let project = VideoProject(presetId: preset.id, templateSnapshot: template)
        precondition(project.assignments.isEmpty)
        verifyMix(project, preset: preset)

        let savedProject = try JSONEncoder().encode(project)
        try verifyMix(JSONDecoder().decode(VideoProject.self, from: savedProject), preset: preset)

        var standalone = VideoProject(presetId: preset.id)
        precondition(!standalone.hasPreviewAudio)
        precondition(standalone.templateAudio(in: preset).isEmpty)
        standalone.audio = TrackClip(mediaReference: "user.m4a", name: "Added audio", startMs: 0, sourceDurationMs: 1_000)
        precondition(standalone.hasPreviewAudio)
        precondition(standalone.templateAudio(in: preset).isEmpty)
        let unmuted = SlotSettings(trim: .start, crop: .fill, speed: 1, mute: false)
        precondition(RenderPurpose.preview.includesSourceAudio(for: settings))
        precondition(!RenderPurpose.export.includesSourceAudio(for: settings))
        precondition(RenderPurpose.preview.includesSourceAudio(for: unmuted))
        precondition(RenderPurpose.export.includesSourceAudio(for: unmuted))
        print("PASS: preview/export source audio, audio-only preview eligibility, and template music/voice placement")
    }

    private static func verifyMix(_ project: VideoProject, preset: VideoPreset) {
        precondition(project.hasPreviewAudio)
        let audio = project.templateAudio(in: preset)
        precondition(audio.map(\.clip.kind) == [.music, .recording])
        precondition(audio.map(\.startMs) == [0, 1_100])
        precondition(audio.map(\.clip.sourceStartMs) == [250, 500])
        precondition(audio.map(\.clip.durationMs) == [2_000, 1_000])
        precondition(audio.map(\.clip.volume) == [0.3, 0.8])
    }
}
