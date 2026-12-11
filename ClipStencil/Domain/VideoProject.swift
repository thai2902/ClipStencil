import Foundation

struct SettingsOverrides: Codable, Sendable {
    var trim: TrimAnchor?
    var crop: CropMode?
}

struct ClipAssignment: Codable, Sendable {
    let slotId: String
    let mediaReference: String
    var settingsOverrides = SettingsOverrides()
}

enum TimelineTrack: String, CaseIterable, Identifiable, Codable, Sendable {
    case video, overlay, templateVoice, templateAudio, audio

    var id: Self { self }
    var title: String {
        switch self {
        case .templateVoice: "Template voice"
        case .templateAudio: "Template audio"
        case .video, .overlay, .audio: rawValue.capitalized
        }
    }

    var isTemplateTrack: Bool { self == .templateVoice || self == .templateAudio }
}

struct TrackClip: Codable, Sendable {
    let mediaReference: String
    let name: String
    var startMs: Int
    let sourceDurationMs: Int

    func duration(in projectDurationMs: Int) -> Int {
        max(0, min(sourceDurationMs, projectDurationMs - startMs))
    }
}

struct PlacedTemplateAudio: Sendable {
    let clip: TemplateAudioClip
    let startMs: Int?

    var track: TimelineTrack { clip.kind == .recording ? .templateVoice : .templateAudio }
}

struct VideoProject: Codable, Identifiable, Sendable {
    var schemaVersion = 1
    let id: UUID
    let presetId: String
    var templateSnapshot: VideoTemplate?
    var assignments: [ClipAssignment] = []
    var audio: TrackClip?
    var overlay: TrackClip?
    var updatedAt = Date()

    enum CodingKeys: String, CodingKey {
        case schemaVersion, id, presetId, templateSnapshot, assignments, audio, overlay, updatedAt
    }

    init(presetId: String, templateSnapshot: VideoTemplate? = nil) {
        self.templateSnapshot = templateSnapshot
        self.presetId = presetId
        id = UUID()
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        guard schemaVersion == 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion, in: values, debugDescription: "Unsupported project schema"
            )
        }
        id = try values.decode(UUID.self, forKey: .id)
        presetId = try values.decode(String.self, forKey: .presetId)
        templateSnapshot = try values.decodeIfPresent(VideoTemplate.self, forKey: .templateSnapshot)
        assignments = try values.decode([ClipAssignment].self, forKey: .assignments)
        audio = try values.decodeIfPresent(TrackClip.self, forKey: .audio)
        overlay = try values.decodeIfPresent(TrackClip.self, forKey: .overlay)
        updatedAt = try values.decode(Date.self, forKey: .updatedAt)
    }

    var hasPreviewAudio: Bool {
        audio != nil || templateSnapshot?.renderedAudio.isEmpty == false
    }

    func templateAudio(in preset: VideoPreset) -> [PlacedTemplateAudio] {
        (templateSnapshot?.renderedAudio ?? []).map { clip in
            PlacedTemplateAudio(clip: clip, startMs: clip.timelineStart(in: preset.slots))
        }
    }

    func assignment(for slotID: String) -> ClipAssignment? {
        assignments.first { $0.slotId == slotID }
    }

    mutating func assign(_ assignment: ClipAssignment) {
        assignments.removeAll { $0.slotId == assignment.slotId }
        assignments.append(assignment)
        updatedAt = Date()
    }
}
