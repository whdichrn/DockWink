import AppKit
import ApplicationServices

struct WindowRecord: Equatable {
    let element: AXUIElement
    let title: String
    let minimized: Bool
    let isMain: Bool
    let pid: pid_t
    let isFullScreen: Bool
    let canMinimize: Bool

    init(
        element: AXUIElement,
        title: String,
        minimized: Bool,
        isMain: Bool = false,
        pid: pid_t = 0,
        isFullScreen: Bool = false,
        canMinimize: Bool = true
    ) {
        self.element = element
        self.title = title
        self.minimized = minimized
        self.isMain = isMain
        self.pid = pid
        self.isFullScreen = isFullScreen
        self.canMinimize = canMinimize
    }

    static func == (lhs: WindowRecord, rhs: WindowRecord) -> Bool {
        CFEqual(lhs.element, rhs.element)
            && lhs.title == rhs.title
            && lhs.minimized == rhs.minimized
            && lhs.isMain == rhs.isMain
            && lhs.pid == rhs.pid
            && lhs.isFullScreen == rhs.isFullScreen
            && lhs.canMinimize == rhs.canMinimize
    }
}

struct DockEntry {
    let pid: pid_t
    let pids: [pid_t]
    let name: String
    let url: URL
    let frame: CGRect // Accessibility coordinates, origin at primary screen's top left.
    let windows: [WindowRecord]?

    init(pid: pid_t, pids: [pid_t]? = nil, name: String, url: URL, frame: CGRect, windows: [WindowRecord]?) {
        self.pid = pid
        self.pids = (pids?.isEmpty == false) ? pids! : [pid]
        self.name = name
        self.url = url
        self.frame = frame
        self.windows = windows
    }

    var counts: WindowCounts? {
        windows.map { WindowCounts(minimized: $0.filter(\.minimized).count, total: $0.count) }
    }
}

struct WindowCounts: Equatable {
    let minimized: Int
    let total: Int
    var label: String { minimized > 0 ? "\(total)↓\(minimized)" : "\(total)" }
}

