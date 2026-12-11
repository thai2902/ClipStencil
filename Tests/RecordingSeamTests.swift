import Foundation

@main
struct RecordingSeamTests {
    static func main() {
        precondition(RecordingSeam.edgeBudgetMs(for: 1_000) == 120)
        precondition(RecordingSeam.edgeBudgetMs(for: 500) == 60)
        precondition(RecordingSeam.quietEdgeMs(peaks: [0, 0.001, 0.003, 0.02, 0.5], budgetMs: 100) == 12)
        precondition(RecordingSeam.quietEdgeMs(peaks: [0.4, 0, 0], budgetMs: 100) == 0)
        precondition(RecordingSeam.quietEdgeMs(peaks: [0, 0, 0, 0], budgetMs: 100) == 0)
        precondition(RecordingSeam.quietEdgeMs(peaks: [0, 0, 0, 0.02], budgetMs: 8) == 0)
        print("PASS: short quiet edges are tightened and longer pauses are preserved")
    }
}
