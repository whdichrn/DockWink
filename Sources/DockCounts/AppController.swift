import AppKit
import SwiftUI
import ApplicationServices

final class AppController: NSObject, ObservableObject {
    private let store: PreferencesStore
    let login: LoginItemController
    let updater = UpdateChecker()

    @Published var preferences: AppPreferences {
        didSet {
            store.save(preferences)
            if oldValue.diagnosticsEnabled != preferences.diagnosticsEnabled {
                DiagnosticLog.shared.configure(enabled: preferences.diagnosticsEnabled)
            }
            if oldValue.badgeWindowScope != preferences.badgeWindowScope {
                badgeHistory = BadgeHistory()
            }
            if oldValue.language != preferences.language {
                L10n.currentLanguage = preferences.language
                settingsWindow?.title = L10n.t("DockWink 设置", "DockWink Settings", preferences.language)
            }
            switch menuSource {
            case .dock:
                if !preferences.needsDockClick || !preferences.dockClickShowsWindowMenu
                    || oldValue.triggerMode != preferences.triggerMode
                    || oldValue.minimizeActiveSingleWindow != preferences.minimizeActiveSingleWindow
                    || oldValue.secondClickRunsNativeAction != preferences.secondClickRunsNativeAction {
                    dismissWindowMenu()
                }
            case .cmdTab:
                if !preferences.needsCmdTabEnhancer || !preferences.cmdTabRestoreMinimized
                    || preferences.cmdTabMultiMinimizedBehavior != .showWindowMenu {
                    dismissWindowMenu()
                }
            case nil: break
            }
            if oldValue.appAppearanceMode != preferences.appAppearanceMode
                || oldValue.windowMenuAppearanceMode != preferences.windowMenuAppearanceMode {
                applyAppearanceMode()
            }
            renderCurrentState()
            if oldValue.enabled != preferences.enabled
                || oldValue.badgesEnabled != preferences.badgesEnabled
                || oldValue.needsDockClick != preferences.needsDockClick
                || oldValue.needsDockPin != preferences.needsDockPin
                || oldValue.dockPinTarget != preferences.dockPinTarget
                || oldValue.dockPinMoveWithOption != preferences.dockPinMoveWithOption
                || oldValue.needsCmdTabEnhancer != preferences.needsCmdTabEnhancer
                || oldValue.language != preferences.language {
                refresh(force: true)
            }
        }
    }

    @Published var settingsTab: SettingsTab = .general
    @Published var trusted = false
    @Published var minimizeToApplication = false
    @Published private(set) var intercepting = false
    @Published private(set) var cmdTabReady = false
    @Published private(set) var dockPinReady = false
    @Published private(set) var connectedDisplays: [DockPinDisplay] = DockPinDisplay.current()
    @Published private(set) var dockOrientation: DockOrientation = .bottom
    @Published private(set) var currentDockDisplayID: CGDirectDisplayID?
    var dockPinStatus: DockPinStatus {
        guard preferences.needsDockPin else { return .disabled }
        guard connectedDisplays.count >= 2 else { return .singleDisplay }
        guard dockOrientation == .bottom else { return .unsupportedOrientation }
        guard let target = DockPinDisplay.resolve(target: preferences.dockPinTarget, in: connectedDisplays) else {
            let name: String
            if case .display(let fp) = preferences.dockPinTarget {
                name = fp.name
            } else {
                name = L10n.t("目标显示器", "Target Display", preferences.language)
            }
            return .targetDisconnected(name)
        }
        let otherName: String?
        if let currentID = currentDockDisplayID,
           currentID != target.id,
           let currentDisplay = connectedDisplays.first(where: { $0.id == currentID }) {
            otherName = currentDisplay.fingerprint.name
        } else {
            otherName = nil
        }
        return .active(targetName: target.fingerprint.name, dockOnOtherDisplayName: otherName)
    }
    var hasInputError: Bool {
        trusted && ((preferences.needsDockClick && !intercepting)
            || (preferences.needsCmdTabEnhancer && !cmdTabReady)
            || (dockPinStatus.shouldIntercept && !dockPinReady))
    }
    @Published private(set) var badgeWindowScopesAvailable = true
    @Published var message = "正在检查权限…"

