import Foundation

enum RenderPurpose: Sendable {
    case preview
    case export

    func includesSourceAudio(for settings: SlotSettings) -> Bool {
        self == .preview || !settings.mute
    }
}

struct RenderSegment: Sendable {
    let source: URL?
    let startMs: Int
    let sourceDurationMs: Int
    let outputDurationMs: Int
    let crop: CropMode
    let mute: Bool

    var playbackSlices: [RenderSlice] {
        guard sourceDurationMs > 0, outputDurationMs > 0 else { return [] }
        return [RenderSlice(
            sourceDurationMs: sourceDurationMs, outputOffsetMs: 0, outputDurationMs: outputDurationMs
        )]
    }
}

struct RenderSlice: Sendable {
    let sourceDurationMs: Int
    let outputOffsetMs: Int
    let outputDurationMs: Int
}

struct RenderPlan: Sendable {
    let segments: [RenderSegment]
    let canvas: Canvas
    let outputSettings: ExportSettings
    var audio: [RenderAudioClip] = []
    var overlay: RenderTrackClip? = nil
    var purpose: RenderPurpose = .export
    var totalDurationMs: Int { segments.reduce(0) { $0 + $1.outputDurationMs } }
}

struct RenderTrackClip: Sendable {
    let source: URL
    let startMs: Int
    let durationMs: Int
    var sourceStartMs: Int = 0
}

struct RenderAudioClip: Sendable {
    let clip: RenderTrackClip
    let volume: Float
    var isRecording = false
}

enum ProjectError: LocalizedError {
    case missingPresetCatalog
    case invalidPresetCatalog
    case missingClip(String)
    case unavailableClip(String)
    case shortClip(String, requiredMs: Int)
    case invalidVideo
    case invalidAudio
    case compositionFailed
    case exportUnavailable
    case photoAccessDenied

    var errorDescription: String? {
        switch self {
        case .missingPresetCatalog: "The preset catalog is missing."
        case .invalidPresetCatalog: "The preset catalog is invalid or uses an unsupported version."
        case .missingClip(let slot): "Choose a video for \(slot)."
        case .unavailableClip(let slot): "The video for \(slot) is unavailable. Choose it again."
        case .shortClip(let slot, let requiredMs):
            "\(slot) needs at least \((Double(requiredMs) / 1_000).formatted()) seconds of source video."
        case .invalidVideo: "This file does not contain a supported video track."
        case .invalidAudio: "This file does not contain a supported audio track."
        case .compositionFailed: "Could not put the selected videos together."
        case .exportUnavailable: "MP4 export is unavailable for this video."
        case .photoAccessDenied: "Allow ClipStencil to add videos to Photos in Settings."
        }
    }
}
