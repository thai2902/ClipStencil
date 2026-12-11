import Foundation

struct ProjectStore {
    private let root: URL
    private let files = FileManager.default

    init(root: URL = URL.applicationSupportDirectory.appending(path: "ClipStencil", directoryHint: .isDirectory)) {
        self.root = root
    }

    private var templateDirectory: URL { root.appending(path: "Templates", directoryHint: .isDirectory) }
    private var templateMediaDirectory: URL { root.appending(path: "TemplateMedia", directoryHint: .isDirectory) }

    var bulkExportJournal: BulkExportJournal {
        BulkExportJournal(url: root.appending(path: "BulkExportHistory.json"))
    }

    var mediaDirectory: URL { root.appending(path: "Media", directoryHint: .isDirectory) }
    private var projectDirectory: URL { root.appending(path: "Projects", directoryHint: .isDirectory) }

    func loadPresets() throws -> [VideoPreset] {
        guard let url = Bundle.main.url(forResource: "presets", withExtension: "json") else {
            throw ProjectError.missingPresetCatalog
        }
        let presets = try JSONDecoder().decode([VideoPreset].self, from: Data(contentsOf: url))
        guard !presets.isEmpty, Set(presets.map(\.id)).count == presets.count,
              presets.allSatisfy({ preset in
                  preset.schemaVersion == 1 && preset.canvas.width > 0 && preset.canvas.height > 0 &&
                  preset.canvas.fps > 0 && !preset.slots.isEmpty &&
                  Set(preset.slots.map(\.id)).count == preset.slots.count &&
                  preset.slots.allSatisfy {
                      $0.durationMs > 0 && $0.defaultSettings.speed.isFinite &&
                      (0.25...4).contains($0.defaultSettings.speed)
                  }
              })
        else { throw ProjectError.invalidPresetCatalog }
        return presets
    }

    func loadTemplates() throws -> [VideoTemplate] {
        try files.createDirectory(at: templateDirectory, withIntermediateDirectories: true)
        return try files.contentsOfDirectory(at: templateDirectory, includingPropertiesForKeys: [.creationDateKey])
            .filter { $0.pathExtension == "json" }
            .map { url in
                var template = try JSONDecoder().decode(VideoTemplate.self, from: Data(contentsOf: url))
                try validate(template)
                // Templates saved before creation dates were recorded use the file's creation date.
                if template.createdAt == nil {
                    template.createdAt = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
                }
                return template
            }
            .sorted(by: VideoTemplate.newestFirst)
    }

    @discardableResult
    func saveTemplate(_ template: VideoTemplate) throws -> VideoTemplate {
        try validate(template)
        for clip in template.renderedAudio where templateMediaURL(for: clip.mediaReference) == nil {
            throw TemplateError.unavailableMedia(clip.name)
        }
        if let overlay = template.overlay, templateMediaURL(for: overlay.mediaReference) == nil {
            throw TemplateError.unavailableMedia(overlay.name)
        }
        guard let id = UUID(uuidString: template.id) else { throw TemplateError.invalidTemplate }
        try files.createDirectory(at: templateDirectory, withIntermediateDirectories: true)
        let url = recordURL(id, in: templateDirectory)
        var saved = template
        let legacyCreationDate = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
        saved.createdAt = saved.createdAt ?? legacyCreationDate ?? Date()
        try JSONEncoder().encode(saved).write(to: url, options: .atomic)
        return saved
    }

    func deleteTemplate(_ template: VideoTemplate) throws {
        guard let id = UUID(uuidString: template.id) else { throw TemplateError.invalidTemplate }
        try removeRecord(id, in: templateDirectory)
        pruneMedia(templateMedia: template.mediaReferences)
    }

    func copyTemplateMedia(from source: URL) throws -> String {
        try files.createDirectory(at: templateMediaDirectory, withIntermediateDirectories: true)
        let url = templateMediaDirectory.appending(path: UUID().uuidString)
        let destination = source.pathExtension.isEmpty ? url : url.appendingPathExtension(source.pathExtension)
        try files.copyItem(at: source, to: destination)
        return destination.lastPathComponent
    }

    func templateMediaURL(for reference: String) -> URL? {
        mediaURL(for: reference, in: templateMediaDirectory)
    }