enum Geometry {
    static func appKitRect(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
    static func isVisible(_ rect: CGRect, screens: [CGRect]) -> Bool {
        rect.width > 4 && rect.height > 4 && screens.contains {
            $0.intersection(rect).width >= rect.width * 0.7 && $0.intersection(rect).height >= rect.height * 0.7
        }
    }
}

enum DockRefreshPolicy {
    static func geometryInterval(pointer: CGPoint, tiles: [CGRect]) -> TimeInterval {
        tiles.contains { $0.insetBy(dx: -70, dy: -70).contains(pointer) } ? 1.0 / 30.0 : 0.25
    }
}

enum AX {
    static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    static func string(_ element: AXUIElement, _ key: String) -> String? {
        value(element, key) as? String
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = value(element, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    enum WindowTabGrouper {
        struct Candidate {
            let record: WindowRecord
            let frame: CGRect?
            let tabTitles: [String]
            let primaryTitle: String?
            let hasSpace: Bool?

            init(record: WindowRecord, frame: CGRect?, tabTitles: [String], primaryTitle: String? = nil, hasSpace: Bool? = nil) {
                self.record = record
                self.frame = frame
                self.tabTitles = tabTitles
                self.primaryTitle = primaryTitle
                self.hasSpace = hasSpace
            }

            func title(matching slots: [String: Int]) -> String {
                if slots[record.title] != nil { return record.title }
                return primaryTitle ?? record.title
            }
        }

        static func framesMatch(_ lhs: CGRect?, _ rhs: CGRect?, tolerance: CGFloat = 2) -> Bool {
            guard let lhs, let rhs else { return false }
            return abs(lhs.origin.x - rhs.origin.x) <= tolerance
                && abs(lhs.origin.y - rhs.origin.y) <= tolerance
                && abs(lhs.size.width - rhs.size.width) <= tolerance
                && abs(lhs.size.height - rhs.size.height) <= tolerance
        }

        static func collapse(_ candidates: [Candidate]) -> [WindowRecord] {
            var absorbed = Set<Int>()

            for hostIndex in candidates.indices {
                guard !absorbed.contains(hostIndex) else { continue }
                let host = candidates[hostIndex]
                guard host.record.minimized,
                      host.tabTitles.count >= 2 else {
                    continue
                }

                var remainingSlots: [String: Int] = [:]
                for title in host.tabTitles {
                    remainingSlots[title, default: 0] += 1
                }
                let hostTitle = host.title(matching: remainingSlots)
                if let count = remainingSlots[hostTitle], count > 0 {
                    remainingSlots[hostTitle] = count - 1
                }

                let maxAbsorb = host.tabTitles.count - 1
                var absorbedCount = 0

                for otherIndex in candidates.indices {
                    guard absorbedCount < maxAbsorb else { break }
                    guard otherIndex != hostIndex, !absorbed.contains(otherIndex) else { continue }
                    let other = candidates[otherIndex]
                    // AppKit's backing windows for inactive tabs can retain a different frame.
                    // The host has a Space, while an inactive tab has no Space of its own.
                    guard other.record.minimized, other.hasSpace != true, other.tabTitles.count < 2 else { continue }
                    let spaceConfirmsBackingWindow = host.hasSpace == true && other.hasSpace == false
                    guard spaceConfirmsBackingWindow || framesMatch(host.frame, other.frame) else { continue }

                    let title = other.title(matching: remainingSlots)
                    if let available = remainingSlots[title], available > 0 {
                        remainingSlots[title] = available - 1
                        absorbed.insert(otherIndex)
                        absorbedCount += 1
                    }
                }
            }

            return candidates.enumerated().compactMap { index, candidate in
                absorbed.contains(index) ? nil : candidate.record
            }
        }
    }

    private static func primaryWindowTitle(of window: AXUIElement) -> String? {
        // AppKit can include the window subtitle in AXTitle. The title element
        // exposes the undecorated text also used by native tab buttons.
        guard let element = value(window, kAXTitleUIElementAttribute),
              CFGetTypeID(element) == AXUIElementGetTypeID(),
              let title = string(element as! AXUIElement, kAXValueAttribute), !title.isEmpty else {
            return nil
        }
        return title
    }

    static func tabTitles(of window: AXUIElement) -> [String] {
        guard let topChildren = value(window, kAXChildrenAttribute) as? [AXUIElement], !topChildren.isEmpty else {
            return []
        }
        let containerRoles: Set<String> = [kAXGroupRole, kAXToolbarRole, kAXSplitGroupRole]
        var queue: [(element: AXUIElement, depth: Int)] = topChildren.map { ($0, 0) }
        var index = 0
        var visited = 0
        let maxVisited = 24

        while index < queue.count, visited < maxVisited {
            let (child, depth) = queue[index]
            index += 1
            visited += 1

            guard let role = string(child, kAXRoleAttribute) else { continue }
            if role == kAXTabGroupRole,
               let tabs = value(child, kAXTabsAttribute) as? [AXUIElement],
               tabs.count >= 2 {
                let titles = tabs.compactMap { tab -> String? in
                    if let title = string(tab, kAXTitleAttribute), !title.isEmpty {
                        return title
                    }
                    if let desc = string(tab, kAXDescriptionAttribute), !desc.isEmpty {
                        return desc
                    }
                    return nil
                }
                if titles.count >= 2 {
                    return titles
                }
            } else if depth == 0,
                      containerRoles.contains(role),
                      let nested = value(child, kAXChildrenAttribute) as? [AXUIElement] {
                for nestedChild in nested {
                    queue.append((nestedChild, 1))
                }
            }
        }
        return []
    }

    struct WindowInventory {
        let windows: [WindowRecord]
        let elements: [AXUIElement]
        var filePanels: Int = 0
        var groupedTabs: Int = 0
    }

    static func isFilePanel(identifier: String?) -> Bool {
        identifier == "open-panel" || identifier == "save-panel"
    }

    static func windows(pid: pid_t) -> [WindowRecord]? {
        windowInventory(pid: pid)?.windows
    }

    static func windowInventory(pid: pid_t) -> WindowInventory? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var raw: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw)
        guard status == .success, let elements = raw as? [AXUIElement] else {
            DiagnosticLog.shared.record("inventory pid=\(pid) axError=\(status.rawValue)", changed: "inventory-\(pid)")
            return nil
        }
        var filePanels = 0
        let mainWindow = value(app, kAXMainWindowAttribute).flatMap { ref -> AXUIElement? in
            CFGetTypeID(ref) == AXUIElementGetTypeID() ? (ref as! AXUIElement) : nil
        }
        let items: [(element: AXUIElement, record: WindowRecord)] = elements.compactMap { element in
            guard string(element, kAXRoleAttribute) == kAXWindowRole,
                  [kAXStandardWindowSubrole, kAXDialogSubrole].contains(string(element, kAXSubroleAttribute) ?? "") else {
                return nil
            }
            // AppKit open/save panels can be AXStandardWindow, including when non-modal.
            // Keep the raw element so the off-Space supplement cannot add it back.
            if isFilePanel(identifier: string(element, kAXIdentifierAttribute)) {
                filePanels += 1
                return nil
            }
            let minimized = value(element, kAXMinimizedAttribute) as? Bool ?? false
            // Filter ghost 0x0 or 1x1 hidden windows while keeping minimized windows intact.
            if !minimized, let rect = frame(element), rect.width < 2 || rect.height < 2 {
                return nil
            }
            let title = string(element, kAXTitleAttribute).flatMap { $0.isEmpty ? nil : $0 } ?? L10n.t("未命名窗口", "Untitled Window")
            let isMainAttr = value(element, kAXMainAttribute) as? Bool ?? false
            let isMain = isMainAttr || (mainWindow.map { CFEqual($0, element) } ?? false)
            let isFullScreen = (value(element, "AXFullScreen") as? Bool) ?? false
            let minimizeButton = value(element, kAXMinimizeButtonAttribute).flatMap { ref -> AXUIElement? in
                CFGetTypeID(ref) == AXUIElementGetTypeID() ? (ref as! AXUIElement) : nil
            }
            let canMinimize: Bool
            if let minimizeButton {
                canMinimize = (value(minimizeButton, kAXEnabledAttribute) as? Bool) ?? true
            } else {
                var settable = DarwinBoolean(false)
                let status = AXUIElementIsAttributeSettable(element, kAXMinimizedAttribute as CFString, &settable)
                canMinimize = status == .success ? settable.boolValue : true
            }
            let record = WindowRecord(
                element: element,
                title: title,
                minimized: minimized,
                isMain: isMain,
                pid: pid,
                isFullScreen: isFullScreen,
                canMinimize: canMinimize
            )
            return (element, record)
        }

        let minimizedCount = items.reduce(into: 0) { count, item in
            if item.record.minimized { count += 1 }
        }
        guard minimizedCount >= 2 else {
            return WindowInventory(windows: items.map(\.record), elements: elements, filePanels: filePanels)
        }

        let tabTitlesByWindow = items.map { $0.record.minimized ? tabTitles(of: $0.element) : [] }
        guard tabTitlesByWindow.contains(where: { $0.count >= 2 }) else {
            return WindowInventory(windows: items.map(\.record), elements: elements, filePanels: filePanels)
        }

        let candidates = zip(items, tabTitlesByWindow).map { item, titles -> WindowTabGrouper.Candidate in
            guard item.record.minimized else {
                return WindowTabGrouper.Candidate(record: item.record, frame: nil, tabTitles: [])
            }
            return WindowTabGrouper.Candidate(
                record: item.record,
                frame: frame(item.element),
                tabTitles: titles,
                primaryTitle: primaryWindowTitle(of: item.element),
                hasSpace: WindowSpaceReader.shared?.hasSpace(item.element)
            )
        }
        let grouped = WindowTabGrouper.collapse(candidates)
        return WindowInventory(windows: grouped, elements: elements, filePanels: filePanels, groupedTabs: items.count - grouped.count)
    }

