import AVFoundation
import SwiftUI

struct RecordingTimeline: View {
    let clips: [TemplateRecordingSlot]
    let store: ProjectStore
    let selected: UUID?
    var liveCapture: TimelineVoiceCapture?
    let playheadSlotID: UUID?
    let playheadProgress: Double
    let isPlaying: Bool
    let onSelect: (UUID) -> Void
    let onTrim: (UUID, Bool, Int, Int, Int) -> Void
    let onMove: (UUID, UUID) -> Bool

    var body: some View {
        ScrollViewReader { proxy in
            track
                .onChange(of: liveCapture != nil) { _, active in
                    if active { proxy.scrollTo("live-recording", anchor: .trailing) }
                }
                .onChange(of: clips.last?.id) { _, id in
                    if let id, selected == id { proxy.scrollTo(id, anchor: .trailing) }
                }
                .onChange(of: isPlaying ? playheadSlotID : nil) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: playheadScrollStep) { _, _ in
                    if isPlaying {
                        proxy.scrollTo("recording-playhead", anchor: .center)
                    }
                }
        }
    }

    private var playheadScrollStep: Int {
        let duration = clips.first { $0.id == playheadSlotID }?.take?.durationMs ?? 0
        return Int(playheadProgress * max(64, Double(duration) / 1_000 * 55) / 24)
    }

    private var track: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(clips) { slot in
                    if let take = slot.take {
                        RecordingTimelineSegment(
                            slot: slot, take: take, source: store.templateMediaURL(for: take.mediaReference),
                            selected: selected == slot.id,
                            playbackProgress: playheadSlotID == slot.id ? playheadProgress : nil,
                            select: { onSelect(slot.id) },
                            trim: { onTrim(slot.id, $0, $1, $2, $3) }
                        )
                        .id(slot.id)
                        .dropDestination(for: String.self) { items, _ in
                            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                            return onMove(id, slot.id)
                        }
                    }
                }
                if let liveCapture {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Recording").font(.caption.weight(.semibold))
                        SwiftUI.Canvas { [levels = liveCapture.levels] context, size in
                            var path = Path()
                            for (index, level) in levels.enumerated() {
                                let x = (CGFloat(index) + 0.5) * size.width / 32
                                let amplitude = max(1, CGFloat(level) * size.height / 2)
                                path.move(to: CGPoint(x: x, y: size.height / 2 - amplitude))
                                path.addLine(to: CGPoint(x: x, y: size.height / 2 + amplitude))
                            }
                            context.stroke(path, with: .color(.red), lineWidth: 2)
                        }
                        Text("\(liveCapture.elapsed, format: .number.precision(.fractionLength(2))) s")
                            .font(.caption2.monospacedDigit())
                    }
                    .padding(7)
                    .frame(width: 112, height: 66)
                    .background(StudioColor.recording)
                    .id("live-recording")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background { DisableScrollBounce() }
        }
    }
}

private struct RecordingTimelineSegment: View {
    let slot: TemplateRecordingSlot
    let take: TemplateAudioClip
    let source: URL?
    let selected: Bool
    let playbackProgress: Double?
    let select: () -> Void
    let trim: (Bool, Int, Int, Int) -> Void

    private let pointsPerSecond = 55.0
    @State private var peaks: [Float] = []
    @State private var trimRange: Range<Int>?

    var body: some View {
        ZStack {
            Button(action: select) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(slot.name).lineLimit(1).font(.caption.weight(.semibold))
                    SwiftUI.Canvas { context, size in drawWaveform(context, size: size) }
                    Text("\(Double(take.durationMs) / 1_000, format: .number.precision(.fractionLength(2))) s")
                        .font(.caption2.monospacedDigit())
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .draggable(slot.id.uuidString)
            if selected {
                HStack {
                    handle(leading: true)
                    Spacer(minLength: 0)
                    handle(leading: false)
                }
            }
        }
        .frame(width: max(64, Double(take.durationMs) / 1_000 * pointsPerSecond), height: 66)
        .background(selected ? StudioColor.selected : StudioColor.raised)
        .overlay {
            Rectangle().strokeBorder(selected ? StudioColor.accent : StudioColor.line)
                .allowsHitTesting(false)
        }
        .overlay {
            if let playbackProgress {
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.red)
                        .frame(width: 2, height: geometry.size.height)
                        .overlay(alignment: .top) {
                            Rectangle().fill(.red).frame(width: 7, height: 5)
                        }
                        .position(x: 1 + max(0, min(1, playbackProgress)) * (geometry.size.width - 2),
                                  y: geometry.size.height / 2)
                        .id("recording-playhead")
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .task(id: source) {
            guard let source else { peaks = []; return }
            peaks = await Task.detached(priority: .utility) { Self.readPeaks(from: source) }.value
        }
    }

    private func handle(leading: Bool) -> some View {
        Color.clear.frame(width: 20)
            .overlay { Rectangle().fill(.tint).frame(width: 4, height: 26) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { event in
                    if trimRange == nil {
                        trimRange = take.sourceStartMs..<(take.sourceStartMs + take.durationMs)
                    }
                    guard let trimRange else { return }
                    let delta = Int((event.translation.width / pointsPerSecond * 1_000).rounded())
                    trim(leading, trimRange.lowerBound, trimRange.upperBound, delta)
                }
                .onEnded { _ in trimRange = nil })
            .accessibilityLabel(leading ? "Trim start" : "Trim end")
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? 100 : -100
                trim(leading, take.sourceStartMs, take.sourceStartMs + take.durationMs, delta)
            }
    }

    private func drawWaveform(_ context: GraphicsContext, size: CGSize) {
        guard !peaks.isEmpty else { return }
        let count = max(1, Int(size.width / 4))
        var waveform = Path()
        for index in 0..<count {
            let progress = Double(index) / Double(count)
            let time = Double(take.sourceStartMs) + progress * Double(take.durationMs)
            let sample = min(peaks.count - 1, Int(time / Double(take.sourceDurationMs) * Double(peaks.count)))
            let amplitude = CGFloat(peaks[sample]) * size.height / 2
            let x = CGFloat(index) * 4
            waveform.move(to: CGPoint(x: x, y: size.height / 2 - amplitude))
            waveform.addLine(to: CGPoint(x: x, y: size.height / 2 + amplitude))
        }
        context.stroke(waveform, with: .foreground, lineWidth: 2)
    }

    private nonisolated static func readPeaks(from source: URL) -> [Float] {
        guard let file = try? AVAudioFile(forReading: source),
              file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048)
        else { return [] }
        let binCount = 240
        return (0..<binCount).map { bin in
            file.framePosition = file.length * Int64(bin) / Int64(binCount)
            guard (try? file.read(into: buffer, frameCount: 2048)) != nil,
                  let channel = buffer.floatChannelData?.pointee else { return 0 }
            var peak: Float = 0
            for index in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channel[index])) }
            return min(1, max(0.06, peak * 2))
        }
    }
}

struct TemplateActionBar<Content: View>: View {
    @Environment(\.displayScale) private var displayScale
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                content
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background { DisableScrollBounce() }
        }
        .scrollIndicators(.hidden)
        .background(StudioColor.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(uiColor: .separator))
                .frame(height: 1 / displayScale)
                .allowsHitTesting(false)
        }
    }
}

struct TemplateActionLabel: View {
    let title: String
    let icon: String

    init(_ title: String, icon: String) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .accessibilityHidden(true)
            Text(title)
                .font(.caption2)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(minWidth: 64, minHeight: 48)
        .contentShape(Rectangle())
    }
}
