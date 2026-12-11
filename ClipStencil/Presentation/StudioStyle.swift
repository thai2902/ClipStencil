import SwiftUI

enum StudioColor {
    static let background = Color(red: 0.06, green: 0.055, blue: 0.09)
    static let surface = Color(red: 0.105, green: 0.095, blue: 0.15)
    static let raised = Color(red: 0.15, green: 0.13, blue: 0.21)
    static let hero = Color(red: 0.19, green: 0.13, blue: 0.30)
    static let line = Color(red: 0.31, green: 0.27, blue: 0.39)
    static let selected = Color(red: 0.28, green: 0.21, blue: 0.43)
    static let recording = Color(red: 0.28, green: 0.12, blue: 0.17)
    static let muted = Color(red: 0.71, green: 0.68, blue: 0.78)
    static let accent = Color(red: 0.79, green: 0.70, blue: 1)
    static let ink = Color(red: 0.13, green: 0.08, blue: 0.22)
    static let mint = Color(red: 0.54, green: 0.91, blue: 0.79)
    static let amber = Color(red: 1, green: 0.79, blue: 0.55)
}

extension View {
    func studioCard(fill: Color = StudioColor.surface) -> some View {
        background(fill)
            .overlay {
                Rectangle().strokeBorder(StudioColor.line)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }

    func studioNavigation() -> some View {
        toolbarBackground(StudioColor.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    func studioForm() -> some View {
        scrollContentBackground(.hidden)
            .background(StudioColor.background.ignoresSafeArea())
            .studioNavigation()
    }
}

extension ToolbarContent {
    @ToolbarContentBuilder
    func studioToolbarItem() -> some ToolbarContent {
        if #available(iOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

struct StudioButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(minHeight: 44)
            .foregroundStyle(prominent ? StudioColor.ink : StudioColor.accent)
            .background(prominent ? StudioColor.accent : StudioColor.raised)
            .contentShape(Rectangle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.76 : 1) : 0.40)
    }
}

struct StudioGlyph: View {
    let symbol: String
    var tint = StudioColor.accent

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 42, height: 42)
            .background(StudioColor.raised)
            .accessibilityHidden(true)
    }
}

struct StudioRow: View {
    let title: String
    let symbol: String
    var detail: String? = nil
    var tint = StudioColor.accent

    var body: some View {
        HStack(spacing: 12) {
            StudioGlyph(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(.primary)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(StudioColor.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(StudioColor.muted)
                .accessibilityHidden(true)
        }
        .padding(12)
        .studioCard()
        .contentShape(Rectangle())
    }
}

struct StudioPageHeader: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioGlyph(symbol: symbol)
            Text(title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(StudioColor.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
