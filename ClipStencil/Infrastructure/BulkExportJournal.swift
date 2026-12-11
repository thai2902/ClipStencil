import Foundation

struct BulkExportJournal: Sendable {
    let url: URL
    private static let lock = NSLock()

    func load() throws -> BulkExportHistory {
        try Self.lock.withLock { try read() }
    }

    func begin(_ batch: BulkExportBatch) throws {
        try update { $0.batches.append(batch) }
    }

    func stage(_ item: BulkExportItem, batchID: UUID) throws {
        try updateBatch(batchID) { $0.items.append(item) }
    }

    func resolve(_ itemID: UUID, batchID: UUID, saved: Bool) throws {
        try updateBatch(batchID) { batch in
            guard let index = batch.items.firstIndex(where: { $0.id == itemID }) else {
                if saved { throw CocoaError(.fileReadCorruptFile) }
                return
            }
            if saved {
                batch.items[index].committed = true
            } else if !batch.items[index].committed {
                batch.items.remove(at: index)
            }
        }
    }

    func end(_ batchID: UUID, completed: Bool) throws {
        try updateBatch(batchID) { $0.status = completed ? .completed : .stopped }
    }

    private func read() throws -> BulkExportHistory {
        do {
            return try JSONDecoder().decode(BulkExportHistory.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return BulkExportHistory()
        }
    }

    private func updateBatch(_ id: UUID, _ edit: (inout BulkExportBatch) throws -> Void) throws {
        try update { history in
            guard let index = history.batches.firstIndex(where: { $0.id == id }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try edit(&history.batches[index])
        }
    }

    private func update(_ edit: (inout BulkExportHistory) throws -> Void) throws {
        try Self.lock.withLock {
            var history = try read()
            try edit(&history)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(history).write(to: url, options: .atomic)
        }
    }
}
