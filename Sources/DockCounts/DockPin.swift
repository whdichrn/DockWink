import AppKit
import ApplicationServices

enum DockOrientation: String, Equatable {
    case bottom
    case left
    case right

    static func current(from defaults: UserDefaults?) -> DockOrientation {
        guard let raw = defaults?.string(forKey: "orientation")?.lowercased(),
              let orientation = DockOrientation(rawValue: raw) else {
            return .bottom
        }
        return orientation
    }
}

struct DisplayFingerprint: Codable, Equatable, Hashable {
    var uuid: String?
    var vendor: UInt32
    var model: UInt32
    var serial: UInt32
    var name: String
}

enum DockPinTarget: Codable, Equatable, Hashable {
    case primary
    case display(DisplayFingerprint)
}

struct DockPinDisplay: Equatable, Identifiable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let isPrimary: Bool
    let fingerprint: DisplayFingerprint

    static func current() -> [DockPinDisplay] {
        let mainID = CGMainDisplayID()
        return NSScreen.screens.compactMap { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
                return nil
            }
            let uuidString: String?
            if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
                uuidString = CFUUIDCreateString(nil, uuid) as String?
            } else {
                uuidString = nil
            }
            let fingerprint = DisplayFingerprint(
                uuid: uuidString,
                vendor: CGDisplayVendorNumber(id),
                model: CGDisplayModelNumber(id),
                serial: CGDisplaySerialNumber(id),
                name: screen.localizedName
            )
            return DockPinDisplay(
                id: id,
                frame: CGDisplayBounds(id),
                isPrimary: id == mainID,
                fingerprint: fingerprint
            )
        }
    }

    static func resolve(target: DockPinTarget, in displays: [DockPinDisplay]) -> DockPinDisplay? {
        switch target {
        case .primary:
            return displays.first(where: \.isPrimary) ?? displays.first
        case .display(let fp):
            if let uuid = fp.uuid, !uuid.isEmpty,
               let exact = displays.first(where: { $0.fingerprint.uuid == uuid }) {
                return exact
            }
            if fp.serial != 0,
               let serialMatch = displays.first(where: {
                   $0.fingerprint.vendor == fp.vendor
                       && $0.fingerprint.model == fp.model
                       && $0.fingerprint.serial == fp.serial
               }) {
                return serialMatch
            }
            if fp.vendor != 0 || fp.model != 0 {
                let modelMatches = displays.filter {
                    $0.fingerprint.vendor == fp.vendor && $0.fingerprint.model == fp.model
                }
                if modelMatches.count == 1 {
                    return modelMatches[0]
                }
            }
            return nil
        }
    }

    static func display(containing frame: CGRect, in displays: [DockPinDisplay]) -> DockPinDisplay? {
        var bestArea: CGFloat = 0
        var bestDisplay: DockPinDisplay?
        for display in displays {
            let intersection = display.frame.intersection(frame)
            guard !intersection.isNull else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestDisplay = display
            }
        }
        return bestDisplay
    }
}

enum DockPinStatus: Equatable {
    case disabled
    case singleDisplay
    case unsupportedOrientation
    case targetDisconnected(String)
    case active(targetName: String, dockOnOtherDisplayName: String?)

    var shouldIntercept: Bool {
        if case .active = self { return true }
        return false
    }
}

enum DockPinGeometry {
    struct BlockedEdgeZone: Equatable {
        let displayID: CGDirectDisplayID
        let minX: CGFloat
        let maxX: CGFloat
        let triggerY: CGFloat
        let safeY: CGFloat
        let maxY: CGFloat
    }

    enum DockPinDecision: Equatable {
        case pass
        case clamp(CGPoint)
        case bypassForRepin(CGDirectDisplayID)
    }

