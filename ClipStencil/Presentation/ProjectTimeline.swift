import SwiftUI

struct TimelineItem: Identifiable {
    let id: String
    let title: String
    let startMs: Int
    let durationMs: Int
    let hasMedia: Bool
}

struct ProjectTimeline: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    let durationMs: Int
    let fps: Int
    let playheadMs: Int
    let tracks: [TimelineTrack: [TimelineItem]]
    let playing: Bool
    let canPlay: Bool
    let togglePlayback: () -> Void
    let seek: (Int) -> Void
    let select: (TimelineTrack, TimelineItem?) -> Void

    @State private var expanded = false
    @State private var availableWidth: CGFloat = 0

    private let laneHeight: CGFloat = 44
    private let rulerHeight: CGFloat = 22
    private var pointsPerSecond: CGFloat {
        if expanded { return 64 }
        return max(0, availableWidth) * 1_000 / CGFloat(max(1, durationMs))
    }
    private var timelineWidth: CGFloat { position(durationMs) }

    private var lanes: [(track: TimelineTrack, items: [TimelineItem])] {
        TimelineTrack.allCases.flatMap { track -> [(TimelineTrack, [TimelineItem])] in
            let items = tracks[track, default: []]
            if !track.isTemplateTrack { return [(track, items)] }

            var rows: [[TimelineItem]] = []
            for item in items.sorted(by: { $0.startMs < $1.startMs }) {
                if let row = rows.firstIndex(where: { items in
                    guard let last = items.last else { return true }
                    return last.startMs + last.durationMs <= item.startMs
                }) {
                    rows[row].append(item)
                } else {
                    rows.append([item])
                }
            }
            return rows.map { (track, $0) }
        }
    }

    var body: some View {
        let lanes = lanes
        let visibleLaneCount = min(lanes.count, verticalSizeClass == .compact ? 3 : 5)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: togglePlayback) {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(canPlay ? StudioColor.accent : StudioColor.muted)
                .disabled(!canPlay)
                .accessibilityLabel(playing ? "Pause preview" : "Play preview")
                Text(Self.timestamp(playheadMs))
                    .foregroundStyle(StudioColor.accent)
                Text("/ " + Self.timestamp(durationMs))
                    .foregroundStyle(StudioColor.muted)
                Spacer()
                Button {
                    expanded.toggle()
                } label: {
                    Image(systemName: expanded ? "minus.magnifyingglass" : "plus.magnifyingglass")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(expanded ? "Zoom out timeline" : "Zoom in timeline")
            }
            .font(.subheadline.monospacedDigit())
            .padding(.horizontal, 4)

            Divider().overlay(StudioColor.line)

            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: rulerHeight)
                        ForEach(Array(lanes.enumerated()), id: \.offset) { _, lane in
                            trackControl(lane.track)
                        }
                    }
                    .frame(width: 44)

                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 0) {
                            ruler
                            ForEach(Array(lanes.enumerated()), id: \.offset) { _, row in
                                lane(row.track, items: row.items)
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            Rectangle()
                                .fill(StudioColor.accent)
                                .frame(width: 1.5)
                                .overlay(alignment: .top) {
                                    Rectangle()
                                        .fill(StudioColor.accent)
                                        .frame(width: 8, height: 5)
                                }
                                .offset(x: position(playheadMs))
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        .background(DisableScrollBounce())
                    }
                    .defaultScrollAnchor(.leading)
                    .scrollIndicators(.hidden)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.width } action: { _, width in
                        availableWidth = width
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: rulerHeight + laneHeight * CGFloat(visibleLaneCount))
        }
        .padding(.trailing, 8)
        .padding(.bottom, 6)
        .studioCard()
    }

    @ViewBuilder
    private func trackControl(_ track: TimelineTrack) -> some View {
        if track == .video {
            trackIcon(track).accessibilityLabel("Video track")
        } else {
            let item = tracks[track]?.first
            Button {
                select(track, track.isTemplateTrack ? nil : item)
            } label: {
                trackIcon(track)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(track.isTemplateTrack ? "Show " + track.title : (item == nil ? "Add " : "Edit ") + track.title)
        }
    }

    private func trackIcon(_ track: TimelineTrack) -> some View {
        Image(systemName: track.symbol)
            .font(.caption)
            .foregroundStyle(track.tint)
            .frame(width: 44, height: laneHeight)
            .contentShape(Rectangle())
    }

    private var ruler: some View {
        let interval = expanded ? 1_000 : 3_000
        return ZStack(alignment: .topLeading) {
            SwiftUI.Canvas { context, size in
                guard fps > 0, size.width > 0 else { return }
                let frameCount = Int((Double(durationMs) * Double(fps) / 1_000).rounded(.up))
                var frames = Path()
                for frame in 0..<frameCount where frame % fps != 0 {
                    let x = CGFloat(frame) * pointsPerSecond / CGFloat(fps)
                    frames.move(to: CGPoint(x: x, y: size.height - 3))
                    frames.addLine(to: CGPoint(x: x, y: size.height))
                }
                context.stroke(frames, with: .color(StudioColor.line), lineWidth: 0.5)
            }
            .allowsHitTesting(false)
            ForEach(Array(stride(from: 0, to: durationMs, by: interval)), id: \.self) { tick in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.timestamp(tick))
                        .font(.caption2.monospacedDigit())
                    Rectangle().fill(.secondary).frame(width: 1, height: 5)
                }
                .foregroundStyle(.secondary)
                .fixedSize()
                .offset(x: position(tick))
            }
        }
        .frame(width: timelineWidth, height: rulerHeight, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { location in
            guard pointsPerSecond > 0 else { return }
            seek(Int((location.x / pointsPerSecond * 1_000).rounded()))
        }
        .gesture(DragGesture(minimumDistance: 3).onChanged { value in
            guard pointsPerSecond > 0 else { return }
            seek(Int((value.location.x / pointsPerSecond * 1_000).rounded()))
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Seek timeline")
        .accessibilityValue(Self.timestamp(playheadMs))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(playheadMs + 1_000)
            case .decrement: seek(playheadMs - 1_000)
            @unknown default: break
            }
        }
    }

    private func lane(_ track: TimelineTrack, items: [TimelineItem]) -> some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(StudioColor.background)
                .padding(.vertical, 3)
            if items.isEmpty {
                Button {
                    select(track, nil)
                } label: {
                    Label("Add \(track.title.lowercased())", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(height: laneHeight)
                }
                .buttonStyle(.plain)
                .foregroundStyle(track.tint)
            }
            ForEach(items) { item in
                let width = max(2, position(item.durationMs) - 2)
                Button {
                    select(track, item)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Text(item.title).fixedSize().padding(.horizontal, 8)
                        Image(systemName: item.hasMedia ? track.symbol : "plus").fixedSize()
                        Color.clear
                    }
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(item.hasMedia ? .black : track.tint)
                    .frame(width: width, height: laneHeight - 6)
                    .background(item.hasMedia ? track.tint : StudioColor.raised)
                    .overlay {
                        Rectangle()
                            .strokeBorder(item.hasMedia ? Color.clear : track.tint)
                    }
                    .frame(height: laneHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityValue(
                    "\(Self.timestamp(item.startMs)), \(item.hasMedia ? "clip assigned" : "clip unavailable")"
                )
                .offset(x: position(item.startMs))
            }
        }
        .frame(width: timelineWidth, height: laneHeight)
        .clipped()
    }

    private func position(_ ms: Int) -> CGFloat { CGFloat(ms) / 1_000 * pointsPerSecond }

    static func timestamp(_ milliseconds: Int) -> String {
        let seconds = milliseconds / 1_000
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

private extension TimelineTrack {
    var symbol: String {
        switch self {
        case .video: "film"
        case .overlay: "rectangle.on.rectangle"
        case .templateVoice: "mic"
        case .templateAudio: "music.note"
        case .audio: "waveform"
        }
    }

    var tint: Color {
        switch self {
        case .video: StudioColor.accent
        case .overlay: StudioColor.mint
        case .templateVoice: StudioColor.mint
        case .templateAudio, .audio: StudioColor.amber
        }
    }
}
