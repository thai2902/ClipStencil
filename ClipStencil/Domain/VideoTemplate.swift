import Foundation

struct VideoTemplate: Codable, Identifiable, Sendable {
    let schemaVersion: Int
    var preset: VideoPreset
    var audio: [TemplateAudioClip]
    var recordingSlots: [TemplateRecordingSlot]
    var overlay: TrackClip?
    var createdAt: Date?

    var id: String { preset.id }

    var renderedAudio: [TemplateAudioClip] {
        audio + recordingSlots.compactMap(\.renderedClip)
    }

    mutating func applyRecordingTimeline() throws {
        let previousSlots = preset.slots
        let recordings = recordingSlots.filter { $0.take != nil }
        guard !recordings.isEmpty else { throw TemplateError.recordingRequired }
        for index in audio.indices where audio[index].slotID != nil {
            guard let start = audio[index].timelineStart(in: previousSlots) else {
                throw TemplateError.invalidTemplate
            }
            audio[index].positionMs = start
            audio[index].slotID = nil
        }
        recordingSlots = recordings
        preset.slots = recordingSlots.map { recording in
            let existing = previousSlots.first { $0.id == recording.id.uuidString }
            return VideoSlot(
                id: recording.id.uuidString, name: recording.name, durationMs: recording.take?.durationMs ?? 0,
                defaultSettings: existing?.defaultSettings ?? SlotSettings(trim: .start, crop: .fill, speed: 1, mute: true),
                allowedOverrides: existing?.allowedOverrides ?? [.trim, .crop]
            )
        }
        let total = preset.durationMs
        for index in audio.indices {
            guard (0..<total).contains(audio[index].positionMs) else {
                throw TemplateError.audioOutsideTimeline(audio[index].name)
            }
            audio[index].durationMs = min(audio[index].durationMs, total - audio[index].positionMs)
        }
        if let overlay, !(0..<total).contains(overlay.startMs) {
            throw TemplateError.audioOutsideTimeline(overlay.name)
        }
        for index in recordingSlots.indices {
            recordingSlots[index].positionMs = 0
            recordingSlots[index].videoSlotID = preset.slots[index].id
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, preset, audio, recordingSlots, overlay, createdAt
    }

    init(preset: VideoPreset, audio: [TemplateAudioClip] = [], overlay: TrackClip? = nil) {
        schemaVersion = 1
        self.preset = preset
        self.audio = audio.filter { $0.kind != .recording }
        recordingSlots = audio.filter { $0.kind == .recording }.map(TemplateRecordingSlot.init(take:))
        self.overlay = overlay
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        preset = try values.decode(VideoPreset.self, forKey: .preset)
        let savedAudio = try values.decode([TemplateAudioClip].self, forKey: .audio)
        audio = savedAudio.filter { $0.kind != .recording }
        recordingSlots = try values.decodeIfPresent([TemplateRecordingSlot].self, forKey: .recordingSlots) ?? []
        recordingSlots += savedAudio.filter { $0.kind == .recording }.map(TemplateRecordingSlot.init(take:))
        overlay = try values.decodeIfPresent(TrackClip.self, forKey: .overlay)
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt)
    }

    static func newestFirst(_ lhs: VideoTemplate, _ rhs: VideoTemplate) -> Bool {
        let leftDate = lhs.createdAt ?? .distantPast
        let rightDate = rhs.createdAt ?? .distantPast
        return leftDate == rightDate ? lhs.id < rhs.id : leftDate > rightDate
    }

}

struct TemplateRecordingSlot: Codable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var positionMs: Int
    var videoSlotID: String?
    var take: TemplateAudioClip?

    init(name: String, positionMs: Int = 0, videoSlotID: String? = nil) {
        id = UUID()
        self.name = name
        self.positionMs = positionMs
        self.videoSlotID = videoSlotID
    }

    init(take: TemplateAudioClip) {
        id = take.id
        name = take.name
        positionMs = take.positionMs
        videoSlotID = take.slotID
        self.take = take
    }

    var renderedClip: TemplateAudioClip? {
        guard var take else { return nil }
        take.name = name
        take.positionMs = positionMs
        take.slotID = videoSlotID
        return take
    }

    func availableDuration(in preset: VideoPreset) -> Int {
        let limit: Int
        if let videoSlotID {
            guard let videoSlot = preset.slots.first(where: { $0.id == videoSlotID }) else { return 0 }
            limit = videoSlot.durationMs
        } else {
            limit = preset.durationMs
        }
        guard (0..<limit).contains(positionMs) else { return 0 }
        return limit - positionMs
    }
}

struct TemplateAudioClip: Codable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case music, soundEffect, recording
    }

    let id: UUID
    var name: String
    var kind: Kind
    let mediaReference: String
    let sourceDurationMs: Int
    var sourceStartMs: Int
    var durationMs: Int
    var positionMs: Int
    var slotID: String?
    var volume: Double

    // With a slot ID, positionMs is relative to that slot's start.
    func timelineStart(in slots: [VideoSlot]) -> Int? {
        guard positionMs >= 0 else { return nil }
        guard let slotID else { return positionMs }
        var cursor = 0
        for slot in slots {
            if slot.id == slotID {
                guard positionMs < slot.durationMs else { return nil }
                return cursor + positionMs
            }
            cursor += slot.durationMs
        }
        return nil
    }
}

enum TemplateError: LocalizedError {
    case audioOutsideTimeline(String)
    case recordingRequired
    case invalidTemplate
    case unavailableMedia(String)

    var errorDescription: String? {
        switch self {
        case .audioOutsideTimeline(let name): "\(name) starts after the recording timeline ends."
        case .recordingRequired: "Add at least one recording to create the video slots."
        case .invalidTemplate: "The template has unsupported settings or an invalid media range."
        case .unavailableMedia(let name): "The template media for \(name) is unavailable."
        }
    }
}
