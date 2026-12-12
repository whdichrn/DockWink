import AppKit
import SwiftUI

// A System preview follows the application, even when Settings forces a different mode.
private struct PreviewScheme: ViewModifier {
    let mode: AppAppearanceMode
    @State private var systemAppearance = NSApp.effectiveAppearance

    func body(content: Content) -> some View {
        let dark = systemAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        content
            .environment(\.colorScheme, mode.preferredColorScheme ?? (dark ? .dark : .light))
            .onReceive(NSApp.publisher(for: \.effectiveAppearance)) { systemAppearance = $0 }
    }
}

extension View {
    func previewScheme(_ mode: AppAppearanceMode) -> some View {
        modifier(PreviewScheme(mode: mode))
    }
}

struct WindowMenuPreview: View {
    @Environment(\.displayScale) private var scale
    @StateObject private var state: WindowMenuState

    init(language: AppLanguage) {
        // Only identity is used. No window is queried or controlled by this preview.
        _state = StateObject(wrappedValue: WindowMenuState(windows: [
            WindowRecord(element: AXUIElementCreateApplication(1), title: L10n.t("项目笔记", "Project Notes", language),
                         minimized: false, isMain: true),
            WindowRecord(element: AXUIElementCreateApplication(2), title: L10n.t("周报草稿", "Weekly Draft", language),
                         minimized: true)
        ]))
    }

    var body: some View {
        let size = WindowMenuMetrics.size(name: "DockWink", windows: state.windows, scale: scale)
        WindowMenuView(
            name: "DockWink", appIcon: AppArtwork.appIcon, state: state, inWindowBackdrop: true,
            choose: { _ in }, activateAll: { _ in }, minimizeAll: { _ in }, closeAll: {},
            toggleMinimize: { _, _ in }, closeWindow: { _, _ in }
        )
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}

struct BadgePreview: View {
    let preferences: AppPreferences
    @Environment(\.displayScale) private var scale

    var body: some View {
        let counts = WindowCounts(minimized: 1, total: 3)
        let metrics = BadgeMetrics.make(counts: counts, tileSide: 50, scale: scale,
                                        size: preferences.appearance.size, visibilityMode: preferences.badgeVisibility)
        Image(nsImage: AppArtwork.appIcon)
            .resizable()
            .frame(width: 50, height: 50)
            .overlay(alignment: .bottomTrailing) {
                CountBadge(counts: counts, metrics: metrics, appearance: preferences.appearance,
                           appearanceMode: preferences.badgeAppearanceMode, visibilityMode: preferences.badgeVisibility,
                           inWindowBackdrop: true)
                    .offset(x: -4, y: -4)
            }
            .accessibilityHidden(true)
    }
}
