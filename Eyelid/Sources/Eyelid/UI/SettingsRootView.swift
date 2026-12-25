import SwiftUI

/// Which page the settings window shows.
final class SettingsRouter: ObservableObject {
    @Published var page: SettingsPage = .general
}

/// Sidebar plus scrolling detail.
struct SettingsRootView: View {
    let model: AppModel
    @ObservedObject var router: SettingsRouter

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 210)
            Rectangle()
                .fill(Theme.divider)
                .frame(width: 1)
            ScrollView {
                page
                    .padding(.horizontal, 32)
                    .padding(.top, 36)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            // A fresh scroll position for each page.
            .id(router.page)
        }
        .background(Backdrop())
        // The window has a full-size content view; the padding above and in
        // the sidebar clears the traffic lights.
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var page: some View {
        switch router.page {
        case .general: GeneralPage(model: model)
        case .animations: GalleryPage(model: model)
        case .protection: ProtectionPage(model: model)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                Text("Eyelid")
                    .font(.title3.weight(.bold))
                    .foregroundColor(Theme.textPrimary)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
            ForEach(SettingsPage.allCases) { item in
                SidebarRow(page: item, isSelected: router.page == item) { router.page = item }
            }
            Spacer()
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("Version \(version)")
                    .font(.caption)
                    .foregroundColor(Theme.textTertiary)
                    .padding(.horizontal, 10)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 48)
        .padding(.bottom, 14)
    }
}

private extension SettingsPage {
    var title: String {
        switch self {
        case .general: return "General"
        case .animations: return "Animations"
        case .protection: return "Protection"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .animations: return "sparkles"
        case .protection: return "shield"
        }
    }
}

private struct SidebarRow: View {
    let page: SettingsPage
    let isSelected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: select) {
            HStack(spacing: 10) {
                Image(systemName: page.icon)
                    .foregroundColor(isSelected ? Theme.accent : Theme.textSecondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(page.title)
                    .foregroundColor(isSelected ? Theme.textPrimary : Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(shape.fill(isSelected ? Theme.accent.opacity(0.14) : (hovering ? Theme.cardFill : Color.clear)))
            .overlay(shape.strokeBorder(isSelected ? Theme.accent.opacity(0.35) : Color.clear, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(Theme.hover, value: hovering)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
