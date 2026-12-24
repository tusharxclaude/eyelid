import SwiftUI

/// Status, protected displays, Idle threshold and launch at login.
struct GeneralPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("General")
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)

            StatusHero(status: model.statusModel, isPaused: model.isPaused, togglePaused: { model.togglePaused() })

            SectionLabel("OLED Displays")
                .padding(.top, 10)
            ForEach(model.displays) { display in
                DisplayCard(display: display) { model.toggleDisplay(display.id) }
            }
            if !model.displays.contains(where: \.isSelected) {
                Text("No display is selected, so nothing will black out. Click a display to protect it.")
                    .font(.callout)
                    .foregroundColor(Theme.textTertiary)
            }

            SectionLabel("Behaviour")
                .padding(.top, 10)
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Blackout after")
                        .foregroundColor(Theme.textPrimary)
                    SegmentedChoice(
                        options: AppModel.thresholds,
                        selection: model.threshold,
                        title: { "\(Int($0 / 60)) min" },
                        select: { model.setThreshold($0) }
                    )
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    SwitchRow(title: "Launch at login", isOn: model.launchAtLogin) {
                        model.toggleLaunchAtLogin()
                    }
                }
            }
        }
    }
}

private struct StatusHero: View {
    @ObservedObject var status: StatusModel
    let isPaused: Bool
    let togglePaused: () -> Void

    var body: some View {
        Card {
            HStack(spacing: 16) {
                StatusRing(status: status.status)
                Text(status.status.headline)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundColor(Theme.textPrimary)
                Spacer(minLength: 8)
                Button(isPaused ? "Resume Now" : "Pause for 30 min", action: togglePaused)
                    .buttonStyle(ThemeButtonStyle(prominent: isPaused))
            }
        }
    }
}

private struct DisplayCard: View {
    let display: DisplayItem
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            Card(highlighted: display.isSelected) {
                HStack(spacing: 16) {
                    monitor
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(display.name)
                                .font(.headline)
                                .foregroundColor(Theme.textPrimary)
                            badge
                        }
                        Text(display.resolution)
                            .font(.callout)
                            .foregroundColor(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            .brightness(hovering ? 0.04 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Theme.hover, value: hovering)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(display.isSelected ? .isSelected : [])
    }

    private var monitor: some View {
        VStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(display.isSelected ? Theme.accent.opacity(0.35) : Theme.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(display.isSelected ? Theme.accent : Theme.textTertiary, lineWidth: 1.5)
                )
                .aspectRatio(CGFloat(max(display.aspectRatio, 0.1)), contentMode: .fit)
                .frame(width: 92, height: 46)
            Capsule()
                .fill(Theme.textTertiary)
                .frame(width: 24, height: 3)
        }
        .accessibilityHidden(true)
    }

    private var badge: some View {
        Text(display.isSelected ? "Protected" : "Not protected")
            .font(.caption.weight(.semibold))
            .foregroundColor(display.isSelected ? Theme.accent : Theme.textTertiary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(display.isSelected ? Theme.accent.opacity(0.16) : Theme.cardFill))
    }
}
