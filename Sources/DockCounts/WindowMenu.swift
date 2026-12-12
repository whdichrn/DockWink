import AppKit
import SwiftUI

final class WindowMenuState: ObservableObject {
    @Published var windows: [WindowRecord]
    @Published var selectedIndex: Int?
    @Published private(set) var closing = Set<AXUIElement>()
    @Published private(set) var closeFailures: [AXUIElement: WindowActivator.CloseResult] = [:]
    @Published var confirmingCloseAll = false
    @Published private(set) var closingAll = false
    private var pointerSelection = false

    var minimizable: [WindowRecord] {
        windows.filter { !$0.minimized && $0.canMinimize && !$0.isFullScreen }
    }

    // The menu owns a snapshot. Never close windows opened after confirmation.
    // Only the confirmed disappearance of this target can advance the queue.
    func beginCloseAll() -> WindowRecord? {
        guard confirmingCloseAll, closing.isEmpty, !closingAll, let first = windows.first else { return nil }
        confirmingCloseAll = false
        closingAll = true
        return first
    }

    func beginClose(_ window: WindowRecord) -> Bool {
        closeFailures[window.element] = nil
        return closing.insert(window.element).inserted
    }

    @discardableResult
    func finishClose(_ window: WindowRecord, result: WindowActivator.CloseResult) -> WindowRecord? {
        guard closing.remove(window.element) != nil else { return nil }
        if result == .closed {
            if let index = windows.firstIndex(where: { CFEqual($0.element, window.element) }) {
                removeWindow(at: index)
                if closingAll, let next = windows.first { return next }
            }
        } else {
            closeFailures[window.element] = result
        }
        closingAll = false
        return nil
    }

    func closeHelp(_ window: WindowRecord) -> String {
        switch closeFailures[window.element] {
        case .unsupported: return L10n.t("应用未提供可用的关闭操作", "The app did not provide a working close action")
        case .unconfirmed: return L10n.t("未确认关闭，请检查应用是否在等待确认", "Close not confirmed. Check the app for a prompt.")
        default: return L10n.t("关闭窗口", "Close Window")
        }
    }

    static func ordered(_ windows: [WindowRecord]) -> [WindowRecord] {
        let active = windows.filter { !$0.minimized }
        let main = active.filter(\.isMain)
        let normal = active.filter { !$0.isMain }
        let minimized = windows.filter(\.minimized)
        return main + normal + minimized
    }

    init(windows: [WindowRecord], sorted: Bool = true) {
        self.windows = sorted ? Self.ordered(windows) : windows
        self.selectedIndex = nil
    }

    func move(by offset: Int) {
        guard !windows.isEmpty, offset != 0 else { return }
        pointerSelection = false
        guard let selectedIndex else {
            self.selectedIndex = offset > 0 ? 0 : windows.count - 1
            return
        }
        self.selectedIndex = (selectedIndex + offset % windows.count + windows.count) % windows.count
    }

    func select(_ index: Int) {
        guard windows.indices.contains(index) else { return }
        selectedIndex = index
        pointerSelection = true
    }

    func clearHover(_ index: Int) {
        if pointerSelection && selectedIndex == index { selectedIndex = nil }
    }

    var selectedWindow: WindowRecord? {
        guard let selectedIndex, windows.indices.contains(selectedIndex) else { return nil }
        return windows[selectedIndex]
    }

    func windowForShortcut(_ digit: Int) -> WindowRecord? {
        guard (1...9).contains(digit), windows.indices.contains(digit - 1) else { return nil }
        return windows[digit - 1]
    }

    func removeWindow(at index: Int) {
        guard windows.indices.contains(index) else { return }
        windows.remove(at: index)
        if windows.isEmpty {
            selectedIndex = nil
        } else if let selectedIndex {
            if selectedIndex == index {
                self.selectedIndex = nil
            } else if selectedIndex > index {
                self.selectedIndex = selectedIndex - 1
            }
        }
    }

    func toggleMinimizedLocally(at index: Int) {
        guard windows.indices.contains(index) else { return }
        let w = windows[index]
        windows[index] = WindowRecord(element: w.element, title: w.title, minimized: !w.minimized,
                                      isMain: false, pid: w.pid, isFullScreen: w.isFullScreen, canMinimize: w.canMinimize)
        windows = Self.ordered(windows)
        selectedIndex = nil
    }
}

