import SwiftUI

/// The menu bar panel.
struct PanelView: View {
    @ObservedObject var model: AppModel
    /// Closes the popover before something else takes over the screen.
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelStatus(status: model.statusModel)

            PauseControl(model: model, fill: true)

            divider

            if !model.displays.isEmpty {
                SectionLabel("OLED Displays")
                ForEach(model.displays) { display in
                    SwitchRow(title: display.name, isOn: display.isSelected) {
                        model.toggleDisplay(display.id)
                    }
                }
                divider
            }

            Button {
                close()
                model.openSettings(.animations)
            } label: {
                HStack {
                    Text("Animation")
                        .foregroundColor(Theme.textSecondary)
                    Spacer()
                    Text(model.animation.title)
                        .foregroundColor(Theme.textPrimary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(Theme.textTertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Button {
                    close()
                    model.preview(model.warningStyle, model.animation)
                } label: {
                    Text("Preview")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityLabel("Preview blackout")

                Button {
                    close()
                    model.blackOutNow()
                } label: {
                    Text("Black out now")
                        .frame(maxWidth: .infinity)
                }
            }
            .themeButtonStyle()

            divider

            if let version = model.pendingUpdate {
                Button("Update to Eyelid \(version)…") {
                    close()
                    model.checkForUpdates()
                }
                .buttonStyle(.plain)
                .foregroundColor(Theme.accent)
            }

            HStack {
                Button("Settings…") {
                    close()
                    model.openSettings(.general)
                }
                Spacer()
                Button("Quit") {
                    model.quit()
                }
            }
            .buttonStyle(.plain)
            .foregroundColor(Theme.textSecondary)
        }
        .padding(14)
        .frame(width: 280)
        .background(background)
        .preferredColorScheme(.dark)
    }

    /// The popover is glass on macOS 26 and later. This only dims it, as the
    /// amber and the dimmer text would be lost over a bright wallpaper.
    @ViewBuilder private var background: some View {
        if #available(macOS 26, *) {
            Theme.background.opacity(0.6).ignoresSafeArea()
        } else {
            Theme.background
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.divider).frame(height: 1)
    }
}

private struct PanelStatus: View {
    @ObservedObject var status: StatusModel

    var body: some View {
        HStack(spacing: 10) {
            StatusRing(status: status.status, size: 34)
            Text(status.status.headline)
                .font(.headline.monospacedDigit())
                .foregroundColor(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
