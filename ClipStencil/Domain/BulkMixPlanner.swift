import Foundation

enum BulkMixMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case column
    case cross

    var id: Self { self }

    var title: String {
        switch self {
        case .column: "Ghép theo dòng"
        case .cross: "Ghép chéo"
        }
    }
}

struct BulkMixPlanner {
    private struct Pair: Hashable {
        let left: String
        let right: String
    }

    static func combinations(albums: [[String]], mode: BulkMixMode) -> [[String]] {
        guard !albums.isEmpty, albums.allSatisfy({ !$0.isEmpty }) else { return [] }
        if mode == .column {
            let count = albums.map(\.count).min() ?? 0
            return (0..<count).map { index in albums.map { $0[index] } }
        }

        // One slot has no adjacent pair. Each distinct video is used once.
        if albums.count == 1 { return albums[0].map { [$0] } }

        var used = Array(repeating: Set<Pair>(), count: albums.count - 1)
        var results: [[String]] = []

        func findCombination(_ slot: Int, _ current: inout [String]) -> Bool {
            if slot == albums.count { return true }
            for assetID in albums[slot] {
                if slot > 0 && used[slot - 1].contains(Pair(left: current[slot - 1], right: assetID)) {
                    continue
                }
                current.append(assetID)
                if findCombination(slot + 1, &current) { return true }
                current.removeLast()
            }
            return false
        }

        while true {
            var combination: [String] = []
            guard findCombination(0, &combination) else { break }
            for index in used.indices {
                used[index].insert(Pair(left: combination[index], right: combination[index + 1]))
            }
            results.append(combination)
        }
        return results
    }
}
