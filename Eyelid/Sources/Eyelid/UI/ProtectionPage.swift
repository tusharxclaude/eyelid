import SwiftUI

/// Static area dimming, the menu bar cover and the video exemption.
struct ProtectionPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Protection")
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)

            SectionLabel("Static areas")
                .padding(.top, 4)
            staticAreas

            SectionLabel("Menu bar")
                .padding(.top, 10)
            menuBar

            SectionLabel("Video")
                .padding(.top, 10)
            video
        }
    }

    private var staticAreas: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SwitchRow(title: "Dim areas that don't change", isOn: model.preferences.dimStaticAreas) {
                    let turningOn = !model.preferences.dimStaticAreas
                    model.change(\.dimStaticAreas, to: turningOn)
                    if turningOn && !model.hasScreenRecording { model.requestScreenRecording() }
                }
                caption("Bright areas that stay the same ease down, and return when they change or the pointer comes near.")

                if !model.hasScreenRecording {
                    divider
                    Text("This needs Screen Recording, to see which areas stay the same.")
                        .foregroundColor(Theme.textPrimary)
                    caption("You may need to reopen the app after allowing it. Pictures are only read in memory, never saved.")
                    Button("Allow Screen Recording…") { model.requestScreenRecording() }
                        .buttonStyle(ThemeButtonStyle(prominent: true))
                }

                if model.preferences.dimStaticAreas {
                    divider
                    Text("Strength")
                        .foregroundColor(Theme.textPrimary)
                    SegmentedChoice(
                        options: Preferences.dimStrengths,
                        selection: model.preferences.staticDimStrength,
                        title: { "\(Int(($0 * 100).rounded()))%" },
                        select: { model.change(\.staticDimStrength, to: $0) }
                    )
                    Text("Dim after")
                        .foregroundColor(Theme.textPrimary)
                    SegmentedChoice(
                        options: Preferences.dimDelays,
                        selection: model.preferences.staticDimDelay,
                        title: { "\(Int($0 / 60)) min" },
                        select: { model.change(\.staticDimDelay, to: $0) }
                    )
                    divider
                    Text("Never dim")
                        .foregroundColor(Theme.textPrimary)
                    AppListEditor(
                        ids: model.preferences.staticDimExcludedApps,
                        emptyText: "No apps are excluded.",
                        update: { model.change(\.staticDimExcludedApps, to: $0) }
                    )
                }
            }
        }
    }

    private var menuBar: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SegmentedChoice(
                    options: MenuBarCover.allCases,
                    selection: model.preferences.menuBarCover,
                    title: { $0.title },
                    select: { model.change(\.menuBarCover, to: $0) }
                )
                caption("Covers the menu bar on protected displays. Move the pointer there to use it.")
            }
        }
    }

    private var video: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SwitchRow(
                    title: "Don't black out while an app keeps the display on",
                    isOn: model.preferences.exemptVideo
                ) {
                    model.change(\.exemptVideo, to: !model.preferences.exemptVideo)
                }
                caption("For films, slides and calls.")

                if model.preferences.exemptVideo {
                    ForEach(model.keepAwakeApps.filter { !model.preferences.videoIgnoredApps.contains($0.id) }) { app in
                        HStack {
                            Text("\(app.name) is keeping the display on")
                                .foregroundColor(Theme.textPrimary)
                            Spacer(minLength: 12)
                            Button("Ignore") { ignore(app.id) }
                                .buttonStyle(ThemeButtonStyle())
                                .accessibilityLabel("Ignore \(app.name)")
                        }
                    }
                    divider
                    Text("Ignored apps")
                        .foregroundColor(Theme.textPrimary)
                    AppListEditor(
                        ids: model.preferences.videoIgnoredApps,
                        emptyText: "No apps are ignored.",
                        update: { model.change(\.videoIgnoredApps, to: $0) }
                    )
                }
            }
        }
    }

    private func ignore(_ id: String) {
        let ignored = model.preferences.videoIgnoredApps
        guard !ignored.contains(id) else { return }
        model.change(\.videoIgnoredApps, to: ignored + [id])
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundColor(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var divider: some View {
        Rectangle().fill(Theme.divider).frame(height: 1)
    }
}
