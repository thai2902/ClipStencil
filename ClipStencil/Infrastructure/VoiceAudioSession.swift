import AVFoundation

final class VoiceAudioSession: @unchecked Sendable {
    private let session = AVAudioSession.sharedInstance()
    private let category: AVAudioSession.Category
    private let mode: AVAudioSession.Mode
    private let options: AVAudioSession.CategoryOptions

    init(capturing: Bool, requireOutputVolume: Bool = true) throws {
        category = session.category
        mode = session.mode
        options = session.categoryOptions

        do {
            if capturing {
                try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker])
                try session.setActive(true)
                guard !session.currentRoute.inputs.isEmpty else { throw VoiceCaptureError.noInput }
                guard !AVAudioApplication.shared.isInputMuted else { throw VoiceCaptureError.inputMuted }
                #if DEBUG
                print("VoiceCapture route: \(session.currentRoute.inputs.map { "\($0.portType.rawValue)/\($0.selectedDataSource?.dataSourceName ?? $0.portName)" })")
                #endif
            } else {
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
                guard !session.currentRoute.outputs.isEmpty else { throw VoiceCaptureError.noOutput }
                if requireOutputVolume, session.outputVolume == 0 {
                    throw VoiceCaptureError.outputMuted
                }
            }
        } catch {
            restore()
            throw error
        }
    }

    func restore() {
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(category, mode: mode, options: options)
    }
}