    struct DockSnapshot {
        let pid: pid_t
        let frame: CGRect
        let entries: [DockEntry]
        let itemCount: Int
        let anchorFrames: [CGRect?]
    }

    static func dockSnapshot(
        applicationsByURL: [URL: [pid_t]],
        dockPID: pid_t? = nil,
        previous: DockSnapshot? = nil,
        refreshItems: Bool = true,
        windowProvider: ([pid_t]) -> [WindowRecord]? = { pids in
            var combined: [WindowRecord] = []
            var anySuccess = false
            for pid in pids {
                if let list = AX.windows(pid: pid) {
                    anySuccess = true
                    combined.append(contentsOf: list)
                }
            }
            return anySuccess ? combined : nil
        }
    ) -> DockSnapshot? {
        guard let pid = dockPID ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else {
            return nil
        }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.04)
        guard let roots = value(root, kAXChildrenAttribute) as? [AXUIElement],
              let list = roots.first(where: { string($0, kAXRoleAttribute) == kAXListRole }),
              let frame = frame(list),
              let items = value(list, kAXChildrenAttribute) as? [AXUIElement] else { return nil }

        let anchorFrames = items.isEmpty ? [] : Set([0, items.count / 2, items.count - 1]).sorted().map { self.frame(items[$0]) }
        if !refreshItems, let previous, previous.pid == pid,
           previous.frame == frame, previous.itemCount == items.count, previous.anchorFrames == anchorFrames {
            return previous
        }