    static func blockedZones(
        displays: [DockPinDisplay],
        targetID: CGDirectDisplayID,
        orientation: DockOrientation,
        margin: CGFloat = 2.0
    ) -> [BlockedEdgeZone] {
        guard orientation == .bottom,
              displays.count >= 2,
              displays.contains(where: { $0.id == targetID }) else {
            return []
        }

        var zones: [BlockedEdgeZone] = []
        for display in displays where display.id != targetID {
            var segments: [(CGFloat, CGFloat)] = [(display.frame.minX, display.frame.maxX)]
            for other in displays where other.id != display.id {
                guard abs(other.frame.minY - display.frame.maxY) <= 2.0 else { continue }
                let cutMin = other.frame.minX
                let cutMax = other.frame.maxX
                var next: [(CGFloat, CGFloat)] = []
                for (segMin, segMax) in segments {
                    if cutMax <= segMin || cutMin >= segMax {
                        next.append((segMin, segMax))
                    } else {
                        if cutMin > segMin { next.append((segMin, cutMin)) }
                        if cutMax < segMax { next.append((cutMax, segMax)) }
                    }
                }
                segments = next
            }

            let triggerY = display.frame.maxY - margin
            let safeY = display.frame.maxY - margin - 0.5
            let maxY = display.frame.maxY
            for (segMin, segMax) in segments where segMax - segMin >= 1 {
                zones.append(BlockedEdgeZone(
                    displayID: display.id,
                    minX: segMin,
                    maxX: segMax,
                    triggerY: triggerY,
                    safeY: safeY,
                    maxY: maxY
                ))
            }
        }
        return zones
    }

    static func evaluate(
        location: CGPoint,
        deltaY: Double,
        flags: CGEventFlags,
        zones: [BlockedEdgeZone],
        moveWithOption: Bool
    ) -> DockPinDecision {
        guard let zone = zones.first(where: {
            location.x >= $0.minX
                && location.x <= $0.maxX
                && location.y >= $0.triggerY
                && location.y <= $0.maxY + 2
        }) else {
            return .pass
        }

        if deltaY < 0 {
            return .pass
        }

        if moveWithOption,
           flags.contains(.maskAlternate),
           flags.intersection([.maskCommand, .maskControl]).isEmpty {
            return .bypassForRepin(zone.displayID)
        }

        return .clamp(CGPoint(x: location.x, y: zone.safeY))
    }
}

struct PendingDockPinTransfer: Equatable {
    let displayID: CGDirectDisplayID
    let expiresAt: Date

    func matches(dockDisplayID: CGDirectDisplayID?, at now: Date) -> Bool {
        now <= expiresAt && dockDisplayID == displayID
    }
}

final class DockPinController {
    var onOptionBypass: ((CGDirectDisplayID) -> Void)?

    private struct Config {
        var zones: [DockPinGeometry.BlockedEdgeZone] = []
        var moveWithOption = true
    }

    private let configLock = NSLock()
    private var config = Config()

    private let lifecycleLock = NSLock()
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var shouldStop = false
    private var lastWarpUptime: TimeInterval = 0
    private var lastBypassUptime: TimeInterval = 0

    func update(zones: [DockPinGeometry.BlockedEdgeZone], moveWithOption: Bool) {
        configLock.withLock {
            config.zones = zones
            config.moveWithOption = moveWithOption
        }
    }