enum WindowMenuPlacement {
    static func frame(icon: CGRect, point: CGPoint, size: CGSize, visible: CGRect, edge: String) -> CGRect {
        let width = min(size.width, max(1, visible.width - 8))
        let height = min(size.height, max(1, visible.height - 8))
        var x: CGFloat
        var y: CGFloat
        switch edge {
        case "left": x = icon.maxX + 6; y = point.y - height / 2
        case "right": x = icon.minX - width - 6; y = point.y - height / 2
        default: x = point.x - width / 2; y = icon.maxY + 6
        }
        x = max(visible.minX + 4, min(x, visible.maxX - width - 4))
        y = max(visible.minY + 4, min(y, visible.maxY - height - 4))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

enum WindowMenuMetrics {
    static let rowHeight: CGFloat = 28
    static let headerHeight: CGFloat = 30
    static let outerInset: CGFloat = 4
    static let headerInset: CGFloat = 8
    static let headerSpacing: CGFloat = 6
    static let iconSide: CGFloat = 17
    static let actionSide: CGFloat = 24
    static let actionSpacing: CGFloat = 2
    static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

    // Reserve the hover controls even while hidden so the title never jumps.
    static let headerChrome = 2 * (outerInset + headerInset) + iconSide
        + 3 * headerSpacing + 3 * actionSide + 2 * actionSpacing

    static func size(name: String, windows: [WindowRecord], scale: CGFloat) -> CGSize {
        let font = NSFont.menuFont(ofSize: 0)
        let titleWidth = ceil((name as NSString).size(withAttributes: [.font: titleFont]).width)
            + headerChrome + 8
        let rowWidth = windows.map { window in
            (window.title as NSString).size(withAttributes: [.font: font]).width + 92
        }.max() ?? 180
        let width = min(360, max(240, max(titleWidth, rowWidth)))

        let listHeight: CGFloat = windows.isEmpty ? 34 : min(364, CGFloat(windows.count) * rowHeight)
        let height = 2 * outerInset + headerHeight + (1 / max(1, scale)) + 4 + listHeight
        return CGSize(width: ceil(width * scale) / scale, height: ceil(height * scale) / scale)
    }
}

private struct WindowMenuSurfaceBackground: NSViewRepresentable {
    var cornerRadius: CGFloat = 10
    var inWindowBackdrop = false

    func makeNSView(context: Context) -> NSView {
        if !inWindowBackdrop {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                let glass = NSGlassEffectView()
                glass.style = .regular
                glass.cornerRadius = cornerRadius
                return glass
            }
            #endif
        }
        let view = NSVisualEffectView()
        view.material = .menu
        view.blendingMode = inWindowBackdrop ? .withinWindow : .behindWindow
        view.isEmphasized = true
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if inWindowBackdrop {
            view.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        }
    }
}

private struct SelectionMaterial: NSViewRepresentable {
    var cornerRadius: CGFloat = 6
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .selection
        view.blendingMode = .withinWindow
        view.isEmphasized = true
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct WindowMenuView: View {
    let name: String
    let appIcon: NSImage?
    @ObservedObject var state: WindowMenuState
    var inWindowBackdrop = false
    let choose: (WindowRecord) -> Void
    let activateAll: ([WindowRecord]) -> Void
    let minimizeAll: ([WindowRecord]) -> Void
    let closeAll: () -> Void
    let toggleMinimize: (Int, WindowRecord) -> Void
    let closeWindow: (Int, WindowRecord) -> Void

    @Environment(\.displayScale) private var scale
    @State private var hoveredIndex: Int?
    @State private var headerHovered = false
    @FocusState private var headerFocus: String?
    @State private var hoveredAction: String?

    init(
        name: String,
        appIcon: NSImage?,
        state: WindowMenuState,
        inWindowBackdrop: Bool = false,
        initialHoveredIndex: Int? = nil,
        choose: @escaping (WindowRecord) -> Void,
        activateAll: @escaping ([WindowRecord]) -> Void,
        minimizeAll: @escaping ([WindowRecord]) -> Void,
        closeAll: @escaping () -> Void,
        toggleMinimize: @escaping (Int, WindowRecord) -> Void,
        closeWindow: @escaping (Int, WindowRecord) -> Void
    ) {
        self.name = name
        self.appIcon = appIcon
        self.state = state
        self.inWindowBackdrop = inWindowBackdrop
        self._hoveredIndex = State(initialValue: initialHoveredIndex)
        self.choose = choose
        self.activateAll = activateAll
        self.minimizeAll = minimizeAll
        self.closeAll = closeAll
        self.toggleMinimize = toggleMinimize
        self.closeWindow = closeWindow
    }

    private func headerButton(_ id: String, symbol: String, title: String, destructive: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hoveredAction == id ? (destructive ? Color.red : Color.primary) : Color.secondary)
                .frame(width: WindowMenuMetrics.actionSide, height: WindowMenuMetrics.actionSide)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hoveredAction == id ? 0.09 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($headerFocus, equals: id)
        .onHover { over in
            if over { hoveredAction = id } else if hoveredAction == id { hoveredAction = nil }
        }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    private var header: some View {
        HStack(spacing: WindowMenuMetrics.headerSpacing) {
            if state.confirmingCloseAll {
                Text(L10n.t("关闭全部 \(state.windows.count) 个窗口？", "Close all \(state.windows.count) windows?"))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Button(L10n.t("关闭", "Close"), role: .destructive, action: closeAll)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("picker-confirm-close")
                Button(L10n.t("取消", "Cancel")) { state.confirmingCloseAll = false }
                    .accessibilityIdentifier("picker-cancel-close")
            } else {
                if let appIcon {
                    Image(nsImage: appIcon).resizable()
                        .frame(width: WindowMenuMetrics.iconSide, height: WindowMenuMetrics.iconSide)
                }
                Text(name)
                    .font(Font(WindowMenuMetrics.titleFont))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(name)
                Spacer(minLength: 0)
                if state.closingAll {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("正在关闭…", "Closing…")).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: WindowMenuMetrics.actionSpacing) {
                        headerButton("picker-activate-all", symbol: "macwindow.on.rectangle", title: L10n.t("展示全部", "Show All")) {
                            activateAll(state.windows)
                        }
                        headerButton("picker-minimize-all", symbol: "minus.circle", title: L10n.t("全部最小化", "Minimize All")) {
                            minimizeAll(state.minimizable)
                        }
                        .disabled(state.minimizable.isEmpty)
                        headerButton("picker-close-all", symbol: "xmark.circle", title: L10n.t("全部关闭…", "Close All…"), destructive: true) {
                            if !inWindowBackdrop { state.confirmingCloseAll = true }
                        }
                    }
                    .disabled(!state.closing.isEmpty || state.windows.isEmpty)
                    .opacity(headerHovered || headerFocus != nil ? 1 : 0)
                    .allowsHitTesting(headerHovered || headerFocus != nil)
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, WindowMenuMetrics.headerInset)
        .frame(height: WindowMenuMetrics.headerHeight)
        .contentShape(Rectangle())
        .onHover { headerHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("picker-header")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.45))
                .frame(height: 1 / scale)
                .padding(.horizontal, 4)

            if state.windows.isEmpty {
                Text(L10n.t("没有可用窗口", "No windows available"))
                    .font(Font(NSFont.menuFont(ofSize: 0)))
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else {
                ScrollViewReader { reader in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(state.windows.indices, id: \.self) { index in
                                windowRow(index: index)
                            }
                        }
                    }
                    .disabled(state.confirmingCloseAll || state.closingAll)
                    .onChange(of: state.selectedIndex) { _, index in
                        if let index { reader.scrollTo(index) }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(WindowMenuMetrics.outerInset)
        .background(WindowMenuSurfaceBackground(cornerRadius: 10, inWindowBackdrop: inWindowBackdrop))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 1 / scale)
        )
    }

