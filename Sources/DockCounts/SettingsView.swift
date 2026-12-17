import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var controller: AppController
    @State private var confirmReset = false
    @State private var showPrivacy = false
    @State private var confirmClear = false

    var body: some View {
        let lang = controller.preferences.language
        VStack(spacing: 0) {
            tabBar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                switch controller.settingsTab {
                case .general: generalTab
                case .dock: dockTab
                case .cmdTab: cmdTabTab
                case .appearance: appearanceTab
                case .about: aboutTab
                }
                if controller.settingsTab != .about {
                    HStack {
                        Text(L10n.t("更改即时生效并保存", "Changes take effect immediately", lang))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.t("还原默认设置…", "Reset Defaults…", lang)) { confirmReset = true }
                    }
                    .padding(.top, 12)
                    .padding(.horizontal, 4)
                }
            }
            .padding(14)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog(
            L10n.t("恢复默认功能与外观设置？", "Reset all settings to defaults?", lang),
            isPresented: $confirmReset,
            titleVisibility: .visible
        ) {
            Button(L10n.t("恢复默认设置", "Reset Defaults", lang)) { controller.restoreDefaults() }
            Button(L10n.t("取消", "Cancel", lang), role: .cancel) {}
        } message: {
            Text(L10n.t("开机启动由系统登录项单独管理，不会随此操作改变。", "Login item status is managed by macOS and will not change.", lang))
        }
        .onChange(of: controller.settingsTab) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.trusted) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.minimizeToApplication) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.login.state) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.preferences.badgesEnabled) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.preferences.badgeWindowScope) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.badgeWindowScopesAvailable) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.preferences.dockPinEnabled) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.connectedDisplays) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.dockOrientation) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.currentDockDisplayID) { _, _ in scheduleResize(animated: true) }
        .onChange(of: controller.preferences.language) { _, _ in scheduleResize(animated: true) }
    }

    private func scheduleResize(animated: Bool) {
        DispatchQueue.main.async {
            controller.resizeSettingsWindow(animated: animated)
        }
    }

    private var tabBar: some View {
        let lang = controller.preferences.language
        return HStack(spacing: 6) {
            tabButton(.general, title: L10n.t("通用", "General", lang), symbol: "gearshape")
            tabButton(.dock, title: "Dock", symbol: "dock.rectangle")
            tabButton(.cmdTab, title: "⌘Tab", symbol: "keyboard")
            tabButton(.appearance, title: lang.appearance, symbol: "circle.lefthalf.filled")
            tabButton(.about, title: L10n.t("关于", "About", lang), symbol: "info.circle")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func tabButton(_ tab: SettingsTab, title: String, symbol: String) -> some View {
        let selected = controller.settingsTab == tab
        return Button {
            controller.settingsTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                Text(title)
                    .lineLimit(1)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(tab.rawValue)")
    }

    private var generalTab: some View {
        let lang = controller.preferences.language
        let resolved = lang.resolve()
        return VStack(alignment: .leading, spacing: 11) {
            SettingsCard {
                HStack(spacing: 12) {
                    Image(nsImage: AppArtwork.appIcon)
                        .resizable()
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("DockWink")
                            .font(.system(size: 14.5, weight: .bold))
                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusColor)
                                .frame(width: 7, height: 7)
                            Text(controller.message)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Toggle(lang.enableDockWink, isOn: $controller.preferences.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("master-enabled")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            SettingsCard(title: L10n.t("启动与系统状态", "Startup & System", lang)) {
                SettingsRow {
                    Text(L10n.t("界面语言", "Language", lang))
                    Spacer()
                    Picker(L10n.t("界面语言", "Language", lang), selection: $controller.preferences.language) {
                        ForEach(AppLanguage.allCases) { item in
                            Text(item.title(in: resolved)).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 236)
                    .accessibilityIdentifier("app-language")
                }
                SettingsDivider()
                LoginItemRow(login: controller.login, language: lang)
                SettingsDivider()
                SettingsRow {
                    Label(
                        controller.trusted
                            ? L10n.t("辅助功能已授权", "Accessibility permission granted", lang)
                            : L10n.t("需要辅助功能权限", "Accessibility permission required", lang),
                        systemImage: controller.trusted ? "checkmark.circle.fill" : "lock.circle.fill"
                    )
                    .foregroundStyle(controller.trusted ? Color.primary : Color.orange)
                    Spacer()
                    if !controller.trusted {
                        Button(L10n.t("授权辅助功能…", "Grant Access…", lang), action: controller.requestPermission)
                    }
                }
                SettingsDivider()
                SettingsRow {
                    Label(
                        controller.minimizeToApplication
                            ? L10n.t("已开启“将窗口最小化至应用程序图标”", "“Minimize windows into application icon” is on", lang)
                            : L10n.t("建议开启“将窗口最小化至应用程序图标”", "Enable “Minimize windows into application icon”", lang),
                        systemImage: controller.minimizeToApplication ? "checkmark.circle.fill" : "info.circle"
                    )
                    .foregroundStyle(controller.minimizeToApplication ? Color.primary : Color.secondary)
                    Spacer()
                    if !controller.minimizeToApplication {
                        Button(L10n.t("前往设置", "Open Settings", lang)) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
                        }
                    }
                }
            }
            SettingsCard(title: lang.diagnostics) {
                SettingsRow {
                    Toggle(L10n.t("记录本机日志", "Local logs", lang), isOn: $controller.preferences.diagnosticsEnabled)
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("diagnostic-logging")
                    Spacer()
                    Button(L10n.t("打开文件夹", "Open Folder", lang)) { manageLogs(clear: false) }
                    Button(L10n.t("清除…", "Clear…", lang)) { confirmClear = true }
                        .confirmationDialog(L10n.t("清除所有诊断日志？", "Clear all diagnostic logs?", lang),
                                            isPresented: $confirmClear, titleVisibility: .visible) {
                            Button(L10n.t("清除", "Clear", lang), role: .destructive) { manageLogs(clear: true) }
                        }
                }
                Text(L10n.t("记录应用标识、窗口数量和操作结果。最多保留 7 天和 20 MB。",
                            "Logs app IDs, counts and action results. Keeps up to 7 days and 20 MB.", lang))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
        }
    }

    private func manageLogs(clear: Bool) {
        DiagnosticLog.shared.manage(clear: clear) { result in
            switch result {
            case .success(let folder):
                if !clear { NSWorkspace.shared.open(folder) }
            case .failure(let error):
                NSApp.presentError(error)
            }
        }
    }

    private func toggleRow(_ title: String, _ value: Binding<Bool>, id: String, symbol: String? = nil) -> some View {
        SettingsRow {
            if let symbol {
                Label(title, systemImage: symbol).fontWeight(.semibold)
            } else {
                Text(title)
            }
            Spacer()
            Toggle(title, isOn: value)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier(id)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
    }

    private var dockTab: some View {
        let lang = controller.preferences.language
        let prefs = controller.preferences
        return VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                toggleRow(lang.dockBadges, $controller.preferences.badgesEnabled, id: "badges-enabled", symbol: "app.badge")
                SettingsDivider()
                Group {
                    SettingsRow {
                        let title = L10n.t("总窗口数", "Total Count", lang)
                        Text(title)
                        Spacer()
                        Picker(title, selection: $controller.preferences.badgeVisibility) {
                            ForEach(BadgeVisibilityMode.allCases) { mode in
                                Text(mode.title(in: lang)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 246)
                        .accessibilityIdentifier("badge-visibility")
                    }
                    hint(L10n.t("始终显示已最小化的数量。选择“自动”时，全部最小化后隐藏总数。",
                                "The minimized count stays visible. Auto hides the total when all windows are minimized.", lang))
                    SettingsDivider()
                    SettingsRow {
                        let title = L10n.t("统计范围", "Count Scope", lang)
                        Text(title)
                        Spacer()
                        Picker(title, selection: $controller.preferences.badgeWindowScope) {
                            ForEach(BadgeWindowScope.allCases) { scope in
                                Text(scope.title(in: lang)).tag(scope)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 190)
                        .accessibilityIdentifier("badge-window-scope")
                    }
                }
                .disabled(!prefs.badgesEnabled)
                if prefs.badgesEnabled && !controller.badgeWindowScopesAvailable {
                    hint(L10n.t("暂时无法读取桌面归属，正在统计应用提供的窗口。",
                                "Desktop information is unavailable. Counting the windows reported by each app.", lang))
                } else {
                    hint(prefs.badgeWindowScope.summary(in: lang))
                }
            }
            SettingsCard {
                toggleRow(lang.dockClick, $controller.preferences.dockClickEnabled, id: "window-selection-enabled", symbol: "cursorarrow.click")
                SettingsDivider()
                Group {
                    toggleRow(lang.showWindowMenu, $controller.preferences.dockClickShowsWindowMenu, id: "dock-show-window-menu")
                    Group {
                        SettingsRow {
                            let title = L10n.t("显示条件", "Show For", lang)
                            Text(title)
                            Spacer()
                            Picker(title, selection: $controller.preferences.triggerMode) {
                                ForEach(WindowTriggerMode.allCases) { mode in
                                    Text(mode.title(in: lang)).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 268)
                            .accessibilityIdentifier("window-trigger-mode")
                        }
                        SettingsRow {
                            let title = L10n.t("菜单打开时再次点按图标", "Click Icon Again While Menu Is Open", lang)
                            Text(title)
                            Spacer()
                            Picker(title, selection: $controller.preferences.secondClickRunsNativeAction) {
                                Text(L10n.t("系统默认", "System Default", lang)).tag(true)
                                Text(L10n.t("仅收起菜单", "Dismiss Menu", lang)).tag(false)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 190)
                            .accessibilityIdentifier("second-click-native-action")
                        }
                    }
                    .padding(.leading, 18)
                    .disabled(!prefs.dockClickShowsWindowMenu)
                    SettingsDivider()
                    toggleRow(L10n.t("最小化前台应用的唯一窗口", "Minimize Active Single Window", lang),
                              $controller.preferences.minimizeActiveSingleWindow, id: "minimize-active-single-window")
                    hint(L10n.t("开启后，点按前台应用的 Dock 图标会优先最小化其唯一窗口。",
                                "When enabled, this takes priority over showing the Window Menu.", lang))
                }
                .disabled(!prefs.dockClickEnabled)
            }
            SettingsCard {
                toggleRow(lang.dockPin, $controller.preferences.dockPinEnabled, id: "dock-pin-enabled", symbol: "pin")
                SettingsDivider()
                Group {
                    SettingsRow {
                        let title = L10n.t("固定显示器", "Pinned Display", lang)
                        Text(title)
                        Spacer()
                        Picker(title, selection: $controller.preferences.dockPinTarget) {
                            Text(L10n.t("主显示器", "Primary Display", lang))
                                .tag(DockPinTarget.primary)
                            ForEach(controller.connectedDisplays) { display in
                                let label = display.isPrimary
                                    ? "\(display.fingerprint.name)\(L10n.t("（主）", " (Primary)", lang))"
                                    : display.fingerprint.name
                                Text(label).tag(DockPinTarget.display(display.fingerprint))
                            }
                            if case .display(let fp) = prefs.dockPinTarget,
                               DockPinDisplay.resolve(target: prefs.dockPinTarget, in: controller.connectedDisplays) == nil {
                                Text("\(fp.name)\(L10n.t("（未连接）", " (Disconnected)", lang))")
                                    .tag(DockPinTarget.display(fp))
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 200)
                        .accessibilityIdentifier("dock-pin-target")
                    }
                    SettingsDivider()
                    toggleRow(
                        L10n.t("按住 ⌥ 移至其他屏幕底部以重新固定", "Hold ⌥ at another screen’s bottom to move & re-pin", lang),
                        $controller.preferences.dockPinMoveWithOption,
                        id: "dock-pin-move-option"
                    )
                }
                .disabled(!prefs.dockPinEnabled)
                hint(dockPinHint(lang: lang, moveWithOption: prefs.dockPinMoveWithOption))
            }
        }
    }

    private func dockPinHint(lang: AppLanguage, moveWithOption: Bool) -> String {
        switch controller.dockPinStatus {
        case .disabled:
            return L10n.t(
                "在多显示器下防止光标碰到其他屏幕底部时误触发 Dock 切换。",
                "Prevents the Dock from jumping when the pointer touches another screen’s bottom edge.",
                lang
            )
        case .singleDisplay:
            return L10n.t(
                "当前仅连接 1 台显示器，连接多台显示器后自动生效。",
                "Only 1 display connected. Takes effect automatically with multiple displays.",
                lang
            )
        case .unsupportedOrientation:
            return L10n.t(
                "仅在 Dock 位于屏幕底部时生效（左/右侧 Dock 已由系统原生固定）。",
                "Only applies when the Dock is at the bottom (left/right Docks are already pinned by macOS).",
                lang
            )
        case .targetDisconnected(let name):
            return L10n.t(
                "目标显示器“\(name)”未连接，已暂停固定；重新连接后恢复。",
                "Target display “\(name)” is disconnected. Pinning is paused until it reconnects.",
                lang
            )
        case .active(let targetName, let otherName):
            if let otherName {
                return L10n.t(
                    "Dock 当前位于“\(otherName)”，将光标移至“\(targetName)”底部即可移过去并固定。",
                    "Dock is currently on “\(otherName)”. Move the pointer to the bottom of “\(targetName)” to move and pin it there.",
                    lang
                )
            }
            if moveWithOption {
                return L10n.t(
                    "已固定在“\(targetName)”。按住 ⌥ 将光标移至其他屏幕底部可切换固定位置。",
                    "Pinned to “\(targetName)”. Hold ⌥ at another screen’s bottom to move and re-pin.",
                    lang
                )
            }
            return L10n.t(
                "已固定在“\(targetName)”，其他屏幕底部不会误触切换 Dock。",
                "Pinned to “\(targetName)”. Other screens’ bottom edges will not summon the Dock.",
                lang
            )
        }
    }

    private var cmdTabTab: some View {
        let lang = controller.preferences.language
        let prefs = controller.preferences
        return VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                toggleRow(lang.cmdTab, $controller.preferences.cmdTabEnabled, id: "cmdtab-enabled", symbol: "rectangle.on.rectangle")
                hint(L10n.t("仅在使用 ⌘Tab 切换应用时生效。切换桌面或应用已有可见窗口时跳过。",
                            "Only applies when switching apps with ⌘Tab. Skips desktop changes and apps with visible windows.", lang))
            }
            Group {
                SettingsCard(title: L10n.t("窗口全部最小化时", "All Windows Minimized", lang)) {
                    toggleRow(L10n.t("恢复最小化的窗口", "Restore Minimized Windows", lang),
                              $controller.preferences.cmdTabRestoreMinimized, id: "cmdtab-restore-minimized")
                    SettingsDivider()
                    SettingsRow {
                        let title = L10n.t("多个窗口时", "Multiple Windows", lang)
                        Text(title)
                        Spacer()
                        Picker(title, selection: $controller.preferences.cmdTabMultiMinimizedBehavior) {
                            ForEach(CmdTabMultiMinimizedBehavior.allCases) { behavior in
                                Text(behavior.title(in: lang)).tag(behavior)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 205)
                        .disabled(!prefs.cmdTabRestoreMinimized)
                        .accessibilityIdentifier("cmdtab-multi-behavior")
                    }
                }
                SettingsCard(title: L10n.t("没有打开的窗口时", "No Open Windows", lang)) {
                    toggleRow(L10n.t("新建窗口", "Open a New Window", lang),
                              $controller.preferences.cmdTabReopenEmptyApp, id: "cmdtab-reopen-empty")
                }
            }
            .disabled(!prefs.cmdTabEnabled)
        }
    }

    private func appearanceRow(_ title: String, symbol: String, mode: Binding<AppAppearanceMode>, id: String) -> some View {
        SettingsRow {
            Label(title, systemImage: symbol)
            Spacer()
            Picker(title, selection: mode) {
                ForEach(AppAppearanceMode.allCases) { option in
                    Text(option.title(in: controller.preferences.language)).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 246)
            .accessibilityIdentifier(id)
        }
    }

    private var appearanceTab: some View {
        let lang = controller.preferences.language
        return VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                appearanceRow("DockWink", symbol: "macwindow",
                              mode: $controller.preferences.appAppearanceMode, id: "app-appearance-mode")
            }
            SettingsCard {
                appearanceRow(lang.windowMenu, symbol: "menubar.rectangle",
                              mode: $controller.preferences.windowMenuAppearanceMode, id: "window-menu-appearance-mode")
                WindowMenuPreview(language: lang)
                    .id(lang)
                    .previewScheme(controller.preferences.windowMenuAppearanceMode)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 12)
            }
            SettingsCard {
                appearanceRow(lang.dockBadges, symbol: "app.badge",
                              mode: $controller.preferences.badgeAppearanceMode, id: "badge-appearance-mode")
                SettingsDivider()
                HStack(spacing: 0) {
                    BadgePreview(preferences: controller.preferences)
                        .previewScheme(controller.preferences.badgeAppearanceMode)
                        .frame(width: 108)
                    VStack(spacing: 0) {
                        SettingsRow {
                            let title = L10n.t("风格", "Style", lang)
                            Text(title)
                            Spacer()
                            Picker(title, selection: $controller.preferences.appearance.preset) {
                                ForEach(BadgePreset.allCases) { preset in
                                    Text(preset.title(in: lang)).tag(preset)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 195)
                            .accessibilityIdentifier("badge-preset")
                        }
                        SettingsRow {
                            let title = L10n.t("尺寸", "Size", lang)
                            Text(title)
                            Spacer()
                            Picker(title, selection: $controller.preferences.appearance.size) {
                                ForEach(BadgeSize.allCases) { size in
                                    Text(size.title(in: lang)).tag(size)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 195)
                            .accessibilityIdentifier("badge-size")
                        }
                        SettingsRow {
                            let title = L10n.t("背景不透明度", "Opacity", lang)
                            Text(title)
                            Spacer()
                            Slider(value: $controller.preferences.appearance.opacity, in: 0.4...1.0) { Text(title) }
                                .labelsHidden()
                                .frame(width: 147)
                                .accessibilityIdentifier("badge-opacity")
                            Text(controller.preferences.appearance.opacity.formatted(.percent.precision(.fractionLength(0))))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private var aboutTab: some View {
        let lang = controller.preferences.language
        return VStack(spacing: 12) {
            Image(nsImage: AppArtwork.appIcon)
                .resizable()
                .frame(width: 72, height: 72)

            VStack(spacing: 4) {
                Text("DockWink")
                    .font(.system(size: 20, weight: .bold))
                Text(L10n.t("版本 \(ProjectLinks.version)", "Version \(ProjectLinks.version)", lang))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .accessibilityIdentifier("app-version")
            }

            Text("Your Dock, with better window control.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            UpdateCheckSection(updater: controller.updater, language: lang) {
                scheduleResize(animated: true)
            }

            HStack(spacing: 16) {
                Link("GitHub", destination: ProjectLinks.home)
                    .accessibilityIdentifier("project-home")
                Link(L10n.t("更新说明", "Release Notes", lang), destination: ProjectLinks.releases)
                Button(L10n.t("隐私与许可", "Privacy & License", lang)) { showPrivacy.toggle() }
                    .buttonStyle(.link)
                    .popover(isPresented: $showPrivacy) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(L10n.t("通过辅助功能和 WindowServer 元数据读取窗口信息，不截屏，不收集遥测数据。仅在手动检查更新时查询 GitHub。",
                                        "DockWink reads Accessibility and WindowServer metadata. It takes no screenshots, collects no telemetry and contacts GitHub only when you check for updates.", lang))
                            Text(L10n.t("本机诊断日志默认关闭，不记录窗口标题、文档路径或内容。",
                                        "Optional local logs omit window titles, document paths and contents.", lang))
                            Link("MIT License", destination: ProjectLinks.home.appendingPathComponent("blob/main/LICENSE"))
                        }
                        .font(.callout)
                        .frame(width: 290)
                        .padding()
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private var statusColor: Color {
        if !controller.preferences.needsAnyService { return .secondary }
        if !controller.trusted { return .orange }
        if controller.hasInputError { return .red }
        return .green
    }
}

private struct SettingsCard<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
            )
        }
    }
}

private struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing: 10) {
            content()
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

private struct SettingsDivider: View {
    var body: some View {
        Divider().padding(.leading, 14)
    }
}

private struct UpdateCheckSection: View {
    @ObservedObject var updater: UpdateChecker
    let language: AppLanguage
    let onStateChange: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Button(L10n.t("检查更新", "Check for Updates", language)) {
                Task { await updater.check() }
            }
            .disabled(updater.state == .checking)
            .accessibilityIdentifier("check-for-updates")

            switch updater.state {
            case .idle:
                EmptyView()
            case .checking:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.t("正在检查更新…", "Checking for updates…", language))
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            case .upToDate(let current):
                Text(L10n.t("已是最新版本（\(current)）", "You’re up to date (\(current))", language))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            case .available(let version, let url):
                HStack(spacing: 8) {
                    Text(L10n.t("发现新版本 v\(version)", "Update available: v\(version)", language))
                        .foregroundStyle(.primary)
                    Link(L10n.t("前往下载", "Download", language), destination: url)
                }
                .font(.system(size: 11.5, weight: .medium))
            case .failed:
                Text(L10n.t("无法检查更新，请稍后重试。", "Unable to check for updates. Please try again later.", language))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            }
        }
        .onChange(of: updater.state) { _, _ in
            onStateChange()
        }
    }
}

private struct LoginItemRow: View {
    @ObservedObject var login: LoginItemController
    let language: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L10n.t("登录 Mac 时自动启动", "Launch at login", language))
                    .font(.system(size: 12.5))
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(get: { login.state.isRequested }, set: login.setEnabled)
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("launch-at-login")
            }
            HStack {
                Text(login.state.message(in: language))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("login-status")
                Spacer()
                if login.state == .requiresApproval {
                    Button(L10n.t("打开系统登录项设置…", "Open Login Items Settings…", language), action: login.openSystemSettings)
                        .controlSize(.small)
                }
            }
            if let error = login.error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("login-error")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
