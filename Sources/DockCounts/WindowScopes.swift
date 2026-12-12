import AppKit
import ApplicationServices

struct BadgeWindowLocation {
    let spaces: Set<UInt64>
    let frame: CGRect?
}

struct WindowScopeDisplay {
    let id: CGDirectDisplayID
    let frame: CGRect

    static func current() -> [WindowScopeDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
                return nil
            }
            return WindowScopeDisplay(id: id, frame: CGDisplayBounds(id))
        }
    }
}

struct WindowScopeSnapshot {
    struct DisplaySpaces {
        let active: UInt64
        let all: Set<UInt64>
    }

    let displays: [WindowScopeDisplay]
    let displaySpaces: [CGDirectDisplayID: DisplaySpaces]
    let sharedSpaces: Bool
    let locations: [AXUIElement: BadgeWindowLocation]
    let additionalWindows: [pid_t: [BadgeWindowLocation]]

    func counts(for entry: DockEntry, scope: BadgeWindowScope, dockFrame: CGRect?) -> WindowCounts? {
        let extra = entry.pids.flatMap { additionalWindows[$0] ?? [] }
        guard entry.windows != nil || !extra.isEmpty else { return nil }
        let windows = entry.windows ?? []
        if scope == .allWindows {
            return WindowCounts(minimized: windows.filter(\.minimized).count, total: windows.count + extra.count)
        }

        guard let dockFrame, let currentDisplay = display(containing: dockFrame), let currentSpaces = displaySpaces[currentDisplay] else {
            return entry.counts
        }
        func isOnCurrentDisplay(_ location: BadgeWindowLocation) -> Bool {
            if !sharedSpaces && !location.spaces.isEmpty {
                let owningDisplays = displaySpaces.filter { !$0.value.all.isDisjoint(with: location.spaces) }
                if owningDisplays.count == 1 { return owningDisplays[currentDisplay] != nil }
            }
            return location.frame.flatMap { display(containing: $0) } == currentDisplay
        }
        func isInScope(_ location: BadgeWindowLocation) -> Bool {
            switch scope {
            case .allWindows:
                return true
            case .currentDesktop:
                return location.spaces.contains(currentSpaces.active) && (sharedSpaces || isOnCurrentDisplay(location))
            case .currentDisplay:
                return isOnCurrentDisplay(location)
            }
        }

        let scopedWindows = windows.filter { window in locations[window.element].map(isInScope) == true }
        return WindowCounts(
            minimized: scopedWindows.filter(\.minimized).count,
            total: scopedWindows.count + extra.filter(isInScope).count
        )
    }

    private func display(containing frame: CGRect) -> CGDirectDisplayID? {
        var bestArea: CGFloat = 0
        var bestDisplay: CGDirectDisplayID?
        for display in displays {
            let intersection = display.frame.intersection(frame)
            guard !intersection.isNull else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestDisplay = display.id
            }
        }
        return bestDisplay
    }
}

/// Reads WindowServer metadata. The optional symbols are resolved at runtime so ordinary AX
/// counting still works on systems where the private Space interfaces are unavailable.
final class WindowSpaceReader {
    static let shared = WindowSpaceReader()

    private typealias Connection = @convention(c) () -> Int32
    private typealias CopyDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopySpaceWindows = @convention(c) (
        Int32, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>
    ) -> Unmanaged<CFArray>?
    private typealias CopyWindowSpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias GetAXWindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> Int32
    private typealias Query = @convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?
    private typealias CopyIterator = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private typealias AdvanceIterator = @convention(c) (CFTypeRef) -> Bool
    private typealias ReadWindowID = @convention(c) (CFTypeRef) -> CGWindowID
    private typealias ReadWindowFlags = @convention(c) (CFTypeRef) -> UInt64

    private let connection: Connection
    private let copyDisplaySpaces: CopyDisplaySpaces
    private let copySpaceWindows: CopySpaceWindows
    private let copyWindowSpaces: CopyWindowSpaces?
    private let getAXWindowID: GetAXWindowID
    private let query: Query
    private let copyIterator: CopyIterator
    private let advance: AdvanceIterator
    private let readWindowID: ReadWindowID
    private let readParentID: ReadWindowID
    private let readTags: ReadWindowFlags
    private let readAttributes: ReadWindowFlags

