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
        if #available(macOS 26, *) {
            splitView
        } else {
            legacy
        }
    }

    /// The system's split view, whose sidebar is glass over the backdrop.
    @available(macOS 26, *)
    private var splitView: some View {
        NavigationSplitView {
            List(selection: $router.page) {
                ForEach(SettingsPage.allCases) { item in
                    Label(item.title, systemImage: item.icon)
                        .listItemTint(Theme.accent)
                        .tag(item)
                }
            }
            .safeAreaInset(edge: .top, alignment: .leading) {
                brand
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
            }
            .safeAreaInset(edge: .bottom, alignment: .leading) {
                version.padding(16)
            }
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(210)
        } detail: {
            ScrollView {
                page
                    .padding(.horizontal, 32)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            .id(router.page)
            .background(Backdrop().ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
    }

    private var legacy: some View {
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
            brand
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            ForEach(SettingsPage.allCases) { item in
                SidebarRow(page: item, isSelected: router.page == item) { router.page = item }
            }
            Spacer()
            version.padding(.horizontal, 10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 48)
        .padding(.bottom, 14)
    }

    private var brand: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            Text("Eyelid")
                .font(.title3.weight(.bold))
                .foregroundColor(Theme.textPrimary)
        }
    }

    @ViewBuilder private var version: some View {
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            Text("Version \(version)")
                .font(.caption)
                .foregroundColor(Theme.textTertiary)
        }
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
