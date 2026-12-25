import SwiftUI

/// Status, protected displays, behaviour and screen time saved.
struct GeneralPage: View {
    @ObservedObject var model: AppModel

    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("General")
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)

            StatusHero(status: model.statusModel, model: model)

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
                    if model.isLaunchAtLoginRefused {
                        HStack {
                            Text("macOS didn't allow this. In Login Items, remove any old OLEDGuard or Eyelid entry, then try again.")
                                .font(.callout)
                                .foregroundColor(Theme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 12)
                            Button("Open Login Items") { model.openLoginItems() }
                                .themeButtonStyle()
                        }
                    }
                    SwitchRow(
                        title: "Shortcut to black out now (\(GlobalHotKey.title))",
                        isOn: model.preferences.blackoutShortcutEnabled
                    ) {
                        model.change(\.blackoutShortcutEnabled, to: !model.preferences.blackoutShortcutEnabled)
                    }
                    if model.isShortcutUnavailable {
                        Text("Another app is using this shortcut.")
                            .font(.callout)
                            .foregroundColor(Theme.textTertiary)
                    }
                    SwitchRow(title: "Show a drifting clock while blacked out", isOn: model.preferences.showClock) {
                        model.change(\.showClock, to: !model.preferences.showClock)
                    }
                    Text("The clock keeps a few pixels lit.")
                        .font(.callout)
                        .foregroundColor(Theme.textTertiary)
                }
            }

            SectionLabel("Screen Time Saved")
                .padding(.top, 10)
            ScreenTimeCard(week: model.blackoutWeek, total: model.blackoutTotal)

            if model.canUpdate {
                SectionLabel("Updates")
                    .padding(.top, 10)
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        SwitchRow(title: "Check for updates automatically", isOn: model.checksForUpdates) {
                            model.toggleUpdateChecks()
                        }
                        HStack {
                            Text("Eyelid \(Self.version)")
                                .foregroundColor(Theme.textSecondary)
                            Spacer()
                            Button("Check Now") { model.checkForUpdates() }
                                .themeButtonStyle()
                        }
                    }
                }
            }
        }
    }
}

private struct StatusHero: View {
    @ObservedObject var status: StatusModel
    let model: AppModel

    var body: some View {
        Card {
            HStack(spacing: 16) {
                StatusRing(status: status.status)
                Text(status.status.headline)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundColor(Theme.textPrimary)
                Spacer(minLength: 8)
                PauseControl(model: model)
            }
        }
    }
}

private struct ScreenTimeCard: View {
    let week: [DaySeconds]
    let total: TimeInterval

    private let barHeight: CGFloat = 48

    var body: some View {
        Card {
            if total <= 0 {
                Text("Nothing yet. Time your screen spends blacked out will add up here.")
                    .font(.callout)
                    .foregroundColor(Theme.textSecondary)
            } else {
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.duration(total))
                            .font(.title2.weight(.semibold).monospacedDigit())
                            .foregroundColor(Theme.textPrimary)
                        Text("Blacked out in total")
                            .font(.callout)
                            .foregroundColor(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                    bars
                }
            }
        }
    }

    private var bars: some View {
        let longest = max(week.map(\.seconds).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(week) { entry in
                VStack(spacing: 4) {
                    Capsule()
                        .fill(entry.seconds > 0 ? Theme.accent : Theme.cardStroke)
                        .frame(width: 8, height: max(3, barHeight * CGFloat(entry.seconds / longest)))
                        .frame(height: barHeight, alignment: .bottom)
                    Text(entry.day.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2)
                        .foregroundColor(Theme.textTertiary)
                }
                .frame(width: 18)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(entry.day.formatted(.dateTime.weekday(.wide))): \(Self.duration(entry.seconds))"
                )
            }
        }
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        if minutes == 0 { return seconds > 0 ? "Under a minute" : "0 min" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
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