    @discardableResult
    func start() -> Bool {
        lifecycleLock.lock()
        if let tap, thread != nil, !shouldStop {
            if !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            let enabled = CGEvent.tapIsEnabled(tap: tap)
            lifecycleLock.unlock()
            return enabled
        }
        lifecycleLock.unlock()

        stop()

        let semaphore = DispatchSemaphore(value: 0)
        var started = false

        lifecycleLock.lock()
        shouldStop = false
        let worker = Thread { [weak self] in
            guard let self else {
                semaphore.signal()
                return
            }
            let localRunLoop = CFRunLoopGetCurrent()
            let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            let callback: CGEventTapCallBack = { _, type, event, pointer in
                guard let pointer else { return Unmanaged.passUnretained(event) }
                return Unmanaged<DockPinController>.fromOpaque(pointer).takeUnretainedValue().handleEvent(type, event)
            }
            let created = CGEvent.tapCreate(
                tap: .cghidEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: userInfo
            ) ?? CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: userInfo
            )

            guard let created else {
                self.lifecycleLock.withLock {
                    self.thread = nil
                    self.runLoop = nil
                    self.tap = nil
                    self.source = nil
                }
                semaphore.signal()
                return
            }

            let createdSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
            var stoppedEarly = false
            self.lifecycleLock.withLock {
                if self.shouldStop {
                    stoppedEarly = true
                } else {
                    self.runLoop = localRunLoop
                    self.tap = created
                    self.source = createdSource
                }
            }
            if stoppedEarly {
                CFMachPortInvalidate(created)
                semaphore.signal()
                return
            }

            if let createdSource {
                CFRunLoopAddSource(localRunLoop, createdSource, .commonModes)
            }
            CGEvent.tapEnable(tap: created, enable: true)
            started = true
            semaphore.signal()

            while true {
                let stopRequested = self.lifecycleLock.withLock { self.shouldStop }
                if stopRequested { break }
                let result = CFRunLoopRunInMode(.defaultMode, 1.0, false)
                if result == .stopped || result == .finished {
                    let done = self.lifecycleLock.withLock { self.shouldStop }
                    if done { break }
                }
            }

            self.lifecycleLock.withLock {
                if let createdSource {
                    CFRunLoopRemoveSource(localRunLoop, createdSource, .commonModes)
                }
                CFMachPortInvalidate(created)
                if self.tap === created { self.tap = nil }
                if self.source === createdSource { self.source = nil }
                if self.runLoop === localRunLoop { self.runLoop = nil }
                if self.thread === Thread.current { self.thread = nil }
            }
        }
        worker.name = "DockWink.dockPin"
        worker.qualityOfService = .userInteractive
        thread = worker
        lifecycleLock.unlock()

        worker.start()
        _ = semaphore.wait(timeout: .now() + 0.5)
        return started
    }

    func stop() {
        lifecycleLock.lock()
        shouldStop = true
        let activeTap = tap
        let activeSource = source
        let activeRunLoop = runLoop
        tap = nil
        source = nil
        runLoop = nil
        thread = nil
        lifecycleLock.unlock()

        if let activeTap {
            CFMachPortInvalidate(activeTap)
        }
        if let activeRunLoop {
            if let activeSource {
                CFRunLoopPerformBlock(activeRunLoop, CFRunLoopMode.commonModes.rawValue) {
                    CFRunLoopRemoveSource(activeRunLoop, activeSource, .commonModes)
                }
            }
            CFRunLoopStop(activeRunLoop)
            CFRunLoopWakeUp(activeRunLoop)
        }
    }

    deinit {
        stop()
    }

    private func handleEvent(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let activeTap = lifecycleLock.withLock { tap }
            if let activeTap {
                CGEvent.tapEnable(tap: activeTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .mouseMoved else {
            return Unmanaged.passUnretained(event)
        }

        let snapshot = configLock.withLock { config }
        guard !snapshot.zones.isEmpty else {
            return Unmanaged.passUnretained(event)
        }

        let location = event.location
        let deltaY = event.getDoubleValueField(.mouseEventDeltaY)
        let decision = DockPinGeometry.evaluate(
            location: location,
            deltaY: deltaY,
            flags: event.flags,
            zones: snapshot.zones,
            moveWithOption: snapshot.moveWithOption
        )

        switch decision {
        case .pass:
            return Unmanaged.passUnretained(event)
        case .bypassForRepin(let displayID):
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastBypassUptime >= 0.25 {
                lastBypassUptime = now
                DispatchQueue.main.async { [weak self] in
                    self?.onOptionBypass?(displayID)
                }
            }
            return Unmanaged.passUnretained(event)
        case .clamp(let point):
            event.location = point
            if deltaY > 0 {
                event.setDoubleValueField(.mouseEventDeltaY, value: 0)
                event.setIntegerValueField(.mouseEventDeltaY, value: 0)
            }
            let now = ProcessInfo.processInfo.systemUptime
            if location.y > point.y + 1.0, now - lastWarpUptime >= 0.016 {
                lastWarpUptime = now
                CGWarpMouseCursorPosition(point)
            }
            return Unmanaged.passUnretained(event)
        }
    }
}
