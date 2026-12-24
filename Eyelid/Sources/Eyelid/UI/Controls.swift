import SwiftUI

extension AppModel {
    /// Preferences are a value, so a change is a modified copy.
    func change<T>(_ keyPath: WritableKeyPath<Preferences, T>, to value: T) {
        var copy = preferences
        copy[keyPath: keyPath] = value
        updatePreferences(copy)
    }
}

/// "Resume Now" while a Blackout Pause is on; otherwise the default length,
/// with a menu of the others beside it.
struct PauseControl: View {
    @ObservedObject var model: AppModel
    /// Stretches the button across the available width.
    var fill = false

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if model.isPaused {
                    model.resume()
                } else {
                    model.pause(model.preferences.pauseLength)
                }
            } label: {
                Text(model.isPaused ? "Resume Now" : "Pause for \(Self.title(model.preferences.pauseLength))")
                    .frame(maxWidth: fill ? .infinity : nil)
            }
            .buttonStyle(ThemeButtonStyle(prominent: model.isPaused))

            if !model.isPaused {
                lengthMenu
            }
        }
    }

    private var lengthMenu: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Menu {
            ForEach(Preferences.pauseLengths, id: \.self) { length in
                Button(Self.title(length)) { model.pause(length) }
            }
        } label: {
            Image(systemName: "chevron.down")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 28, height: 28)
        .background(shape.fill(Theme.cardFill))
        .overlay(shape.strokeBorder(Theme.cardStroke, lineWidth: 1))
        .accessibilityLabel("Choose pause length")
    }

    private static func title(_ length: TimeInterval) -> String {
        let minutes = Int(length / 60)
        if minutes < 60 { return "\(minutes) min" }
        return minutes == 60 ? "1 hour" : "\(minutes / 60) hours"
    }
}
