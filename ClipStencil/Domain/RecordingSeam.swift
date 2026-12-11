enum RecordingSeam {
    static let windowMs = 4

    static func edgeBudgetMs(for durationMs: Int) -> Int {
        min(1_000, max(0, durationMs)) * 12 / 100
    }

    static func quietEdgeMs(peaks: [Float], budgetMs: Int) -> Int {
        guard let boundary = peaks.firstIndex(where: { $0 >= 0.006 }) else { return 0 }
        let offset = boundary * windowMs
        return offset <= budgetMs ? offset : 0
    }
}
