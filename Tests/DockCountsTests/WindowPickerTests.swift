import XCTest
import AppKit
import ApplicationServices
@testable import DockCounts

final class WindowPickerTests: XCTestCase {
    private func windows() -> [WindowRecord] {
        let el = AXUIElementCreateApplication(1)
        return [
            WindowRecord(element: el, title: "Normal Window", minimized: false, isMain: false),
            WindowRecord(element: el, title: "Minimized Window", minimized: true, isMain: false),
            WindowRecord(element: el, title: "Main Window", minimized: false, isMain: true)
        ]
    }

    func testStateOrdersMainThenActiveThenMinimized() {
        let state = WindowPickerState(windows: windows())
        XCTAssertEqual(state.windows.map(\.title), ["Main Window", "Normal Window", "Minimized Window"])
        XCTAssertEqual(state.windows.map(\.minimized), [false, false, true])
    }

    func testKeyboardSelectionWrapsNumericShortcutsAndRetainsIdentity() {
        let records = [
            WindowRecord(element: AXUIElementCreateApplication(1), title: "Window 0", minimized: false, isMain: true),
            WindowRecord(element: AXUIElementCreateApplication(1), title: "Window 1", minimized: true),
            WindowRecord(element: AXUIElementCreateApplication(1), title: "Window 2", minimized: false)
        ]
        let state = WindowPickerState(windows: records)
        XCTAssertNil(state.selectedWindow, "Opening a menu should not paint a selection before user input")
        state.move(by: -1)
        XCTAssertEqual(state.selectedWindow?.title, "Window 1")
        state.move(by: 1)
        XCTAssertEqual(state.selectedWindow?.title, "Window 0")
        XCTAssertEqual(state.windowForShortcut(1)?.title, "Window 0")
        XCTAssertEqual(state.windowForShortcut(2)?.title, "Window 2")
        XCTAssertEqual(state.windowForShortcut(3)?.title, "Window 1")
        XCTAssertNil(state.windowForShortcut(9))
        state.select(2)
        XCTAssertTrue(state.selectedWindow!.minimized)
        XCTAssertTrue(CFEqual(state.selectedWindow!.element, records[1].element))
        state.select(20)
        XCTAssertEqual(state.selectedIndex, 2)
    }

    func testEmptyPickerHasNoSelectableWindow() {
        let state = WindowPickerState(windows: [])
        state.move(by: 1)
        state.select(0)
        XCTAssertNil(state.selectedWindow)
    }

    func testPickerStaysOnDisplayForAllDockEdges() {
        let visible = CGRect(x: -1200, y: 20, width: 1150, height: 780)
        for edge in ["left", "right", "bottom"] {
            let rect = PickerPlacement.frame(
                icon: CGRect(x: -1200, y: 15, width: 40, height: 40),
                point: CGPoint(x: -1180, y: 25),
                size: CGSize(width: 340, height: 420),
                visible: visible,
                edge: edge
            )
            XCTAssertTrue(visible.contains(rect), "\(edge): \(rect)")
        }
    }

    func testPickerFitsSmallScreens() {
        let visible = CGRect(x: 0, y: 0, width: 300, height: 250)
        let rect = PickerPlacement.frame(
            icon: .zero,
            point: .zero,
            size: CGSize(width: 340, height: 420),
            visible: visible,
            edge: "bottom"
        )
        XCTAssertTrue(visible.contains(rect))
    }

    func testPointerExitClearsHoverButNotKeyboardSelection() {
        let state = WindowPickerState(windows: windows())
        state.select(1)
        state.clearHover(1)
        XCTAssertNil(state.selectedIndex)
        state.move(by: 1)
        XCTAssertEqual(state.selectedIndex, 0)
        state.clearHover(0)
        XCTAssertEqual(state.selectedIndex, 0)
    }

