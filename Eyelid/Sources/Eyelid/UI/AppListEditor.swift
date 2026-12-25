import AppKit
import SwiftUI

/// A list of apps by bundle identifier (or process name), with removal and a
/// menu to add running apps.
struct AppListEditor: View {
    let ids: [String]
    let emptyText: String
    let update: ([String]) -> Void

    @State private var running: [AppItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if ids.isEmpty {
                Text(emptyText)
                    .font(.callout)
                    .foregroundColor(Theme.textTertiary)
            }
            ForEach(uniqueIDs, id: \.self) { id in
                row(id)
            }
            Menu("Add app…") {
                let candidates = running.filter { !ids.contains($0.id) }
                if candidates.isEmpty {
                    Text("No other apps are running")
                }
                ForEach(candidates) { app in
                    Button(app.name) {
                        if !ids.contains(app.id) { update(uniqueIDs + [app.id]) }
                    }
                }
            }
            .themeMenuStyle()
            .fixedSize()
            // Picks up apps opened since the page appeared.
            .onHover { _ in refresh() }
        }
        .onAppear(perform: refresh)
    }

    private var uniqueIDs: [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    private func row(_ id: String) -> some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        var name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
        if url != nil, name.hasSuffix(".app") { name.removeLast(4) }
        return HStack(spacing: 8) {
            Group {
                if let url = url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                } else {
                    Image(systemName: "app.dashed")
                        .resizable()
                        .foregroundColor(Theme.textTertiary)
                }
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
            Text(name)
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 12)
            Button {
                update(uniqueIDs.filter { $0 != id })
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(name)")
        }
    }

    private func refresh() {
        var seen = Set<String>()
        running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> AppItem? in
                guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
                return AppItem(id: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