    private init?() {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let hiServices = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_LAZY) else {
            return nil
        }
        func symbol<T>(_ name: String, _ type: T.Type, from handle: UnsafeMutableRawPointer) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let connection = symbol("SLSMainConnectionID", Connection.self, from: skyLight),
              let copyDisplaySpaces = symbol("SLSCopyManagedDisplaySpaces", CopyDisplaySpaces.self, from: skyLight),
              let copySpaceWindows = symbol("SLSCopyWindowsWithOptionsAndTags", CopySpaceWindows.self, from: skyLight),
              let getAXWindowID = symbol("_AXUIElementGetWindow", GetAXWindowID.self, from: hiServices),
              let query = symbol("SLSWindowQueryWindows", Query.self, from: skyLight),
              let copyIterator = symbol("SLSWindowQueryResultCopyWindows", CopyIterator.self, from: skyLight),
              let advance = symbol("SLSWindowIteratorAdvance", AdvanceIterator.self, from: skyLight),
              let readWindowID = symbol("SLSWindowIteratorGetWindowID", ReadWindowID.self, from: skyLight),
              let readParentID = symbol("SLSWindowIteratorGetParentID", ReadWindowID.self, from: skyLight),
              let readTags = symbol("SLSWindowIteratorGetTags", ReadWindowFlags.self, from: skyLight),
              let readAttributes = symbol("SLSWindowIteratorGetAttributes", ReadWindowFlags.self, from: skyLight) else {
            return nil
        }
        self.connection = connection
        self.copyDisplaySpaces = copyDisplaySpaces
        self.copySpaceWindows = copySpaceWindows
        self.copyWindowSpaces = symbol("SLSCopySpacesForWindows", CopyWindowSpaces.self, from: skyLight)
        self.getAXWindowID = getAXWindowID
        self.query = query
        self.copyIterator = copyIterator
        self.advance = advance
        self.readWindowID = readWindowID
        self.readParentID = readParentID
        self.readTags = readTags
        self.readAttributes = readAttributes
    }

    private func windowID(_ element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard getAXWindowID(element, &id) == 0, id != 0 else { return nil }
        return id
    }

    func hasSpace(_ element: AXUIElement) -> Bool? {
        guard let id = windowID(element),
              let spaces = copyWindowSpaces?(connection(), 0x7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue()
        else { return nil }
        return CFArrayGetCount(spaces) > 0
    }

    func snapshot(
        inventories: [pid_t: AX.WindowInventory],
        displays: [WindowScopeDisplay]
    ) -> WindowScopeSnapshot? {
        let connectionID = connection()
        guard !displays.isEmpty, let displaySpaces = readSpaces(connectionID, displays: displays) else {
            return nil
        }

        var spacesByWindow: [CGWindowID: Set<UInt64>] = [:]
        for space in Set(displaySpaces.values.flatMap(\.all)) {
            var setTags: UInt64 = 0
            var clearTags: UInt64 = 0
            // 0x7 includes minimized windows. AppKit's inactive native tabs have no
            // Space entry, even when Core Graphics still reports their backing windows.
            guard let ids = copySpaceWindows(connectionID, 0, [NSNumber(value: space)] as CFArray, 0x7, &setTags, &clearTags)?
                .takeRetainedValue() as? [NSNumber] else { return nil }
            for id in ids { spacesByWindow[id.uint32Value, default: []].insert(space) }
        }

        guard let serverWindows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        var frames: [CGWindowID: CGRect] = [:]
        var candidates: [CGWindowID: pid_t] = [:]
        let activeSpaces = Set(displaySpaces.values.map(\.active))

        for window in serverWindows {
            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  inventories[pid] != nil,
                  let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
            frames[id] = frame
            // Additional windows are limited to inactive desktops. The AX inventory
            // defines which windows count on the currently visible desktops.
            guard let spaces = spacesByWindow[id], spaces.isDisjoint(with: activeSpaces),
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  ((window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0.01,
                  frame.width >= 50, frame.height >= 50 else { continue }
            candidates[id] = pid
        }

        var locations: [AXUIElement: BadgeWindowLocation] = [:]
        for inventory in inventories.values {
            var idsByElement: [AXUIElement: CGWindowID] = [:]
            for element in inventory.elements {
                guard let id = windowID(element) else { continue }
                idsByElement[element] = id
                // Exclude every AX entry, including members already absorbed by tab grouping.
                candidates.removeValue(forKey: id)
            }
            for window in inventory.windows {
                let id = idsByElement[window.element]
                let spaces = id.flatMap { spacesByWindow[$0] } ?? []
                let frame = id.flatMap { frames[$0] } ?? AX.frame(window.element)
                locations[window.element] = BadgeWindowLocation(spaces: spaces, frame: frame)
            }
        }

        guard let confirmed = independentWindows(Array(candidates.keys), connectionID: connectionID) else { return nil }
        var additionalWindows: [pid_t: [BadgeWindowLocation]] = [:]
        for id in confirmed {
            guard let pid = candidates[id], let spaces = spacesByWindow[id] else { continue }
            additionalWindows[pid, default: []].append(BadgeWindowLocation(spaces: spaces, frame: frames[id]))
        }

        return WindowScopeSnapshot(
            displays: displays,
            displaySpaces: displaySpaces,
            sharedSpaces: activeSpaces.count == 1,
            locations: locations,
            additionalWindows: additionalWindows
        )
    }

    private func readSpaces(
        _ connectionID: Int32,
        displays: [WindowScopeDisplay]
    ) -> [CGDirectDisplayID: WindowScopeSnapshot.DisplaySpaces]? {
        guard let rows = copyDisplaySpaces(connectionID)?.takeRetainedValue() as? [[String: Any]] else { return nil }
        func spaceID(_ row: [String: Any]) -> UInt64? {
            ((row["ManagedSpaceID"] ?? row["id64"]) as? NSNumber)?.uint64Value
        }
        var managed: [String: WindowScopeSnapshot.DisplaySpaces] = [:]
        for row in rows {
            guard let name = row["Display Identifier"] as? String,
                  let current = row["Current Space"] as? [String: Any], let active = spaceID(current),
                  let spaces = row["Spaces"] as? [[String: Any]] else { return nil }
            managed[name.uppercased()] = WindowScopeSnapshot.DisplaySpaces(active: active, all: Set(spaces.compactMap(spaceID)).union([active]))
        }

        if managed.count == 1, let only = managed.values.first {
            return Dictionary(uniqueKeysWithValues: displays.map { ($0.id, only) })
        }

        var result: [CGDirectDisplayID: WindowScopeSnapshot.DisplaySpaces] = [:]
        for display in displays {
            let uuid = CGDisplayCreateUUIDFromDisplayID(display.id)?.takeRetainedValue()
            let name = uuid.map { (CFUUIDCreateString(nil, $0) as String).uppercased() }
            let spaces = name.flatMap { managed[$0] } ?? (display.id == CGMainDisplayID() ? managed["MAIN"] : nil)
            guard let spaces else { return nil }
            result[display.id] = spaces
        }
        return result
    }

    private func independentWindows(_ ids: [CGWindowID], connectionID: Int32) -> Set<CGWindowID>? {
        guard !ids.isEmpty else { return [] }
        guard let result = query(connectionID, ids.map { NSNumber(value: $0) } as CFArray, Int32(ids.count))?.takeRetainedValue(),
              let iterator = copyIterator(result)?.takeRetainedValue() else { return nil }
        var independent = Set<CGWindowID>()
        while advance(iterator) {
            let tags = readTags(iterator)
            let attributes = readAttributes(iterator)
            // Root WindowServer document surfaces are marked as window-list entries.
            // An ordered surface or a miniaturized surface may own such an entry.
            if readParentID(iterator) == 0, tags & 0x1 != 0,
               attributes & 0x2 != 0 || tags & (1 << 60) != 0 {
                independent.insert(readWindowID(iterator))
            }
        }
        return independent
    }
}