        let entries: [DockEntry] = items.compactMap { item in
            guard string(item, kAXSubroleAttribute) == "AXApplicationDockItem",
                  let url = value(item, kAXURLAttribute) as? URL,
                  let pids = applicationsByURL[url.standardizedFileURL], !pids.isEmpty,
                  let itemFrame = self.frame(item) else { return nil }
            return DockEntry(
                pid: pids[0],
                pids: pids,
                name: string(item, kAXTitleAttribute) ?? L10n.t("应用", "App"),
                url: url.standardizedFileURL,
                frame: itemFrame,
                windows: windowProvider(pids)
            )
        }
        return DockSnapshot(pid: pid, frame: frame, entries: entries, itemCount: items.count, anchorFrames: anchorFrames)
    }

    static func dockSnapshot(
        applications: [URL: pid_t],
        dockPID: pid_t? = nil,
        previous: DockSnapshot? = nil,
        refreshItems: Bool = true,
        windowProvider: (pid_t) -> [WindowRecord]? = { AX.windows(pid: $0) }
    ) -> DockSnapshot? {
        let grouped = applications.mapValues { [$0] }
        return dockSnapshot(
            applicationsByURL: grouped,
            dockPID: dockPID,
            previous: previous,
            refreshItems: refreshItems,
            windowProvider: { pids in
                guard let first = pids.first else { return nil }
                return windowProvider(first)
            }
        )
    }

    static func dockEntries(applications: [URL: pid_t], windowProvider: (pid_t) -> [WindowRecord]? = { AX.windows(pid: $0) }) -> [DockEntry] {
        dockSnapshot(applications: applications, windowProvider: windowProvider)?.entries ?? []
    }

    static func dockEvidence(_ snapshot: DockSnapshot, screenFrames: [CGRect]) -> DockEvidence {
        guard snapshot.frame.width.isFinite, snapshot.frame.height.isFinite,
              snapshot.frame.width > 1, snapshot.frame.height > 1 else { return .unknown }
        guard screenFrames.contains(where: { $0.intersection(snapshot.frame).width > 2 && $0.intersection(snapshot.frame).height > 2 }) else {
            return .hidden
        }
        let candidates = snapshot.entries.filter { entry in
            screenFrames.contains { $0.contains(CGPoint(x: entry.frame.midX, y: entry.frame.midY)) }
        }
        guard !candidates.isEmpty else { return .unknown }
        let indices = Set([0, candidates.count / 2, candidates.count - 1])
        for index in indices {
            let frame = candidates[index].frame
            if dockItem(at: CGPoint(x: frame.midX, y: frame.midY), expectedDockPID: snapshot.pid) != nil { return .visible }
        }
        return .unknown
    }

