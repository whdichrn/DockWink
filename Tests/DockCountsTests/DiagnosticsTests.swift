import XCTest
import AppKit
@testable import DockCounts

final class DiagnosticsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    func testLegacySettingsKeepLoggingOffUntilOptIn() throws {
        var settings = try JSONDecoder().decode(AppPreferences.self, from: Data("{}".utf8))
        XCTAssertFalse(settings.diagnosticsEnabled)
        settings.diagnosticsEnabled = true
        XCTAssertEqual(try JSONDecoder().decode(AppPreferences.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testRetentionAndClearOnlyTouchManagedFiles() throws {
        let files = DiagnosticFiles(folder: folder)
        try files.append("old", at: now.addingTimeInterval(-7 * 86400))
        try files.append("recent", at: now.addingTimeInterval(-6 * 86400))
        let other = folder.appendingPathComponent("DockCounts-notes.log")
        try Data("keep".utf8).write(to: other)
        let link = folder.appendingPathComponent("DockCounts-2001-01-01-000001.log")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        try files.prune(at: now)
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(kept.count, 3)
        let actual = try XCTUnwrap(kept.first { $0.lastPathComponent != link.lastPathComponent && $0.lastPathComponent != other.lastPathComponent })
        XCTAssertTrue(try String(contentsOf: actual, encoding: .utf8).contains("recent"))
        try files.clear()
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)), [link.lastPathComponent, other.lastPathComponent])
    }

    func testRotationBoundsSizeAndKeepsNewestEventsAcrossRestarts() throws {
        for n in 1...8 {
            let files = DiagnosticFiles(folder: folder, segmentLimit: 48, capacity: 96)
            try files.append("event=\(n)", at: now)
        }
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(kept.count, 2)
        let data = try kept.map { try Data(contentsOf: $0) }
        XCTAssertLessThanOrEqual(data.map(\.count).reduce(0, +), 96)
        for expected in ["event=7", "event=8"] {
            XCTAssertTrue(data.contains { String(decoding: $0, as: UTF8.self).contains(expected) })
        }
    }

    func testOnlyKnownFilePanelIdentifiersAreExcluded() {
        XCTAssertTrue(AX.isFilePanel(identifier: "open-panel"))
        XCTAssertTrue(AX.isFilePanel(identifier: "save-panel"))
        XCTAssertFalse(AX.isFilePanel(identifier: "Open"))
        XCTAssertFalse(AX.isFilePanel(identifier: "_NS:31"))
        XCTAssertFalse(AX.isFilePanel(identifier: nil))
    }

    func testOneEmptyInventoryDoesNotBlinkAndGeometryCannotConfirmRemoval() {
        var history = BadgeHistory()
        let one = WindowCounts(minimized: 0, total: 1)
        let zero = WindowCounts(minimized: 0, total: 0)
        func update(_ n: WindowCounts, _ offset: Double, sampled: Bool = true) -> WindowCounts? {
            history.resolve(pid: 10, counts: n, sampled: sampled, at: now.addingTimeInterval(offset))
        }
        XCTAssertEqual(update(one, 0), one)
        XCTAssertEqual(update(zero, 0.35), one)
        XCTAssertEqual(update(zero, 0.4, sampled: false), one)
        XCTAssertEqual(update(one, 0.7), one)
        XCTAssertEqual(update(zero, 1.05), one)
        XCTAssertEqual(update(zero, 1.4), zero)
        XCTAssertEqual(update(one, 2), one)
        XCTAssertEqual(update(zero, 4.1), zero)
        XCTAssertEqual(update(one, 5), one)
        history.retain([])
        XCTAssertEqual(update(zero, 5.35), zero)
    }

    func testCloseKeepsFailedAndUnconfirmedRowsAndUsesIdentityAfterReorder() {
        let a = WindowRecord(element: AXUIElementCreateApplication(1), title: "Same", minimized: false)
        let b = WindowRecord(element: AXUIElementCreateApplication(2), title: "Same", minimized: false)
        let state = WindowPickerState(windows: [a, b])
        for result in [WindowActivator.CloseResult.unsupported, .unconfirmed] {
            XCTAssertTrue(state.beginClose(a))
            XCTAssertFalse(state.beginClose(a))
            state.finishClose(a, result: result)
            XCTAssertEqual(state.windows, [a, b])
            XCTAssertEqual(state.closeFailures[a.element], result)
        }
        XCTAssertTrue(state.beginClose(a))
        state.windows = [b, a]
        state.finishClose(a, result: .closed)
        XCTAssertEqual(state.windows, [b])
    }
}
