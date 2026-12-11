import Foundation

struct BulkExportFiles: Sendable {
    var root = URL.documentsDirectory.appending(path: "ClipStencil Exports", directoryHint: .isDirectory)

    func file(_ combination: BulkCombination, presetID: String) -> URL {
        root.appending(path: combination.fileName(presetID: presetID))
    }

    func exists(_ combination: BulkCombination, presetID: String) -> Bool {
        FileManager.default.fileExists(atPath: file(combination, presetID: presetID).path)
    }

    func prepare(id: UUID, combination: BulkCombination, presetID: String) throws -> URL {
        let url = staged(id: id, combination: combination, presetID: presetID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    func publish(id: UUID, combination: BulkCombination, presetID: String) throws {
        let source = staged(id: id, combination: combination, presetID: presetID)
        let target = file(combination, presetID: presetID)
        let files = FileManager.default
        if files.fileExists(atPath: source.path) {
            if files.fileExists(atPath: target.path) {
                _ = try files.replaceItemAt(target, withItemAt: source)
            } else {
                try files.moveItem(at: source, to: target)
            }
        } else if !files.fileExists(atPath: target.path) {
            throw CocoaError(.fileNoSuchFile)
        }
        discard(id: id)
    }

    func discard(id: UUID) {
        try? FileManager.default.removeItem(at: stagingDirectory(id))
    }

    private func staged(id: UUID, combination: BulkCombination, presetID: String) -> URL {
        stagingDirectory(id).appending(path: combination.fileName(presetID: presetID))
    }

    private func stagingDirectory(_ id: UUID) -> URL {
        root.appending(path: ".staging", directoryHint: .isDirectory)
            .appending(path: id.uuidString, directoryHint: .isDirectory)
    }
}
