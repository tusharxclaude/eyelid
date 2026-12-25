import SwiftUI

/// Colours and metrics shared by the settings window and the panel. Dark only.
enum Theme {
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.68)
    static let textTertiary = Color.white.opacity(0.42)
    static let cardFill = Color.white.opacity(0.055)
    static let cardStroke = Color.white.opacity(0.10)
    static let divider = Color.white.opacity(0.07)
    static let background = Color(red: 0.045, green: 0.038, blue: 0.035)
    static let accent = Color(red: 0.93, green: 0.63, blue: 0.33)
    /// The accent, dark enough for the white labels of system controls.
    static let accentFill = Color(red: 0.66, green: 0.39, blue: 0.14)
    static let plum = Color(red: 0.45, green: 0.22, blue: 0.45)
    /// Rounder on macOS 26 and later, to sit well inside its rounder windows.
    static let cardRadius: CGFloat = {
        if #available(macOS 26, *) { return 16 }
        return 10
    }()
    static let hover = Animation.easeOut(duration: 0.15)
}

/// The warm, static canvas behind the settings window.
struct Backdrop: View {
    var body: some View {
        ZStack {
            Theme.background
            RadialGradient(
                colors: [Theme.accent.opacity(0.14), .clear],
                center: .topLeading, startRadius: 0, endRadius: 560
            )
            RadialGradient(
                colors: [Theme.plum.opacity(0.12), .clear],
                center: .bottomTrailing, startRadius: 0, endRadius: 520
            )
        }
    }
}

/// A group of settings. A plain fill, never glass: Liquid Glass is for
/// controls and navigation that float above content like this.
struct Card<Content: View>: View {
    var highlighted = false
    @ViewBuilder var content: Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Theme.cardFill))
            .overlay(shape.strokeBorder(stroke, lineWidth: 1))
    }

    private var stroke: Color {
        if highlighted { return Theme.accent.opacity(contrast == .increased ? 1 : 0.55) }
        return contrast == .increased ? Theme.textTertiary : Theme.cardStroke
    }
}

struct SectionLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        label
            .foregroundColor(Theme.accent.opacity(0.85))
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var label: some View {
        if #available(macOS 26, *) {
            Text(text)
                .font(.callout.weight(.semibold))
        } else {
            Text(text)
                .font(.caption.weight(.semibold))
                .kerning(1.1)
                .textCase(.uppercase)
        }
    }
}

extension View {
    /// The app's button look: the system's own on macOS 26 and later, where
    /// it matches Liquid Glass, and `ThemeButtonStyle` before that.
    @ViewBuilder func themeButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent {
                buttonStyle(.borderedProminent)
                    .tint(Theme.accentFill)
                    .controlSize(.large)
            } else {
                buttonStyle(.bordered)
                    .controlSize(.large)
            }
        } else {
            buttonStyle(ThemeButtonStyle(prominent: prominent))
        }
    }

    /// `themeButtonStyle` for a menu. Menus keep their default look before
    /// macOS 26.
    @ViewBuilder func themeMenuStyle() -> some View {
        if #available(macOS 26, *) {
            menuStyle(.button).themeButtonStyle()
        } else {
            self
        }
    }

    /// For a button floating over a picture, the one place in the content
    /// that calls for glass.
    @ViewBuilder func floatingButtonStyle() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(ThemeButtonStyle(prominent: true))
        }
    }
}

private struct ThemeButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, prominent: prominent)
    }

    private struct HoverBody: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            configuration.label
                .font(.callout.weight(.medium))
                .foregroundColor(prominent ? Theme.background : Theme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(prominent ? Color.clear : Theme.cardStroke, lineWidth: 1))
                .contentShape(shape)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(Theme.hover, value: hovering)
                .animation(Theme.hover, value: configuration.isPressed)
                .onHover { hovering = $0 }
        }

        private var fill: Color {
            if prominent { return Theme.accent.opacity(hovering ? 1 : 0.9) }
            return Color.white.opacity(hovering ? 0.11 : 0.055)
        }
    }
}

/// A row of mutually exclusive choices.
struct SegmentedChoice<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    let select: (Value) -> Void

    var body: some View {
        if #available(macOS 26, *) {
            Picker("", selection: Binding(get: { selection }, set: select)) {
                ForEach(options, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            .buttonSizing(.flexible)
            .tint(Theme.accentFill)
        } else {
            legacy
        }
    }

    private var legacy: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    select(option)
                } label: {
                    Text(title(option))
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundColor(selected ? Theme.background : Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? Theme.accent : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.cardFill))
        .animation(Theme.hover, value: selection)
    }
}

/// A label with an amber switch at the trailing edge.
struct SwitchRow: View {
    let title: String
    let isOn: Bool
    let toggle: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .foregroundColor(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            Spacer(minLength: 12)
            Toggle(title, isOn: Binding(get: { isOn }, set: { _ in toggle() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Theme.accent)
        }
    }
}

/// Countdown ring around an icon for what the app is doing.
struct StatusRing: View {
    let status: ProtectionStatus
    var size: CGFloat = 64

    var body: some View {
        let line = max(2, size / 14)
        ZStack {
            Circle().stroke(Theme.cardStroke, lineWidth: line)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(status.fractionLeft ?? 0, 0), 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: symbol)
                .font(.system(size: size * 0.34, weight: .medium))
                .foregroundColor(tint)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var tint: Color {
        switch status.kind {
        case .paused, .noDisplay: return Theme.textTertiary
        default: return Theme.accent
        }
    }

    private var symbol: String {
        switch status.kind {
        case .watching: return "shield.lefthalf.filled"
        case .warning: return "timer"
        case .blackedOut: return "moon.fill"
        case .paused: return "pause.fill"
        case .exempt: return "mic.fill"
        case .exemptByApp: return "play.rectangle.fill"
        case .noDisplay: return "exclamationmark.triangle"
        }
    }
}
