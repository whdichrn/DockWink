import Foundation

enum ResolvedLanguage: Equatable {
    case zhHans
    case en
}

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case system
    case zhHans
    case en

    var id: String { rawValue }

    var title: String {
        title(in: L10n.resolved)
    }

    func title(in resolved: ResolvedLanguage) -> String {
        switch self {
        case .system: return resolved == .en ? "System" : "跟随系统"
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    func resolve(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .zhHans:
            return .zhHans
        case .en:
            return .en
        case .system:
            if preferredLanguages.first?.lowercased().hasPrefix("zh") == true {
                return .zhHans
            }
            return .en
        }
    }
}

enum L10n {
    private static let lock = NSLock()
    private static var _currentLanguage: AppLanguage = .system

    static var currentLanguage: AppLanguage {
        get {
            lock.withLock { _currentLanguage }
        }
        set {
            lock.withLock { _currentLanguage = newValue }
        }
    }

    static var resolved: ResolvedLanguage {
        currentLanguage.resolve()
    }

    static func t(_ zh: String, _ en: String, _ language: AppLanguage? = nil) -> String {
        let effective = (language ?? currentLanguage).resolve()
        return effective == .en ? en : zh
    }
}

/// Shared names for settings, menu bar shortcuts and action choices.
extension AppLanguage {
    var enableDockWink: String { L10n.t("启用 DockWink", "Enable DockWink", self) }
    var dockBadges: String { L10n.t("Dock 角标", "Dock Badges", self) }
    var dockClick: String { L10n.t("Dock 点按", "Dock Click", self) }
    var dockPin: String { L10n.t("固定 Dock", "Pin Dock", self) }
    var cmdTab: String { L10n.t("⌘Tab 切换", "⌘Tab", self) }
    var windowMenu: String { L10n.t("窗口菜单", "Window Menu", self) }
    var showWindowMenu: String { L10n.t("显示窗口菜单", "Show Window Menu", self) }
    var appearance: String { L10n.t("外观", "Appearance", self) }
    var diagnostics: String { L10n.t("诊断", "Diagnostics", self) }
}
