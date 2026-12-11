import Foundation
import Photos

enum BatchAlbumError: LocalizedError {
    case unavailable
    case creationFailed
    case previousUnavailable

    var errorDescription: String? {
        switch self {
        case .unavailable: "The batch album is unavailable. Check Photos access in Settings."
        case .previousUnavailable: "Không thể thay video cũ trong Photos. Kiểm tra quyền truy cập hoặc chọn Bỏ qua."
        case .creationFailed: "Photos could not create the batch album or add the video."
        }
    }
}

private final class AlbumCreationResult: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<String, Error>?

    func set(_ value: Result<String, Error>) {
        lock.withLock { result = value }
    }

    var failure: Error? {
        lock.withLock {
            if case .failure(let error) = result { return error }
            return nil
        }
    }

    func get() throws -> String {
        try lock.withLock {
            guard let result else { throw BatchAlbumError.creationFailed }
            return try result.get()
        }
    }
}

struct BatchPhotoAlbum {
    static func existing(title: String) -> String? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        let matches = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options)
        var identifiers: [String] = []
        matches.enumerateObjects { album, _, _ in
            if album.canPerform(.addContent) { identifiers.append(album.localIdentifier) }
        }
        // Photos permits duplicate titles. Reuse the same accessible album deterministically.
        return identifiers.sorted().first
    }

    static func save(
        video: URL, albumID: String?, title: String, replacing previousID: String?,
        stage: @escaping @Sendable (String) throws -> Void
    ) async throws -> String {
        let album = albumID.flatMap {
            PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [$0], options: nil).firstObject
        }
        if albumID != nil, album == nil { throw BatchAlbumError.unavailable }

        let previous = previousID.flatMap {
            PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject
        }
        if previous?.canPerform(.delete) == false ||
            (previousID != nil && previous == nil && PHPhotoLibrary.authorizationStatus(for: .readWrite) != .authorized) {
            throw BatchAlbumError.previousUnavailable
        }

        let result = AlbumCreationResult()
        do {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                let existingChange = album.flatMap { PHAssetCollectionChangeRequest(for: $0) }
                if album != nil, existingChange == nil { return }
                let asset = PHAssetCreationRequest.forAsset()
                guard let placeholder = asset.placeholderForCreatedAsset else { return }
                do {
                    try stage(placeholder.localIdentifier)
                } catch {
                    result.set(.failure(error))
                    return
                }

                asset.addResource(with: .video, fileURL: video, options: nil)
                if let existingChange, let albumID {
                    existingChange.addAssets([placeholder] as NSArray)
                    result.set(.success(albumID))
                } else {
                    let change = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                    change.addAssets([placeholder] as NSArray)
                    result.set(.success(change.placeholderForCreatedAssetCollection.localIdentifier))
                }
                if let previous { PHAssetChangeRequest.deleteAssets([previous] as NSArray) }
            }
        } catch {
            throw result.failure ?? error
        }
        return try result.get()
    }
}

@MainActor
final class ExportAlbumWriter {
    private let plan: ExportAlbumPlan
    private var identifiers: [String: String] = [:]
    private(set) var savedCounts: [String: Int] = [:]

    init(plan: ExportAlbumPlan) { self.plan = plan }

    static func requestAccess() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw ProjectError.photoAccessDenied }
    }

    @discardableResult
    func save(
        video: URL, outputIndex: Int, replacing previousID: String? = nil,
        stage: @escaping @Sendable (String) throws -> Void = { _ in }
    ) async throws -> String {
        let title = try plan.albumTitle(for: outputIndex)
        let existing = identifiers[title] ?? (plan.mode == .daily ? BatchPhotoAlbum.existing(title: title) : nil)
        identifiers[title] = try await BatchPhotoAlbum.save(
            video: video, albumID: existing, title: title, replacing: previousID, stage: stage
        )
        savedCounts[title, default: 0] += 1
        return title
    }

    var summary: String {
        savedCounts.keys.sorted().map { "\($0): \(savedCounts[$0, default: 0]) video" }.joined(separator: "\n")
    }
}