    func testMenuSizesToContentRatherThanOversizedFixedWidth() {
        let size = WindowPickerMetrics.size(name: "Test", windows: windows(), scale: 2)
        XCTAssertLessThan(size.width, 320)
        XCTAssertLessThan(size.height, 180)
    }

    func testAppNameFitsBesideHoverActionsOnStandardAndRetinaDisplays() {
        let name = "Visual Studio Code"
        let title = (name as NSString).size(withAttributes: [.font: WindowPickerMetrics.titleFont]).width
        let rows = [WindowRecord(element: AXUIElementCreateApplication(1), title: "Code", minimized: false)]
        for scale: CGFloat in [1, 2] {
            let width = WindowPickerMetrics.size(name: name, windows: rows, scale: scale).width
            XCTAssertGreaterThanOrEqual(width - WindowPickerMetrics.headerChrome, ceil(title))
            XCTAssertEqual(WindowPickerMetrics.size(name: "Mail", windows: rows, scale: scale).width, 240)
            XCTAssertEqual(WindowPickerMetrics.size(name: String(repeating: name, count: 8), windows: rows, scale: scale).width, 360)
        }
    }

    func testSingleHeaderHasNoExtraMinimizedSection() {
        let mixed = windows()
        let expanded = Array(repeating: mixed[0], count: 3)
        let size = WindowPickerMetrics.size(name: "Test", windows: mixed, scale: 2)
        XCTAssertEqual(size.height, WindowPickerMetrics.size(name: "Test", windows: expanded, scale: 2).height)
        XCTAssertEqual(size.height, 126.5)
    }

    func testMinimizeAllSkipsMinimizedFullScreenAndFixedWindows() {
        let a = AXUIElementCreateApplication(1)
        let eligible = WindowRecord(element: a, title: "Normal", minimized: false)
        let state = WindowPickerState(windows: [
            eligible,
            WindowRecord(element: a, title: "Full", minimized: false, isFullScreen: true),
            WindowRecord(element: a, title: "Fixed", minimized: false, canMinimize: false),
            WindowRecord(element: a, title: "Already minimized", minimized: true)
        ])
        XCTAssertEqual(state.minimizable, [eligible])
        state.toggleMinimizedLocally(at: 0)
        XCTAssertTrue(state.minimizable.isEmpty)
    }

    func testCloseAllRequiresConfirmationAndStopsOnFailure() throws {
        let rows = (1...3).map { WindowRecord(element: AXUIElementCreateApplication(pid_t($0)), title: "Same", minimized: false) }
        for reason in [WindowActivator.CloseResult.unconfirmed, .unsupported] {
            let state = WindowPickerState(windows: rows)
            XCTAssertNil(state.beginCloseAll())
            state.confirmingCloseAll = true
            let first = try XCTUnwrap(state.beginCloseAll())
            XCTAssertTrue(state.beginClose(first))
            XCTAssertNil(state.beginCloseAll())
            let next = try XCTUnwrap(state.finishClose(first, result: .closed))
            XCTAssertEqual(next, rows[1])
            XCTAssertTrue(state.beginClose(next))
            XCTAssertNil(state.finishClose(next, result: reason))
            XCTAssertFalse(state.closingAll)
            XCTAssertEqual(state.windows, [rows[1], rows[2]])
            XCTAssertEqual(state.closeFailures[next.element], reason)
        }
    }

    func testConfirmedBatchFinishesInOrder() {
        let rows = (1...3).map { WindowRecord(element: AXUIElementCreateApplication(pid_t($0)), title: "Same", minimized: false) }
        let state = WindowPickerState(windows: rows)
        state.confirmingCloseAll = true
        var next = state.beginCloseAll()
        for row in rows {
            XCTAssertEqual(next, row)
            XCTAssertTrue(state.beginClose(row))
            next = state.finishClose(row, result: .closed)
        }
        XCTAssertNil(next)
        XCTAssertTrue(state.windows.isEmpty)
        XCTAssertFalse(state.closingAll)
    }
}