    private let badges = BadgeController()
    private let clicks = ClickInterceptor()
    private let dockPin = DockPinController()
    private let switchEnhancer = AppSwitchEnhancer()
    private var screenObserver: NSObjectProtocol?
    private var pendingDockPinTransfer: PendingDockPinTransfer?
    private var transferPollTimer: Timer?
    private let geometryWorker = DispatchQueue(label: "DockWink.dockGeometry", qos: .userInteractive)
    private let inventoryWorker = DispatchQueue(label: "DockWink.windowInventory", qos: .userInitiated)
    private var timer: Timer?
    private var currentTimerInterval: TimeInterval = 0
    private var geometryBusy = false
    private var inventoryBusy = false
    private var servicesActive = false
    private var generation = 0
    private var inventoryRevision = 0
    private var nextPermissionPoll = Date.distantPast
    private var nextGeometryPoll = Date.distantPast
    private var nextInventoryPoll = Date.distantPast
    private var nextFullGeometryPoll = Date.distantPast
    private var lastSnapshot: AX.DockSnapshot?
    private var dockEntries: [DockEntry] = []
    private var windowCache = WindowInventoryCache()
    private var badgeHistory = BadgeHistory()
    private var badgeScopeSnapshot: WindowScopeSnapshot?
    private let events = DockEventMonitor()
    private var motion = DockMotion()
    private var visibility = DockVisibility()
    private var phase = DockPhase.unknown
    private var dockPID: pid_t?
    private var runningPIDs = Set<pid_t>()
    private var applications: [URL: [pid_t]] = [:]
    private var nextApplicationsPoll = Date.distantPast
    private var settingsWindow: NSWindow?
    private var settingsHostingView: NSHostingView<SettingsView>?
    private let windowMenu = WindowMenuController()
    private enum MenuSource { case dock, cmdTab }
    private var menuSource: MenuSource?
    private var menuOpen: Bool { menuSource != nil }

    private func dismissWindowMenu() {
        windowMenu.dismiss(notify: false)
        menuSource = nil
        clicks.dismissOnlyRect = nil
    }

    private var dockDefaults: UserDefaults? { UserDefaults(suiteName: "com.apple.dock") }

    init(store: PreferencesStore = PreferencesStore(), login: LoginItemController = LoginItemController()) {
        self.store = store
        self.login = login
        let loaded = store.load()
        preferences = loaded
        L10n.currentLanguage = loaded.language
        message = L10n.t("正在检查权限…", "Checking permissions…", loaded.language)
        super.init()

        clicks.shouldIntercept = { [weak self] entry in
            guard let self, self.trusted else { return false }
            let windows = entry.windows ?? []
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let isActive = frontPID.map { entry.pids.contains($0) } ?? false
            return self.preferences.clickAction(windows: windows, isAppActive: isActive) != .passThrough
        }
        clicks.onClick = { [weak self] entry, point in self?.showWindows(entry, at: point) }
        clicks.onPointerDown = { [weak self] point in self?.windowMenu.dismissIfOutside(at: point) }
        clicks.onDismissOnlyClick = { [weak self] in self?.windowMenu.dismiss() }
        windowMenu.onDismiss = { [weak self] in
            self?.menuSource = nil
            self?.clicks.dismissOnlyRect = nil
            self?.refresh(force: true)
        }
        switchEnhancer.onCmdTabActivated = { [weak self] app, spaceChanged in
            self?.handleCmdTabActivation(app, spaceChangedDuringSwitch: spaceChanged)
        }
        dockPin.onOptionBypass = { [weak self] displayID in
            self?.handleDockPinOptionBypass(displayID: displayID)
        }
    }