    @ViewBuilder
    private func windowRow(index: Int) -> some View {
        let window = state.windows[index]
        let selected = state.selectedIndex == index
        let hovering = hoveredIndex == index

        HStack(spacing: 4) {
            Button {
                choose(window)
            } label: {
                HStack(spacing: 8) {
                    statusIndicator(for: window, selected: selected)
                        .frame(width: 14, height: 14)
                    Text(window.title)
                        .font(.system(size: 13, weight: window.isMain && !window.minimized ? .medium : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(selected ? Color(nsColor: .selectedMenuItemTextColor) : Color.primary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(window.title + (window.minimized ? L10n.t(" — 已最小化", " — Minimized") : ""))
            .accessibilityIdentifier("window-row-\(index)")
            .help(window.title)

            if hovering {
                HStack(spacing: 2) {
                    Button {
                        toggleMinimize(index, window)
                    } label: {
                        Image(systemName: window.minimized ? "arrow.up.circle" : "minus.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(selected ? Color(nsColor: .selectedMenuItemTextColor) : .secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!window.minimized && (!window.canMinimize || window.isFullScreen))
                    .help(window.minimized ? L10n.t("恢复窗口", "Restore Window") : L10n.t("最小化窗口", "Minimize Window"))
                    .accessibilityIdentifier("window-minimize-\(index)")

                    Button {
                        closeWindow(index, window)
                    } label: {
                        Image(systemName: state.closeFailures[window.element] == nil ? "xmark.circle" : "exclamationmark.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(selected ? Color(nsColor: .selectedMenuItemTextColor) : .secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(state.closeHelp(window))
                    .accessibilityLabel(state.closeHelp(window))
                    .accessibilityIdentifier("window-close-\(index)")
                }
                .disabled(state.closing.contains(window.element))
            } else if index < 9 {
                Text("\(index + 1)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(selected ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor).opacity(0.85)) : AnyShapeStyle(.tertiary))
                    .frame(width: 18, alignment: .trailing)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: WindowMenuMetrics.rowHeight)
        .background {
            if selected {
                SelectionMaterial(cornerRadius: 6)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering in
            if isHovering {
                hoveredIndex = index
                state.select(index)
            } else {
                if hoveredIndex == index { hoveredIndex = nil }
                state.clearHover(index)
            }
        }
        .id(index)
    }

    @ViewBuilder
    private func statusIndicator(for window: WindowRecord, selected: Bool) -> some View {
        if window.minimized || window.isMain {
            Image(systemName: window.minimized ? "diamond" : "checkmark")
                .font(.system(size: window.minimized ? 9 : 12, weight: .semibold))
                .foregroundStyle(selected ? Color(nsColor: .selectedMenuItemTextColor) : Color.primary)
                .accessibilityHidden(true)
        } else {
            Color.clear
        }
    }
}

private final class WindowMenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class WindowMenuController: NSObject, NSWindowDelegate {
    var onChoose: ((WindowRecord) -> Void)?
    var onActivateAll: (([WindowRecord]) -> Void)?
    var onMinimizeAll: (([WindowRecord]) -> Void)?
    var onToggleMinimize: ((WindowRecord) -> Bool)?
    var onCloseWindow: ((WindowRecord, Bool, @escaping (WindowActivator.CloseResult) -> Void) -> Void)?
    var onDismiss: (() -> Void)?

    var appearanceMode: AppAppearanceMode = .system {
        didSet {
            panel?.appearance = appearanceMode.nsAppearance
        }
    }

    private var panel: WindowMenuPanel?
    private var state: WindowMenuState?
    private var localMonitor: Any?
    private var globalMonitor: Any?

    func present(name: String, appURL: URL? = nil, windows: [WindowRecord], icon: CGRect, at point: CGPoint) {
        dismiss(notify: false)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let anchor = CGPoint(x: point.x, y: primaryHeight - point.y)
        let iconRect = Geometry.appKitRect(icon, primaryHeight: primaryHeight)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.screens.first else {
            onDismiss?()
            return
        }

        let state = WindowMenuState(windows: windows)
        let size = WindowMenuMetrics.size(name: name, windows: state.windows, scale: screen.backingScaleFactor)
        let edge = UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") ?? "bottom"
        let frame = WindowMenuPlacement.frame(icon: iconRect, point: anchor, size: size, visible: screen.visibleFrame, edge: edge)
        present(name: name, appURL: appURL, state: state, frame: frame)
    }

    func presentCentered(name: String, appURL: URL? = nil, windows: [WindowRecord]) {
        dismiss(notify: false)
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first else {
            onDismiss?()
            return
        }
        let state = WindowMenuState(windows: windows)
        let size = WindowMenuMetrics.size(name: name, windows: state.windows, scale: screen.backingScaleFactor)
        let visible = screen.visibleFrame
        let width = min(size.width, max(1, visible.width - 16))
        let height = min(size.height, max(1, visible.height - 16))
        let rawX = visible.midX - width / 2
        let rawY = visible.midY - height / 2 + 40
        let x = max(visible.minX + 8, min(rawX, visible.maxX - width - 8))
        let y = max(visible.minY + 8, min(rawY, visible.maxY - height - 8))
        let frame = CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
        present(name: name, appURL: appURL, state: state, frame: frame)
    }

    private func present(name: String, appURL: URL?, state: WindowMenuState, frame: CGRect) {
        let panel = WindowMenuPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = name
        panel.setAccessibilityIdentifier("io.github.whdichrn.DockCounts.window-picker")
        panel.setAccessibilityRole(.window)
        panel.setAccessibilitySubrole(.standardWindow)
        panel.isReleasedWhenClosed = false
        panel.appearance = appearanceMode.nsAppearance
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]

        let appIcon = appURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
        let rootView = WindowMenuView(
            name: name,
            appIcon: appIcon,
            state: state,
            choose: { [weak self] in self?.choose($0) },
            activateAll: { [weak self] all in
                self?.dismiss(notify: false)
                self?.onActivateAll?(all)
                self?.onDismiss?()
            },
            minimizeAll: { [weak self] targets in
                guard !targets.isEmpty else { return }
                self?.dismiss(notify: false)
                self?.onMinimizeAll?(targets)
                self?.onDismiss?()
            },
            closeAll: { [weak self, weak state] in
                guard let state, let first = state.beginCloseAll() else { return }
                self?.close(first, in: state)
            },
            toggleMinimize: { [weak self, weak state] index, window in
                guard self?.onToggleMinimize?(window) == true else { return }
                if window.minimized {
                    self?.dismiss(notify: false)
                    self?.onDismiss?()
                } else {
                    state?.toggleMinimizedLocally(at: index)
                }
            },
            closeWindow: { [weak self, weak state] _, window in
                guard let state else { return }
                self?.close(window, in: state)
            }
        ).frame(width: frame.width, height: frame.height)

        panel.contentView = NSHostingView(rootView: rootView)
        panel.delegate = self
        self.panel = panel
        self.state = state

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.type == .keyDown, panel.isKeyWindow {
                if self.state?.confirmingCloseAll == true || self.state?.closingAll == true {
                    if event.keyCode == 53 {
                        if self.state?.confirmingCloseAll == true {
                            self.state?.confirmingCloseAll = false
                        } else {
                            self.dismiss()
                        }
                        return nil
                    }
                    return event
                }
                switch event.keyCode {
                case 53:
                    self.dismiss()
                    return nil
                case 125:
                    self.state?.move(by: 1)
                    return nil
                case 126:
                    self.state?.move(by: -1)
                    return nil
                case 36, 76:
                    if let window = self.state?.selectedWindow { self.choose(window) }
                    return nil
                default:
                    if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                       let chars = event.charactersIgnoringModifiers,
                       chars.count == 1,
                       let digit = Int(chars),
                       let window = self.state?.windowForShortcut(digit) {
                        self.choose(window)
                        return nil
                    }
                    return event
                }
            }
            self.dismissIfOutside(event)
            return event
        }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] in
            self?.dismissIfOutside($0)
        }
        panel.makeKeyAndOrderFront(nil)
    }

    private func close(_ window: WindowRecord, in state: WindowMenuState) {
        guard self.state === state, let callback = onCloseWindow, state.beginClose(window) else { return }
        callback(window, state.closingAll) { [weak self, weak state] result in
            guard let self, let state, self.state === state else { return }
            if let next = state.finishClose(window, result: result) {
                self.close(next, in: state)
            } else if state.windows.isEmpty {
                self.dismiss()
            }
        }
    }

    func dismiss(notify: Bool = true) {
        guard let panel else { return }
        self.panel = nil
        state = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
        panel.delegate = nil
        panel.close()
        if notify { onDismiss?() }
    }

    func windowDidResignKey(_ notification: Notification) { dismiss() }

    private func choose(_ window: WindowRecord) {
        dismiss(notify: false)
        onChoose?(window)
        onDismiss?()
    }

    func dismissIfOutside(at point: CGPoint) {
        guard let panel else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        if !panel.frame.contains(CGPoint(x: point.x, y: primaryHeight - point.y)) { dismiss() }
    }

    private func dismissIfOutside(_ event: NSEvent) {
        guard event.type != .keyDown, let panel else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let point = event.cgEvent.map { CGPoint(x: $0.location.x, y: primaryHeight - $0.location.y) } ?? NSEvent.mouseLocation
        if !panel.frame.contains(point) { dismiss() }
    }
}
