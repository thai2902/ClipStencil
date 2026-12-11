import Foundation

@main
struct PreviewSlotAudioTests {
    static func main() {
        let source = URL(filePath: "/fixture.mp4")
        let slowed = RenderSegment(source: source, startMs: 50, sourceDurationMs: 400,
                                   outputDurationMs: 1_000, crop: .fill, mute: false)
        precondition(slowed.playbackSlices.map(\.sourceDurationMs) == [400],
                     "Use the short clip once without repeating it")
        precondition(slowed.playbackSlices.map(\.outputOffsetMs) == [0])
        precondition(slowed.playbackSlices.map(\.outputDurationMs) == [1_000])

        let retimed = RenderSegment(source: source, startMs: 300, sourceDurationMs: 1_500,
                                    outputDurationMs: 1_000, crop: .fill, mute: false)
        precondition(retimed.playbackSlices.map(\.sourceDurationMs) == [1_500])
        precondition(retimed.playbackSlices.map(\.outputOffsetMs) == [0])
        precondition(retimed.playbackSlices.map(\.outputDurationMs) == [1_000])

        let empty = RenderSegment(source: nil, startMs: 0, sourceDurationMs: 0,
                                  outputDurationMs: 1_000, crop: .fill, mute: true)
        precondition(empty.playbackSlices.isEmpty)
        print("PASS: short and long clips use one playback slice scaled to the slot duration")
    }
}
