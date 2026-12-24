import SwiftUI

/// Every Blackout Animation and warning style as a live miniature.
struct GalleryPage: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    let columns = [GridItem(.adaptive(minimum: 190), spacing: 16, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Animations")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Pick how your screen counts down and switches off.")
                    .foregroundColor(Theme.textSecondary)
            }

            if reduceMotion {
                Card {
                    Text("Reduce Motion is on, so the real blackout will use Fade to Black.")
                        .foregroundColor(Theme.textSecondary)
                }
            }

            SectionLabel("Blackout Animation")
                .padding(.top, 8)
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(Array(BlackoutAnimation.allCases.enumerated()), id: \.element) { index, animation in
                    GalleryTile(
                        title: animation.title,
                        subject: .animation(animation),
                        index: index,
                        reduceMotion: reduceMotion,
                        isSelected: model.animation == animation,
                        locked: animation.needsScreenRecording && !model.hasScreenRecording,
                        select: {
                            model.setAnimation(animation)
                            if animation.needsScreenRecording && !model.hasScreenRecording {
                                model.requestScreenRecording()
                            }
                        },
                        play: { model.preview(model.warningStyle, animation) }
                    )
                }
            }

            SectionLabel("Warning Before Blackout")
                .padding(.top, 16)
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(Array(WarningStyle.allCases.enumerated()), id: \.element) { index, style in
                    GalleryTile(
                        title: style.title,
                        subject: .warning(style),
                        index: index,
                        reduceMotion: reduceMotion,
                        isSelected: model.warningStyle == style,
                        select: { model.setWarningStyle(style) },
                        play: { model.preview(style, model.animation) }
                    )
                }
            }
        }
    }
}

private struct GalleryTile: View {
    let title: String
    let subject: AnimationTileView.Subject
    let index: Int
    let reduceMotion: Bool
    let isSelected: Bool
    var locked = false
    let select: () -> Void
    let play: () -> Void

    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                AnimationTileView(subject: subject, index: index, reduceMotion: reduceMotion)
                    .aspectRatio(1.6, contentMode: .fit)
                    .clipShape(shape)
                    .allowsHitTesting(false)
                    .overlay(
                        shape.strokeBorder(
                            isSelected ? Theme.accent : Theme.cardStroke, lineWidth: isSelected ? 2 : 1
                        )
                    )
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .foregroundColor(isSelected ? Theme.textPrimary : Theme.textSecondary)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(Theme.accent)
                    }
                }
                if locked {
                    Label("Needs Screen Recording", systemImage: "lock.fill")
                        .font(.caption)
                        .foregroundColor(Theme.textTertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locked ? "\(title), needs Screen Recording" : title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select() }
        .accessibilityAction(named: "Play full screen") { play() }
        // A sibling of the select button, not nested inside it.
        .overlay(alignment: .top) {
            Color.clear
                .aspectRatio(1.6, contentMode: .fit)
                .allowsHitTesting(false)
                .overlay(alignment: .bottom) {
                    if hovering {
                        Button(action: play) {
                            Label("Play full screen", systemImage: "play.fill")
                        }
                        .buttonStyle(ThemeButtonStyle(prominent: true))
                        .padding(8)
                        .transition(.opacity)
                    }
                }
        }
        .offset(y: hovering ? -3 : 0)
        .shadow(color: .black.opacity(hovering ? 0.5 : 0), radius: 10, y: 6)
        .animation(Theme.hover, value: hovering)
        .onHover { hovering = $0 }
    }
}
