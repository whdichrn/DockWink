import AppKit
import ApplicationServices

/// The same activation path is used by menu actions and the real-window integration test.
enum WindowActivator {
    @discardableResult
    static func activate(pid: pid_t, window: WindowRecord) -> Bool {
        let targetPID = window.pid != 0 ? window.pid : pid
        let unminimize = AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        if let app = NSRunningApplication(processIdentifier: targetPID) {
            app.unhide()
            app.activate()
        }
        let raise = AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        _ = AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)

        // Minimized restore animations can swallow the immediate raise/focus request;
        // re-assert focus briefly after unminimizing.
        if window.minimized {
            let element = window.element
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                NSRunningApplication(processIdentifier: targetPID)?.activate()
                _ = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
                _ = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            }
        }
        return raise == .success || unminimize == .success
    }

    static func activateAll(pid: pid_t, windows: [WindowRecord]) {
        let pids = Set(windows.map { $0.pid != 0 ? $0.pid : pid })
        for targetPID in pids {
            if let app = NSRunningApplication(processIdentifier: targetPID) {
                app.unhide()
                app.activate()
            }
        }
        for window in windows.reversed() {
            if window.minimized {
                _ = AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            _ = AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        }
        if let main = windows.first(where: \.isMain) ?? windows.first {
            _ = AXUIElementPerformAction(main.element, kAXRaiseAction as CFString)
            _ = AXUIElementSetAttributeValue(main.element, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
    }

    @discardableResult
    static func minimize(window: WindowRecord) -> Bool {
        AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
    }

    @discardableResult
    static func toggleMinimize(pid: pid_t, window: WindowRecord) -> Bool {
        if window.minimized {
            return activate(pid: pid, window: window)
        }
        return minimize(window: window)
    }

    enum CloseResult {
        case closed, unsupported, unconfirmed
    }

    // A save sheet may appear on a different window from the one just closed.
    // Stop before issuing another close if the app needs a response.
    static func canContinueClosing(pid: pid_t, target: AXUIElement) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let windows = AX.value(app, kAXWindowsAttribute) as? [AXUIElement],
              windows.contains(where: { CFEqual($0, target) }) else { return false }
        for window in windows {
            if AX.value(window, kAXModalAttribute) as? Bool == true
                || AX.string(window, kAXRoleAttribute) == kAXSheetRole
                || AX.isFilePanel(identifier: AX.string(window, kAXIdentifierAttribute))
                // Native AppKit sheets may only appear in AXChildren.
                || AX.children(window).contains(where: { AX.string($0, kAXRoleAttribute) == kAXSheetRole }) {
                return false
            }
        }
        return true
    }

    static func requestClose(window: WindowRecord) -> Bool {
        let target = window.element
        let button: AXUIElement?
        if let ref = AX.value(target, kAXCloseButtonAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() {
            button = (ref as! AXUIElement)
        } else {
            // Only use an explicitly marked window control belonging to this window.
            button = AX.children(target).prefix(32).first {
                AX.string($0, kAXSubroleAttribute) == kAXCloseButtonSubrole
                    && AX.value($0, kAXWindowAttribute).map { CFEqual($0, target) } == true
            }
        }
        if let button {
            guard (AX.value(button, kAXEnabledAttribute) as? Bool) != false else { return false }
            return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
        }
        var actions: CFArray?
        guard AXUIElementCopyActionNames(target, &actions) == .success,
              (actions as? [String])?.contains("AXClose") == true else { return false }
        return AXUIElementPerformAction(target, "AXClose" as CFString) == .success
    }

    static func confirmClose(window: WindowRecord, pid: pid_t) -> CloseResult {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let windows = AX.value(app, kAXWindowsAttribute) as? [AXUIElement] else {
            return NSRunningApplication(processIdentifier: pid) == nil ? .closed : .unconfirmed
        }
        return windows.contains { CFEqual($0, window.element) } ? .unconfirmed : .closed
    }
}
