import Foundation

@main
struct ProjectDeletionTests {
    static func main() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ProjectStore(root: root.appending(path: "Library"))
        let source = root.appending(path: "fixture.m4a")
        try Data([1, 2, 3]).write(to: source)

        let recording = try store.copyTemplateMedia(from: source)
        let slot = VideoSlot(
            id: "first", name: "First clip", durationMs: 2_000,
            defaultSettings: SlotSettings(trim: .start, crop: .fill, speed: 1, mute: true),
            allowedOverrides: []
        )
        let preset = VideoPreset(
            schemaVersion: 1, id: UUID().uuidString, name: "Test template", thumbnail: "film",
            canvas: Canvas(width: 1080, height: 1920, fps: 30), slots: [slot],
            exportSettings: ExportSettings(container: .mp4, videoCodec: .h264)
        )
        let clip = TemplateAudioClip(
            id: UUID(), name: "Voice", kind: .recording, mediaReference: recording,
            sourceDurationMs: 2_000, sourceStartMs: 0, durationMs: 2_000, positionMs: 0,
            slotID: slot.id, volume: 1
        )
        let template = VideoTemplate(preset: preset, audio: [clip])
        let templateWithSharedMedia = VideoTemplate(
            preset: VideoPreset(
                schemaVersion: 1, id: UUID().uuidString, name: "Other template", thumbnail: preset.thumbnail,
                canvas: preset.canvas, slots: preset.slots, exportSettings: preset.exportSettings
            ),
            audio: [clip]
        )
        try store.saveTemplate(template)
        try store.saveTemplate(templateWithSharedMedia)

        let sharedVideo = try store.adoptMedia(at: source)
        let projectOnlyAudio = root.appending(path: "only-in-first.m4a")
        try Data([4, 5, 6]).write(to: projectOnlyAudio)
        let privateMedia = try store.adoptMedia(at: projectOnlyAudio)

        var first = VideoProject(presetId: preset.id, templateSnapshot: template)
        var second = VideoProject(presetId: preset.id, templateSnapshot: template)
        for reference in [sharedVideo, privateMedia] {
            precondition(store.mediaURL(for: reference) != nil)
        }
        first.assign(ClipAssignment(slotId: slot.id, mediaReference: sharedVideo))
        second.assign(ClipAssignment(slotId: slot.id, mediaReference: sharedVideo))
        first.audio = TrackClip(mediaReference: privateMedia, name: "Private audio", startMs: 0, sourceDurationMs: 2_000)
        try store.save(first)
        try store.save(second)

        try store.deleteTemplate(template)
        let remainingTemplates = try store.loadTemplates()
        precondition(remainingTemplates.map(\.id) == [templateWithSharedMedia.id])
        precondition(store.templateMediaURL(for: recording) != nil)
        let savedProjects = try store.loadProjects()
        precondition(savedProjects.count == 2 && savedProjects.allSatisfy { $0.templateSnapshot?.id == template.id })

        try store.deleteTemplate(templateWithSharedMedia)
        precondition(store.templateMediaURL(for: recording) != nil)

        try store.deleteProject(first)
        let remainingProjects = try store.loadProjects()
        precondition(remainingProjects.map(\.id) == [second.id])
        precondition(store.mediaURL(for: privateMedia) == nil)
        precondition(store.mediaURL(for: sharedVideo) != nil)
        precondition(store.templateMediaURL(for: recording) != nil)

        try store.deleteProject(second)
        try store.deleteProject(second)
        try store.deleteTemplate(template)
        let finalProjects = try store.loadProjects()
        let finalTemplates = try store.loadTemplates()
        precondition(finalProjects.isEmpty && finalTemplates.isEmpty)
        precondition(store.mediaURL(for: sharedVideo) == nil)
        precondition(store.templateMediaURL(for: recording) == nil)
        print("PASS: persistent project and template deletion, shared media, and safe retries")
    }
}
