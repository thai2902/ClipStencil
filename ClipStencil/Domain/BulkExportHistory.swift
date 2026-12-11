import CryptoKit
import Foundation

enum BulkDuplicatePolicy: String, CaseIterable, Identifiable {
    case skip
    case overwrite

    var id: Self { self }
    var title: String {
        switch self {
        case .skip: "Bỏ qua"
        case .overwrite: "Xuất đè"
        }
    }
}

struct BulkCombination: Codable, Hashable, Sendable {
    let slotIDs: [String]
    let assetIDs: [String]

    func fileName(presetID: String) -> String {
        // Length prefixes distinguish identifiers that contain punctuation.
        var identity = Data()
        for value in [presetID] + slotIDs + assetIDs {
            let bytes = Data(value.utf8)
            identity.append(contentsOf: "\(bytes.count):".utf8)
            identity.append(bytes)
        }
        let digest = SHA256.hash(data: identity).prefix(16)
            .map { String(format: "%02x", $0) }.joined()
        return "ClipStencil-\(digest).mp4"
    }
}

struct BulkExportItem: Codable, Identifiable, Sendable {
    var id = UUID()
    let combination: BulkCombination
    let number: Int
    let photoID: String
    var committed = false


}

struct BulkExportBatch: Codable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable {
        case running, completed, stopped

        var title: String {
            switch self {
            case .running: "Đang xuất"
            case .completed: "Hoàn tất"
            case .stopped: "Đã dừng"
            }
        }
    }

    var id = UUID()
    var date = Date()
    let presetID: String
    let mode: BulkMixMode
    let plannedCount: Int
    let skippedCount: Int
    var status = Status.running
    var items: [BulkExportItem] = []
}

struct BulkExportHistory: Codable, Sendable {
    var batches: [BulkExportBatch] = []

    func latest(for presetID: String) -> [BulkCombination: BulkExportItem] {
        var result: [BulkCombination: BulkExportItem] = [:]
        for batch in batches where batch.presetID == presetID {
            for item in batch.items where item.committed {
                result[item.combination] = item
            }
        }
        return result
    }
}

struct BulkExportDraft: Identifiable, Sendable {
    let id = UUID()
    let mode: BulkMixMode
    let combinations: [BulkCombination]
    let existing: Set<BulkCombination>
    var duplicateCount: Int { existing.count }

    func outputCount(for policy: BulkDuplicatePolicy) -> Int {
        combinations.count - (policy == .skip ? duplicateCount : 0)
    }

    func selected(for policy: BulkDuplicatePolicy) -> [BulkCombination] {
        policy == .overwrite ? combinations : combinations.filter { !existing.contains($0) }
    }
}