    func start() {
        DiagnosticLog.shared.configure(enabled: preferences.diagnosticsEnabled)
        applyAppearanceMode()
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.connectedDisplays = DockPinDisplay.current()
                self.refresh(force: true)
            }
        }
        events.onChange = { [weak self] in
            guard let self else { return }
            self.motion.wake(at: Date())
            self.nextGeometryPoll = .distantPast
            self.nextFullGeometryPoll = .distantPast
            self.nextInventoryPoll = .distantPast
            self.refresh()
        }
        events.onApplicationsChange = { [weak self] in
            self?.nextApplicationsPoll = .distantPast
            self?.refresh()
        }
        refresh(force: true)
    }

    private func rescheduleTimer(interval: TimeInterval) {
        let clamped = max(1.0 / 30.0, interval)
        guard timer == nil || abs(clamped - currentTimerInterval) > 0.005 else { return }
        timer?.invalidate()
        currentTimerInterval = clamped
        let nextTimer = Timer(timeInterval: clamped, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(nextTimer, forMode: .common)
        timer = nextTimer
    }

    func showSettings(tab: SettingsTab? = nil) {
        if let tab { settingsTab = tab }
        login.refresh()
        if settingsWindow == nil {
            let hosting = NSHostingView(rootView: SettingsView(controller: self))
            hosting.translatesAutoresizingMaskIntoConstraints = true
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = L10n.t("DockWink 设置", "DockWink Settings", preferences.language)
            window.collectionBehavior = [.fullScreenNone]
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
            window.isReleasedWhenClosed = false
            window.appearance = preferences.appAppearanceMode.nsAppearance
            window.contentView = hosting
            window.contentMinSize = NSSize(width: 520, height: 220)
            window.contentMaxSize = NSSize(width: 520, height: 800)
            settingsWindow = window
            settingsHostingView = hosting
            resizeSettingsWindow(animated: false)
            window.center()
        } else {
            settingsWindow?.title = L10n.t("DockWink 设置", "DockWink Settings", preferences.language)
            settingsWindow?.appearance = preferences.appAppearanceMode.nsAppearance
            resizeSettingsWindow(animated: false)
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func resizeSettingsWindow(animated: Bool = true) {
        guard let window = settingsWindow, let hosting = settingsHostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fittedHeight = min(760, max(220, ceil(hosting.fittingSize.height)))
        let targetContentSize = NSSize(width: 520, height: fittedHeight)
        let currentFrame = window.frame
        let targetFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize)).size
        guard abs(currentFrame.height - targetFrameSize.height) > 1 || abs(currentFrame.width - targetFrameSize.width) > 1 else {
            return
        }
        let nextOriginY = currentFrame.maxY - targetFrameSize.height
        let nextFrame = NSRect(x: currentFrame.origin.x, y: nextOriginY, width: targetFrameSize.width, height: targetFrameSize.height)
        window.setFrame(nextFrame, display: true, animate: animated)
    }

    #if DEBUG
    // In-process callback smoke test: no synthetic mouse input is posted to the desktop.
    func smokeClick(bundleID: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
              let url = app.bundleURL,
              let entry = AX.dockEntries(applications: [url.standardizedFileURL: app.processIdentifier]).first else {
            FileHandle.standardError.write(Data("SMOKE: no fixture entry\n".utf8))
            return
        }
        FileHandle.standardError.write(Data("SMOKE: entry \(entry.frame) count \(String(describing: entry.counts))\n".utf8))
        clicks.entries = [entry]
        let point = CGPoint(x: entry.frame.midX, y: entry.frame.midY)
        let proxy: CGEventTapProxy? = nil
        let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)!
        let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)!
        // Simulate a plain click even if a modifier is down on the test desktop.
        down.flags = []
        up.flags = []
        FileHandle.standardError.write(Data("SMOKE: trusted=\(trusted) hit=\(clicks.hitTest(down, [entry]) != nil) intercept=\(clicks.shouldIntercept(entry))\n".utf8))
        let consumedDown = clicks.handle(proxy, .leftMouseDown, down) == nil
        let consumedUp = clicks.handle(proxy, .leftMouseUp, up) == nil
        FileHandle.standardError.write(Data("SMOKE: consumed down=\(consumedDown) up=\(consumedUp)\n".utf8))
    }
    #endif

    func stop() {
        timer?.invalidate()
        timer = nil
        currentTimerInterval = 0
        generation += 1
        inventoryRevision += 1
        servicesActive = false
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        events.stop()
        switchEnhancer.stop()
        stopDockPinService()
        dismissWindowMenu()
        clicks.stop()
        badges.reset()
    }

    private func stopDockPinService() {
        transferPollTimer?.invalidate()
        transferPollTimer = nil
        pendingDockPinTransfer = nil
        dockPin.update(zones: [], moveWithOption: preferences.dockPinMoveWithOption)
        dockPin.stop()
        if dockPinReady { dockPinReady = false }
    }

    private func syncDockPinService(allowStart: Bool) {
        let displays = connectedDisplays
        let targetID = DockPinDisplay.resolve(target: preferences.dockPinTarget, in: displays)?.id
        let zones: [DockPinGeometry.BlockedEdgeZone]
        if dockPinStatus.shouldIntercept, let targetID {
            zones = DockPinGeometry.blockedZones(
                displays: displays,
                targetID: targetID,
                orientation: dockOrientation
            )
        } else {
            zones = []
        }

        guard !zones.isEmpty else {
            stopDockPinService()
            return
        }

        dockPin.update(zones: zones, moveWithOption: preferences.dockPinMoveWithOption)
        if !dockPinReady && allowStart {
            dockPinReady = dockPin.start()
        }
    }

    private func handleDockPinOptionBypass(displayID: CGDirectDisplayID) {
        guard trusted, dockPinStatus.shouldIntercept, preferences.dockPinMoveWithOption else { return }
        pendingDockPinTransfer = PendingDockPinTransfer(
            displayID: displayID,
            expiresAt: Date().addingTimeInterval(2.5)
        )
        DiagnosticLog.shared.record("dockPin.optionBypass display=\(displayID)")
        if preferences.needsDock {
            motion.wake(at: Date())
            nextGeometryPoll = .distantPast
            refresh()
            return
        }

        if transferPollTimer == nil {
            let pollTimer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
                self?.pollDockPinTransfer()
            }
            RunLoop.main.add(pollTimer, forMode: .common)
            transferPollTimer = pollTimer
        }
        pollDockPinTransfer()
    }

    private func pollDockPinTransfer() {
        guard let transfer = pendingDockPinTransfer else {
            transferPollTimer?.invalidate()
            transferPollTimer = nil
            return
        }
        if Date() > transfer.expiresAt {
            pendingDockPinTransfer = nil
            transferPollTimer?.invalidate()
            transferPollTimer = nil
            return
        }
        let expectedDockPID = events.dockPID
        let applications = self.applications
        geometryWorker.async { [weak self] in
            let snapshot = AX.dockSnapshot(
                applicationsByURL: applications,
                dockPID: expectedDockPID,
                previous: nil,
                refreshItems: false,
                windowProvider: { _ in nil }
            )
            guard let snapshot else { return }
            DispatchQueue.main.async {
                self?.confirmPendingDockPinTransfer(dockFrame: snapshot.frame)
            }
        }
    }

    private func confirmPendingDockPinTransfer(dockFrame: CGRect) {
        let displays = connectedDisplays
        let dockDisplay = DockPinDisplay.display(containing: dockFrame, in: displays)
        if currentDockDisplayID != dockDisplay?.id {
            currentDockDisplayID = dockDisplay?.id
        }
        guard let transfer = pendingDockPinTransfer else { return }
        let now = Date()
        if now > transfer.expiresAt {
            pendingDockPinTransfer = nil
            transferPollTimer?.invalidate()
            transferPollTimer = nil
            return
        }
        guard transfer.matches(dockDisplayID: dockDisplay?.id, at: now), let dockDisplay else {
            return
        }
        pendingDockPinTransfer = nil
        transferPollTimer?.invalidate()
        transferPollTimer = nil

        let nextTarget: DockPinTarget = dockDisplay.isPrimary ? .primary : .display(dockDisplay.fingerprint)
        if preferences.dockPinTarget != nextTarget {
            preferences.dockPinTarget = nextTarget
            DiagnosticLog.shared.record("dockPin.repinned display=\(dockDisplay.id) name=\(dockDisplay.fingerprint.name)")
        }
    }

    func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func refresh(force: Bool = false) {
        let now = Date()
        let checkPermissions = force || now >= nextPermissionPoll
        if checkPermissions {
            let access = AXIsProcessTrusted()
            let compact = dockDefaults?.bool(forKey: "minimize-to-application") ?? false
            let orientation = DockOrientation.current(from: dockDefaults)
            let displays = DockPinDisplay.current()
            if trusted != access { trusted = access }
            if minimizeToApplication != compact { minimizeToApplication = compact }
            if dockOrientation != orientation { dockOrientation = orientation }
            if connectedDisplays != displays { connectedDisplays = displays }
            login.refresh()
            nextPermissionPoll = now.addingTimeInterval(1)
        }

        let lang = preferences.language
        guard preferences.needsAnyService && trusted else {
            if menuOpen { dismissWindowMenu() }
            events.stop()
            switchEnhancer.stop()
            stopDockPinService()
            deactivateDockTrackingIfNeeded()
            setMessage(
                !preferences.enabled
                    ? L10n.t("已暂停", "Paused", lang)
                    : !preferences.needsAnyService
                        ? L10n.t("所有功能均已关闭", "All features disabled", lang)
                        : L10n.t("需要辅助功能权限", "Accessibility permission required", lang)
            )
            rescheduleTimer(interval: 1.0)
            return
        }

        let running = L10n.t("运行中", "Running", lang)
        let ready = !preferences.needsCmdTabEnhancer || switchEnhancer.start()
        if cmdTabReady != ready { cmdTabReady = ready }
        if !preferences.needsCmdTabEnhancer { switchEnhancer.stop() }
        syncDockPinService(allowStart: checkPermissions || force)
        let serviceStatus: String
        if !cmdTabReady {
            serviceStatus = L10n.t("无法监听 ⌘Tab，请重新启动", "Unable to monitor ⌘Tab. Please relaunch.", lang)
        } else if dockPinStatus.shouldIntercept && !dockPinReady {
            serviceStatus = L10n.t("无法锁定 Dock，请授权后重新启动", "Unable to pin Dock. Grant access and relaunch.", lang)
        } else {
            serviceStatus = running
        }

        guard preferences.needsDock else {
            events.stop()
            deactivateDockTrackingIfNeeded()
            setMessage(serviceStatus)
            rescheduleTimer(interval: 1.0)
            return
        }

        if !servicesActive {
            servicesActive = true
            events.start()
        }
        if checkPermissions { events.reconnect() }

        if preferences.needsDockClick {
            if !intercepting && (checkPermissions || force) { intercepting = clicks.start() }
        } else if intercepting {
            clicks.stop()
            intercepting = false
        }

        setMessage(
            preferences.needsDockClick && !intercepting
                ? L10n.t("无法接管 Dock 点按，请授权后重新启动", "Dock Click unavailable. Grant access and relaunch.", lang)
                : serviceStatus
        )

        let token = generation
        let point = NSEvent.mouseLocation
        let pointer = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
        let interval = motion.interval(pointer: pointer, entries: dockEntries, at: now)
        rescheduleTimer(interval: interval)

        let approachingDock = interval < 0.1 && nextGeometryPoll.timeIntervalSince(now) > interval
        if !geometryBusy && (force || approachingDock || now >= nextGeometryPoll) {
            geometryBusy = true
            nextGeometryPoll = now.addingTimeInterval(interval)
            if now >= nextApplicationsPoll {
                let ownPID = ProcessInfo.processInfo.processIdentifier
                var grouped: [URL: [pid_t]] = [:]
                var allPIDs = Set<pid_t>()
                for app in NSWorkspace.shared.runningApplications {
                    let pid = app.processIdentifier
                    guard pid != ownPID, let url = app.bundleURL?.standardizedFileURL else { continue }
                    allPIDs.insert(pid)
                    if app.isActive {
                        grouped[url, default: []].insert(pid, at: 0)
                    } else {
                        grouped[url, default: []].append(pid)
                    }
                }
                applications = grouped
                runningPIDs = allPIDs
                nextApplicationsPoll = now.addingTimeInterval(1)
            }

            let applications = self.applications
            let expectedDockPID = events.dockPID
            let axScreens = NSScreen.screens.map {
                Geometry.appKitRect($0.frame, primaryHeight: NSScreen.screens.first?.frame.height ?? 0)
            }
            let previous = lastSnapshot
            let refreshItems = force || interval < 0.1 || now >= nextFullGeometryPoll
            if refreshItems { nextFullGeometryPoll = now.addingTimeInterval(0.35) }

            geometryWorker.async { [weak self] in
                let snapshot = AX.dockSnapshot(
                    applicationsByURL: applications,
                    dockPID: expectedDockPID,
                    previous: previous,
                    refreshItems: refreshItems,
                    windowProvider: { _ in nil }
                )
                let evidence = snapshot.map { AX.dockEvidence($0, screenFrames: axScreens) } ?? .unknown
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.geometryBusy = false
                    guard token == self.generation, self.servicesActive else { return }
                    let finished = Date()
                    let visible = self.visibility.update(evidence, at: finished)
                    var moving = false
                    if let snapshot {
                        self.lastSnapshot = snapshot
                        self.confirmPendingDockPinTransfer(dockFrame: snapshot.frame)
                        if self.dockPID != snapshot.pid {
                            self.dockPID = snapshot.pid
                            self.badges.reset()
                            self.motion.wake(at: finished)
                        }
                        moving = self.motion.observe(entries: snapshot.entries, dockFrame: snapshot.frame, at: finished)
                        self.dockEntries = snapshot.entries.map { entry in
                            let combined = entry.pids.compactMap { self.windowCache.windows(pid: $0, at: finished) }
                            let windows: [WindowRecord]? = combined.isEmpty ? nil : combined.flatMap { $0 }
                            return DockEntry(pid: entry.pid, pids: entry.pids, name: entry.name, url: entry.url, frame: entry.frame, windows: windows)
                        }
                        if moving {
                            self.nextGeometryPoll = min(self.nextGeometryPoll, finished.addingTimeInterval(1.0 / 30.0))
                            self.rescheduleTimer(interval: 1.0 / 30.0)
                        }
                    }
                    let nextPhase: DockPhase = evidence == .hidden ? .hidden : evidence == .unknown ? .unknown : moving ? .moving : .visible
                    if nextPhase != self.phase {
                        DockTrace.event("dock.phase \(self.phase.rawValue)->\(nextPhase.rawValue) visible=\(visible) entries=\(self.dockEntries.count)")
                        self.phase = nextPhase
                    }
                    self.renderCurrentState()
                    self.refresh()
                }
            }
        }

        if !inventoryBusy && !dockEntries.isEmpty && (force || now >= nextInventoryPoll) {
            inventoryBusy = true
            nextInventoryPoll = now.addingTimeInterval(0.35)
            let revision = inventoryRevision
            let pids = Set(dockEntries.flatMap(\.pids))
            let collectBadgeScopes = preferences.badgesEnabled
            let displays = collectBadgeScopes ? WindowScopeDisplay.current() : []
            inventoryWorker.async { [weak self] in
                var inventories: [pid_t: AX.WindowInventory] = [:]
                for pid in pids {
                    if let inventory = AX.windowInventory(pid: pid) { inventories[pid] = inventory }
                }
                let scopeSnapshot = collectBadgeScopes ? WindowSpaceReader.shared?.snapshot(
                    inventories: inventories, displays: displays
                ) : nil
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.inventoryBusy = false
                    guard token == self.generation, revision == self.inventoryRevision, self.servicesActive else { return }
                    let finished = Date()
                    for (pid, inventory) in inventories {
                        self.windowCache.record(pid: pid, windows: inventory.windows, at: finished)
                    }
                    if self.preferences.diagnosticsEnabled {
                        for (pid, inventory) in inventories {
                            let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "-"
                            let extra = scopeSnapshot?.additionalWindows[pid]?.count ?? 0
                            let minimized = inventory.windows.filter(\.minimized).count
                            DiagnosticLog.shared.record(
                                "inventory pid=\(pid) app=\(app) raw=\(inventory.elements.count) panels=\(inventory.filePanels) grouped=\(inventory.groupedTabs) windows=\(inventory.windows.count) minimized=\(minimized) extra=\(extra) spaces=\(scopeSnapshot != nil)",
                                changed: "inventory-\(pid)"
                            )
                        }
                    }
                    self.windowCache.retain(self.runningPIDs)
                    self.badgeHistory.retain(self.runningPIDs)
                    self.badgeScopeSnapshot = scopeSnapshot
                    if collectBadgeScopes, self.badgeWindowScopesAvailable != (scopeSnapshot != nil) {
                        self.badgeWindowScopesAvailable = scopeSnapshot != nil
                    }
                    self.dockEntries = self.dockEntries.map { entry in
                        let combined = entry.pids.compactMap { self.windowCache.windows(pid: $0, at: finished) }
                        let windows: [WindowRecord]? = combined.isEmpty ? nil : combined.flatMap { $0 }
                        return DockEntry(pid: entry.pid, pids: entry.pids, name: entry.name, url: entry.url, frame: entry.frame, windows: windows)
                    }
                    self.renderCurrentState(newInventory: Set(inventories.keys))
                }
            }
        }
    }

    private func renderCurrentState(newInventory: Set<pid_t> = []) {
        let active = servicesActive && preferences.needsDock && trusted
        clicks.dockPID = dockPID
        clicks.entries = active && preferences.needsDockClick && !menuOpen && visibility.isVisible ? dockEntries : []
        if active && preferences.badgesEnabled {
            let now = Date()
            badges.update(
                dockEntries,
                visible: visibility.isVisible,
                runningPIDs: runningPIDs,
                visibilityMode: preferences.badgeVisibility,
                appearance: preferences.appearance,
                appearanceMode: preferences.badgeAppearanceMode
            ) { entry in
                let counts = badgeScopeSnapshot?.counts(for: entry, scope: preferences.badgeWindowScope, dockFrame: lastSnapshot?.frame) ?? entry.counts
                if let windows = entry.windows, !windows.isEmpty, counts?.total == 0 {
                    // A genuine scope change must immediately hide out-of-scope windows.
                    badgeHistory.reset(pid: entry.pid)
                    return counts
                }
                return badgeHistory.resolve(
                    pid: entry.pid, counts: counts,
                    sampled: entry.pids.allSatisfy(newInventory.contains), at: now
                )
            }
        } else {
            badgeHistory = BadgeHistory()
            badges.hide()
        }
    }

    private func applyAppearanceMode() {
        // Keep NSApp on the system appearance. A nil panel appearance inherits
        // from NSApp, so forcing a global mode would also recolor System panels.
        settingsWindow?.appearance = preferences.appAppearanceMode.nsAppearance
        windowMenu.appearanceMode = preferences.windowMenuAppearanceMode
    }

    func showAbout() { showSettings(tab: .about) }
    func restoreDefaults() { preferences = AppPreferences() }
    private func setMessage(_ value: String) { if message != value { message = value } }

    private func markUnminimizedInCache(pid: pid_t, element: AXUIElement) {
        let now = Date()
        if let cached = windowCache.windows(pid: pid, at: now) {
            windowCache.record(
                pid: pid,
                windows: cached.map { record in
                    CFEqual(record.element, element)
                        ? WindowRecord(
                            element: record.element,
                            title: record.title,
                            minimized: false,
                            isMain: true,
                            pid: record.pid,
                            isFullScreen: record.isFullScreen,
                            canMinimize: record.canMinimize
                        )
                        : WindowRecord(
                            element: record.element,
                            title: record.title,
                            minimized: record.minimized,
                            isMain: false,
                            pid: record.pid,
                            isFullScreen: record.isFullScreen,
                            canMinimize: record.canMinimize
                        )
                },
                at: now
            )
        }
    }

    private func markMinimizedInCache(pid: pid_t, element: AXUIElement) {
        let now = Date()
        if let cached = windowCache.windows(pid: pid, at: now) {
            windowCache.record(
                pid: pid,
                windows: cached.map { record in
                    CFEqual(record.element, element)
                        ? WindowRecord(
                            element: record.element,
                            title: record.title,
                            minimized: true,
                            isMain: false,
                            pid: record.pid,
                            isFullScreen: record.isFullScreen,
                            canMinimize: record.canMinimize
                        )
                        : record
                },
                at: now
            )
        }
        dockEntries = dockEntries.map { entry in
            let combined = entry.pids.compactMap { windowCache.windows(pid: $0, at: now) }
            let windows: [WindowRecord]? = combined.isEmpty ? entry.windows : combined.flatMap { $0 }
            return DockEntry(pid: entry.pid, pids: entry.pids, name: entry.name, url: entry.url, frame: entry.frame, windows: windows)
        }
    }

    func showWindows(_ entry: DockEntry, at point: CGPoint) {
        guard !menuOpen, preferences.needsDockClick else { return }
        let fresh = entry.pids.compactMap { AX.windows(pid: $0) }.flatMap { $0 }
        let windows = !fresh.isEmpty ? fresh : (entry.windows ?? [])
        guard !windows.isEmpty else { return }

        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let isActive = frontPID.map { entry.pids.contains($0) } ?? false
        switch preferences.clickAction(windows: windows, isAppActive: isActive) {
        case .minimizeSingleWindow:
            let target = windows[0]
            let targetPID = target.pid != 0 ? target.pid : entry.pid
            if WindowActivator.minimize(window: target) {
                markMinimizedInCache(pid: targetPID, element: target.element)
                renderCurrentState()
            }
            inventoryRevision += 1
            nextInventoryPoll = .distantPast
            refresh(force: true)
            return
        case .passThrough:
            _ = WindowActivator.activate(pid: entry.pid, window: windows[0])
            refresh(force: true)
            return
        case .showWindowMenu:
            break
        }

        presentWindowMenu(
            name: entry.name,
            appURL: entry.url,
            pids: entry.pids,
            windows: windows,
            anchorIcon: entry.frame,
            at: point
        )
    }

    private func deactivateDockTrackingIfNeeded() {
        guard servicesActive else { return }
        generation += 1
        inventoryRevision += 1
        servicesActive = false
        if menuSource == .dock { dismissWindowMenu() }
        badges.hide()
        clicks.stop()
        intercepting = false
        dockEntries = []
        dockPID = nil
        applications.removeAll()
        runningPIDs.removeAll()
        nextApplicationsPoll = .distantPast
        windowCache.reset()
        badgeHistory = BadgeHistory()
        badgeScopeSnapshot = nil
        visibility.reset()
        nextGeometryPoll = .distantPast
        nextInventoryPoll = .distantPast
        lastSnapshot = nil
    }

    private func handleCmdTabActivation(_ app: NSRunningApplication, spaceChangedDuringSwitch: Bool) {
        guard trusted, !menuOpen, preferences.needsCmdTabEnhancer else { return }
        let targetPID = app.processIdentifier
        var pids = [targetPID]
        if let bundleURL = app.bundleURL?.standardizedFileURL,
           let grouped = applications[bundleURL] {
            for pid in grouped where !pids.contains(pid) {
                pids.append(pid)
            }
        }
        let pidSet = Set(pids)
        let isRegular = app.activationPolicy == .regular
        let appName = app.localizedName ?? L10n.t("应用", "App", preferences.language)
        let bundleURL = app.bundleURL
        let knownDockPID = dockPID

        inventoryWorker.async { [weak self] in
            let inventories = pids.compactMap { AX.windowInventory(pid: $0) }
            // Missing AX data and an open file chooser are both unsafe reasons to reopen.
            guard inventories.count == pids.count else { return }
            let windows = inventories.flatMap(\.windows)
            if windows.isEmpty && inventories.contains(where: { $0.filePanels > 0 }) { return }
            let summary = AX.cgWindowSummary(pids: pidSet)
            DispatchQueue.main.async {
                guard let self,
                      self.trusted,
                      !self.menuOpen,
                      self.preferences.needsCmdTabEnhancer,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else {
                    return
                }
                let action = self.preferences.cmdTabAction(
                    windows: windows,
                    onScreenWindowCount: summary.onScreenCount,
                    spaceChangedRecently: spaceChangedDuringSwitch,
                    isRegularApp: isRegular
                )
                switch action {
                case .none:
                    return
                case .restoreSingle(let window), .restoreFirst(let window):
                    let windowPID = window.pid != 0 ? window.pid : targetPID
                    if WindowActivator.activate(pid: windowPID, window: window) {
                        self.markUnminimizedInCache(pid: windowPID, element: window.element)
                        self.renderCurrentState()
                    }
                    self.inventoryRevision += 1
                    self.nextInventoryPoll = .distantPast
                    self.refresh(force: true)
                case .showWindowMenu(let minimizedWindows):
                    self.presentWindowMenu(
                        name: appName,
                        appURL: bundleURL,
                        pids: pids,
                        windows: minimizedWindows,
                        anchorIcon: nil,
                        at: nil
                    )
                case .reopenApp:
                    guard let bundleURL, self.switchEnhancer.canReopen(pid: targetPID) else { return }
                    DiagnosticLog.shared.record("cmdTab.reopen pid=\(targetPID)")
                    if app.isHidden { app.unhide() }
                    self.inventoryWorker.async {
                        guard DispatchQueue.main.sync(execute: { self.canReopenAfterSwitch(targetPID) }) else { return }
                        let pressed = AX.pressDockItem(for: bundleURL, dockPID: knownDockPID)
                        if !pressed {
                            DispatchQueue.main.async {
                                guard self.canReopenAfterSwitch(targetPID) else { return }
                                let config = NSWorkspace.OpenConfiguration()
                                config.activates = true
                                NSWorkspace.shared.openApplication(at: bundleURL, configuration: config)
                            }
                        }
                    }
                }
            }
        }
    }

    private func canReopenAfterSwitch(_ pid: pid_t) -> Bool {
        trusted && preferences.needsCmdTabEnhancer && preferences.cmdTabReopenEmptyApp
            && !menuOpen && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private func presentWindowMenu(
        name: String,
        appURL: URL?,
        pids: [pid_t],
        windows: [WindowRecord],
        anchorIcon: CGRect?,
        at point: CGPoint?
    ) {
        let fallbackPID = pids.first ?? 0
        clicks.entries = []
        clicks.dismissOnlyRect = (!preferences.secondClickRunsNativeAction) ? anchorIcon : nil
        menuSource = anchorIcon == nil ? .cmdTab : .dock

        windowMenu.onChoose = { [weak self] window in
            guard let self else { return }
            let targetPID = window.pid != 0 ? window.pid : fallbackPID
            if WindowActivator.activate(pid: targetPID, window: window) {
                self.markUnminimizedInCache(pid: targetPID, element: window.element)
            } else {
                self.message = L10n.t(
                    "该窗口已关闭或应用暂时没有响应",
                    "That window is closed or the app is not responding",
                    self.preferences.language
                )
            }
            self.inventoryRevision += 1
            self.nextInventoryPoll = .distantPast
        }

        windowMenu.onActivateAll = { [weak self] allWindows in
            guard let self else { return }
            WindowActivator.activateAll(pid: fallbackPID, windows: allWindows)
            // Refresh from AX instead of assuming every restore succeeded.
            self.inventoryRevision += 1
            self.nextInventoryPoll = .distantPast
        }

        windowMenu.onMinimizeAll = { [weak self] targets in
            guard let self else { return }
            self.inventoryWorker.async {
                let minimized = targets.filter { WindowActivator.minimize(window: $0) }.count
                DiagnosticLog.shared.record("minimizeAll pid=\(fallbackPID) attempted=\(targets.count) succeeded=\(minimized)")
                DispatchQueue.main.async {
                    self.inventoryRevision += 1
                    self.nextInventoryPoll = .distantPast
                    self.refresh(force: true)
                }
            }
        }

        windowMenu.onToggleMinimize = { [weak self] window in
            guard let self else { return false }
            let targetPID = window.pid != 0 ? window.pid : fallbackPID
            let changed = WindowActivator.toggleMinimize(pid: targetPID, window: window)
            self.inventoryRevision += 1
            self.nextInventoryPoll = .distantPast
            self.refresh(force: true)
            return changed
        }

        windowMenu.onCloseWindow = { [weak self] window, batch, completion in
            guard let self else { return }
            let pid = window.pid != 0 ? window.pid : fallbackPID
            let finish: (WindowActivator.CloseResult) -> Void = { [weak self] result in
                DiagnosticLog.shared.record("close pid=\(pid) result=\(result)")
                DispatchQueue.main.async {
                    guard let self else { return }
                    completion(result)
                    if result == .closed {
                        self.badgeHistory.reset(pid: fallbackPID)
                        self.badgeHistory.reset(pid: pid)
                    }
                    self.inventoryRevision += 1
                    self.nextInventoryPoll = .distantPast
                    self.refresh(force: true)
                }
            }
            self.inventoryWorker.async {
                if batch && !WindowActivator.canContinueClosing(pid: pid, target: window.element) {
                    return finish(.unconfirmed)
                }
                guard WindowActivator.requestClose(window: window) else { return finish(.unsupported) }
                // A successful AXPress may just have presented a save confirmation.
                self.inventoryWorker.asyncAfter(deadline: .now() + 0.35) {
                    finish(WindowActivator.confirmClose(window: window, pid: pid))
                }
            }
        }

        if let anchorIcon, let point {
            windowMenu.present(name: name, appURL: appURL, windows: windows, icon: anchorIcon, at: point)
        } else {
            windowMenu.presentCentered(name: name, appURL: appURL, windows: windows)
        }
    }
}