    private static func systemHit(at point: CGPoint) -> (element: AXUIElement, pid: pid_t)? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.025)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(hit, &pid) == .success else { return nil }
        return (hit, pid)
    }

    static func dockItem(at point: CGPoint, expectedDockPID: pid_t? = nil) -> AXUIElement? {
        guard let (hit, pid) = systemHit(at: point) else { return nil }
        if pid == expectedDockPID { return hit }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let running = pid == ownPID ? nil : NSRunningApplication(processIdentifier: pid)
        if running?.bundleIdentifier == "com.apple.dock" { return hit }
        guard pid == ownPID || running?.bundleIdentifier == "io.github.whdichrn.DockCounts" else { return nil }
        var ancestor = hit
        for _ in 0..<5 {
            if string(ancestor, kAXIdentifierAttribute) == "io.github.whdichrn.DockCounts.badge" {
                guard let dockPID = expectedDockPID ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else {
                    return nil
                }
                let root = AXUIElementCreateApplication(dockPID)
                AXUIElementSetMessagingTimeout(root, 0.025)
                var underlying: AXUIElement?
                guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &underlying) == .success else { return nil }
                return underlying
            }
            guard let parent = value(ancestor, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            ancestor = parent as! AXUIElement
        }
        return nil
    }

    static func dockIsAt(_ point: CGPoint) -> Bool { dockItem(at: point) != nil }

    static func clickedEntry(at point: CGPoint, entries: [DockEntry]) -> DockEntry? {
        guard let item = dockItem(at: point),
              string(item, kAXSubroleAttribute) == "AXApplicationDockItem",
              let url = value(item, kAXURLAttribute) as? URL,
              let entry = entries.first(where: { $0.url == url.standardizedFileURL && ($0.counts?.total ?? 0) > 0 }),
              let frame = frame(item) else { return nil }
        return DockEntry(pid: entry.pid, pids: entry.pids, name: entry.name, url: entry.url, frame: frame, windows: entry.windows)
    }

    /// Notification Center can place an opaque-looking, display-sized window above
    /// the Dock even when the actual click goes through it. Never skip a banner or
    /// an interactive overlay based on its owner alone.
    static func isPassThroughBackdrop(
        owner: String?, bounds: CGRect, display: CGRect,
        targetPID: pid_t, dockPID: pid_t, confirmDock: () -> Bool
    ) -> Bool {
        guard owner == "com.apple.notificationcenterui", bounds == display else { return false }
        return targetPID > 0 ? targetPID == dockPID : confirmDock()
    }

    /// Prefer annotated event routing. For a missing target on an ambiguous
    /// backdrop only, make one short system hit test without fetching attributes.
    static func fastClickedEntry(at point: CGPoint, entries: [DockEntry], dockPID: pid_t? = nil, targetPID: pid_t = 0) -> DockEntry? {
        guard let entry = entries.first(where: { $0.frame.contains(point) }) else { return nil }
        let resolvedDockPID = dockPID ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        guard let resolvedDockPID,
              let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              !windowList.isEmpty else {
            return entry
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        var skippedBackdrop = false
        for info in windowList {
            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            if ownerPID == ownPID { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            if alpha <= 0.01 { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer < 0 { continue }
            let ownerName = info[kCGWindowOwnerName as String] as? String
            if ownerName == "Window Server" { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.contains(point) else {
                continue
            }
            if ownerPID == resolvedDockPID {
                // Dock bar lives at dockLevel (20); higher layers belong to Dock context menus/overlays.
                return layer <= dockLevel ? entry : nil
            }
            var display = CGDirectDisplayID()
            var count: UInt32 = 0
            guard layer > dockLevel,
                  CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count == 1,
                  isPassThroughBackdrop(
                    owner: NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier,
                    bounds: bounds, display: CGDisplayBounds(display),
                    targetPID: targetPID, dockPID: resolvedDockPID,
                    confirmDock: { systemHit(at: point)?.pid == resolvedDockPID }
                  ) else { return nil }
            skippedBackdrop = true
        }
        return skippedBackdrop ? nil : entry
    }

    static func cgWindowSummary(pids: Set<pid_t>) -> (globalCount: Int, onScreenCount: Int) {
        guard !pids.isEmpty else { return (0, 0) }
        let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let onScreenIDs = Set(onScreen.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue })
        var globalCount = 0
        var onScreenCount = 0
        for info in all {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pids.contains(ownerPID),
                  let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer == 0,
                  let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                  alpha > 0.01,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 50,
                  bounds.height >= 50 else {
                continue
            }
            globalCount += 1
            if let windowNumber = (info[kCGWindowNumber as String] as? NSNumber)?.intValue,
               onScreenIDs.contains(windowNumber) {
                onScreenCount += 1
            }
        }
        return (globalCount, onScreenCount)
    }

    static func pressDockItem(for bundleURL: URL, dockPID: pid_t? = nil) -> Bool {
        guard let pid = dockPID ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else {
            return false
        }
        let targetURL = bundleURL.standardizedFileURL
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.08)
        guard let roots = value(root, kAXChildrenAttribute) as? [AXUIElement],
              let list = roots.first(where: { string($0, kAXRoleAttribute) == kAXListRole }),
              let items = value(list, kAXChildrenAttribute) as? [AXUIElement] else {
            return false
        }
        for item in items {
            guard string(item, kAXSubroleAttribute) == "AXApplicationDockItem",
                  let url = value(item, kAXURLAttribute) as? URL,
                  url.standardizedFileURL == targetURL else {
                continue
            }
            return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
        }
        return false
    }
}
