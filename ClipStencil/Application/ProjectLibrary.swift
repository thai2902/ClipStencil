import Foundation
import Observation

@MainActor
@Observable
final class ProjectLibrary {
    let store: ProjectStore
    private(set) var presets: [VideoPreset] = []
    private(set) var templates: [VideoTemplate] = []
    private(set) var projects: [VideoProject] = []
    var loadError: String?

    var recentTemplates: ArraySlice<VideoTemplate> { templates.prefix(5) }

    init(store: ProjectStore = ProjectStore()) {
        self.store = store
    }

    func load() {
        do {
            presets = try store.loadPresets()
            projects = try store.loadProjects()
            templates = try store.loadTemplates()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    func save(_ project: VideoProject) throws {
        try store.save(project)
        projects.removeAll { $0.id == project.id }
        projects.insert(project, at: 0)
    }

    func saveTemplate(_ template: VideoTemplate) throws {
        let saved = try store.saveTemplate(template)
        templates.removeAll { $0.id == saved.id }
        templates.append(saved)
        templates.sort(by: VideoTemplate.newestFirst)
    }

    func deleteProject(_ project: VideoProject) throws {
        try store.deleteProject(project)
        projects.removeAll { $0.id == project.id }
    }

    func deleteTemplate(_ template: VideoTemplate) throws {
        try store.deleteTemplate(template)
        templates.removeAll { $0.id == template.id }
    }

    func preset(for project: VideoProject) -> VideoPreset? {
        project.templateSnapshot?.preset ?? presets.first { $0.id == project.presetId }
    }

    func create(using preset: VideoPreset, template: VideoTemplate? = nil) throws -> VideoProject {
        let project = VideoProject(presetId: preset.id, templateSnapshot: template)
        try save(project)
        return project
    }
}
