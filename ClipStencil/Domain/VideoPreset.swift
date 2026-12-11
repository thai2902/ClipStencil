import Foundation

enum TrimAnchor: String, Codable, CaseIterable, Identifiable, Sendable {
    case start, center, end

    var id: Self { self }

    func offset(in remainingDuration: Int) -> Int {
        switch self {
        case .start: 0
        case .center: remainingDuration / 2
        case .end: remainingDuration
        }
    }
}

enum CropMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fit, fill

    var id: Self { self }
}

enum SlotOverride: String, Codable, Sendable {
    case trim, crop
}

struct SlotSettings: Codable, Sendable {
    var trim: TrimAnchor
    var crop: CropMode
    let speed: Double
    let mute: Bool
}

struct VideoSlot: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let durationMs: Int
    let defaultSettings: SlotSettings
    let allowedOverrides: [SlotOverride]

    var durationLabel: String {
        (Double(durationMs) / 1_000).formatted() + " s"
    }
}

struct Canvas: Codable, Sendable {
    let width: Int
    let height: Int
    let fps: Int
}

struct ExportSettings: Codable, Sendable {
    enum Container: String, Codable, Sendable { case mp4 }
    enum Codec: String, Codable, Sendable { case h264 }

    let container: Container
    let videoCodec: Codec
}

struct VideoPreset: Codable, Identifiable, Sendable {
    let schemaVersion: Int
    let id: String
    var name: String
    let thumbnail: String
    let canvas: Canvas
    var slots: [VideoSlot]
    let exportSettings: ExportSettings

    var durationMs: Int { slots.reduce(0) { $0 + $1.durationMs } }
}
