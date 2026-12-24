import AVFoundation
import CoreTransferable
import Foundation
import Photos
import UniformTypeIdentifiers

struct ImportedVideo: Transferable {
    let url: URL

    static func currentVersion(of asset: PHAsset) async throws -> ImportedVideo {
        let options = PHVideoRequestOptions()
        options.version = .current
        options.isNetworkAccessAllowed = true

        let session: AVAssetExportSession = try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestExportSession(
                forVideo: asset, options: options, exportPreset: AVAssetExportPresetHighestQuality
            ) { session, info in
                if let session {
                    // Hand the session off to the awaiting task. The callback never uses it again.
                    nonisolated(unsafe) let exportSession = session
                    continuation.resume(returning: exportSession)
                } else if info?[PHImageCancelledKey] as? Bool == true {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: info?[PHImageErrorKey] as? Error ?? ProjectError.exportUnavailable)
                }
            }
        }
        try Task.checkCancellation()
        guard session.supportedFileTypes.contains(.mov) else {
            throw ProjectError.exportUnavailable
        }
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("mov")
        do {
            try await session.export(to: url, as: .mov)
            try Task.checkCancellation()
            return ImportedVideo(url: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
                .appendingPathExtension(file.file.pathExtension.isEmpty ? "mov" : file.file.pathExtension)
            try FileManager.default.copyItem(at: file.file, to: url)
            return ImportedVideo(url: url)
        }
    }
}
