import Foundation

@main
struct RecentTemplateTests {
    @MainActor
    static func main() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        let library = ProjectLibrary(store: store)
        let epoch = Date(timeIntervalSince1970: 1_700_000_000)

        func template(_ name: String) -> VideoTemplate {
            let slot = VideoSlot(
                id: "slot", name: "Slot", durationMs: 1_000,
                defaultSettings: SlotSettings(trim: .start, crop: .fill, speed: 1, mute: true),
                allowedOverrides: []
            )
            return VideoTemplate(preset: VideoPreset(
                schemaVersion: 1, id: UUID().uuidString, name: name, thumbnail: "film",
                canvas: Canvas(width: 1080, height: 1920, fps: 30), slots: [slot],
                exportSettings: ExportSettings(container: .mp4, videoCodec: .h264)
            ))
        }

        let legacy = template("Legacy")
        let folder = root.appending(path: "Templates", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacyURL = folder.appending(path: legacy.id + ".json")
        try JSONEncoder().encode(legacy).write(to: legacyURL)
        try FileManager.default.setAttributes([.creationDate: epoch], ofItemAtPath: legacyURL.path)
        let loadedLegacy = try store.loadTemplates().first!
        precondition(loadedLegacy.createdAt == epoch)
        try library.saveTemplate(loadedLegacy)

        for index in [5, 1, 4, 2, 3] {
            var item = template("Template \(index)")
            item.createdAt = epoch.addingTimeInterval(Double(index))
            try library.saveTemplate(item)
        }
        precondition(library.recentTemplates.map(\.preset.name) == (1...5).reversed().map { "Template \($0)" })
        precondition(library.templates.count == 6)

        var edited = loadedLegacy
        edited.preset.name = "Recently edited legacy"
        try library.saveTemplate(edited)
        precondition(library.recentTemplates.allSatisfy { $0.id != legacy.id })

        let new = template("Just added")
        try library.saveTemplate(new)
        precondition(library.recentTemplates.first?.id == new.id)
        precondition(library.recentTemplates.count == 5)
        let reloaded = try store.loadTemplates()
        precondition(reloaded.map(\.id) == library.templates.map(\.id))
        precondition(reloaded.last?.createdAt == epoch)
        precondition(reloaded.first?.createdAt != nil)
        print("PASS: five most recently added templates, legacy file dates, and persistence across edits")
    }
}