    private func validate(_ template: VideoTemplate) throws {
        let preset = template.preset
        guard template.schemaVersion == 1, preset.schemaVersion == 1,
              UUID(uuidString: template.id) != nil,
              !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              preset.canvas.width > 0, preset.canvas.height > 0, preset.canvas.fps > 0,
              !preset.slots.isEmpty, Set(preset.slots.map(\.id)).count == preset.slots.count,
              Set(template.recordingSlots.map(\.id)).count == template.recordingSlots.count,
              Set(template.renderedAudio.map(\.id)).count == template.renderedAudio.count else {
            throw TemplateError.invalidTemplate
        }

        var duration = 0
        for slot in preset.slots {
            guard slot.durationMs > 0, slot.durationMs <= Int.max - duration,
                  (0.25...4).contains(slot.defaultSettings.speed) else {
                throw TemplateError.invalidTemplate
            }
            duration += slot.durationMs
        }

        for slot in template.recordingSlots {
            guard !slot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  slot.availableDuration(in: preset) > 0,
                  slot.take == nil || slot.take?.kind == .recording else {
                throw TemplateError.invalidTemplate
            }
        }

        for clip in template.renderedAudio {
            guard clip.sourceStartMs >= 0, clip.sourceStartMs < clip.sourceDurationMs,
                  clip.durationMs > 0, clip.durationMs <= clip.sourceDurationMs - clip.sourceStartMs,
                  let start = clip.timelineStart(in: preset.slots), start < duration,
                  clip.durationMs <= duration - start, (0...1).contains(clip.volume) else {
                throw TemplateError.invalidTemplate
            }
            if let slotID = clip.slotID,
               let slot = preset.slots.first(where: { $0.id == slotID }),
               clip.durationMs > slot.durationMs - clip.positionMs {
                throw TemplateError.invalidTemplate
            }
        }
        if let overlay = template.overlay,
           !(overlay.startMs >= 0 && overlay.startMs < duration && overlay.sourceDurationMs > 0) {
            throw TemplateError.invalidTemplate
        }
    }

    func loadProjects() throws -> [VideoProject] {
        try files.createDirectory(at: projectDirectory, withIntermediateDirectories: true)
        return try files.contentsOfDirectory(at: projectDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(VideoProject.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func save(_ project: VideoProject) throws {
        try files.createDirectory(at: projectDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(project).write(
            to: recordURL(project.id, in: projectDirectory), options: .atomic
        )
    }

    func deleteProject(_ project: VideoProject) throws {
        try removeRecord(project.id, in: projectDirectory)
        pruneMedia(
            projectMedia: project.mediaReferences,
            templateMedia: project.templateSnapshot?.mediaReferences ?? []
        )
    }

    private func recordURL(_ id: UUID, in directory: URL) -> URL {
        directory.appending(path: id.uuidString + ".json")
    }

    private func removeRecord(_ id: UUID, in directory: URL) throws {
        do {
            try files.removeItem(at: recordURL(id, in: directory))
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            // An already deleted record satisfies the request.
        }
    }

    private func pruneMedia(projectMedia: Set<String> = [], templateMedia: Set<String>) {
        // Keep the files if any remaining records cannot be read.
        guard !projectMedia.isEmpty || !templateMedia.isEmpty,
              let projects = try? loadProjects() else { return }

        if !projectMedia.isEmpty {
            let used = Set(projects.flatMap(\.mediaReferences))
            projectMedia.subtracting(used).forEach(removeMedia)
        }

        if !templateMedia.isEmpty, let templates = try? loadTemplates() {
            let snapshots = projects.compactMap(\.templateSnapshot)
            let used = Set((templates + snapshots).flatMap(\.mediaReferences))
            for reference in templateMedia.subtracting(used) {
                if let url = templateMediaURL(for: reference) {
                    try? files.removeItem(at: url)
                }
            }
        }
    }

    func adoptMedia(at source: URL) throws -> String {
        try files.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        try files.moveItem(at: source, to: mediaDirectory.appending(path: source.lastPathComponent))
        return source.lastPathComponent
    }

    func mediaURL(for reference: String) -> URL? {
        mediaURL(for: reference, in: mediaDirectory)
    }

    private func mediaURL(for reference: String, in directory: URL) -> URL? {
        guard !reference.isEmpty, reference == (reference as NSString).lastPathComponent,
              reference != ".", reference != ".." else { return nil }
        let url = directory.appending(path: reference)
        return files.isReadableFile(atPath: url.path) ? url : nil
    }

    func removeMedia(_ reference: String) {
        if let url = mediaURL(for: reference) {
            try? files.removeItem(at: url)
        }
    }
}

private extension VideoProject {
    var mediaReferences: Set<String> {
        Set(assignments.map(\.mediaReference) + [audio, overlay].compactMap { $0?.mediaReference })
    }
}

private extension VideoTemplate {
    var mediaReferences: Set<String> {
        Set(renderedAudio.map(\.mediaReference) + [overlay?.mediaReference].compactMap { $0 })
    }
}
