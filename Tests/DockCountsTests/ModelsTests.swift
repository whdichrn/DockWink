import XCTest
import ApplicationServices
@testable import DockCounts

final class ModelsTests: XCTestCase {
    func testCountsLabelUsesCompactSemanticFormatting() {
        XCTAssertEqual(WindowCounts(minimized: 0, total: 1).label, "1")
        XCTAssertEqual(WindowCounts(minimized: 0, total: 3).label, "3")
        XCTAssertEqual(WindowCounts(minimized: 2, total: 5).label, "5↓2")
    }

    func testDockEntryAggregatesMultiplePIDs() {
        let e1 = AXUIElementCreateApplication(101)
        let e2 = AXUIElementCreateApplication(102)
        let w1 = WindowRecord(element: e1, title: "Main", minimized: false, isMain: true, pid: 101)
        let w2 = WindowRecord(element: e2, title: "Draft", minimized: true, isMain: false, pid: 102)
        let entry = DockEntry(
            pid: 101,
            pids: [101, 102],
            name: "Multi",
            url: URL(fileURLWithPath: "/Applications/Multi.app"),
            frame: CGRect(x: 0, y: 0, width: 48, height: 48),
            windows: [w1, w2]
        )
        XCTAssertEqual(entry.pids, [101, 102])
        XCTAssertEqual(entry.counts, WindowCounts(minimized: 1, total: 2))
    }

    func testAccessibilityToAppKitCoordinatesAcrossDisplays() {
        XCTAssertEqual(
            Geometry.appKitRect(CGRect(x: -800, y: -100, width: 50, height: 40), primaryHeight: 900),
            CGRect(x: -800, y: 960, width: 50, height: 40)
        )
        XCTAssertEqual(
            Geometry.appKitRect(CGRect(x: 100, y: 850, width: 40, height: 40), primaryHeight: 900).minY,
            10
        )
    }

    func testHiddenDockIsNotVisible() {
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        XCTAssertFalse(Geometry.isVisible(CGRect(x: -45, y: 300, width: 50, height: 50), screens: screens))
        XCTAssertTrue(Geometry.isVisible(CGRect(x: 0, y: 300, width: 50, height: 50), screens: screens))
    }

    func testBadgeScopeIncludesOnlyTheSelectedDesktopOrDisplay() {
        let left = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let right = left.offsetBy(dx: 1000, dy: 0)
        let dock = CGRect(x: 400, y: 760, width: 200, height: 40)
        let active = WindowRecord(element: AXUIElementCreateApplication(201), title: "Active", minimized: true, pid: 201)
        let otherDisplay = WindowRecord(element: AXUIElementCreateApplication(202), title: "Other display", minimized: false, pid: 202)
        let entry = DockEntry(
            pid: 201, pids: [201, 202], name: "Multi", url: URL(fileURLWithPath: "/Applications/Multi.app"),
            frame: dock, windows: [active, otherDisplay]
        )
        let snapshot = WindowScopeSnapshot(
            displays: [WindowScopeDisplay(id: 1, frame: left), WindowScopeDisplay(id: 2, frame: right)],
            displaySpaces: [1: .init(active: 10, all: [10, 11]), 2: .init(active: 20, all: [20, 21])],
            sharedSpaces: false,
            locations: [
                active.element: .init(spaces: [10], frame: left),
                otherDisplay.element: .init(spaces: [20], frame: right),
            ],
            additionalWindows: [201: [.init(spaces: [11], frame: left)]]
        )
        XCTAssertEqual(snapshot.counts(for: entry, scope: .currentDesktop, dockFrame: dock), WindowCounts(minimized: 1, total: 1))
        XCTAssertEqual(snapshot.counts(for: entry, scope: .currentDisplay, dockFrame: dock), WindowCounts(minimized: 1, total: 2))
        XCTAssertEqual(snapshot.counts(for: entry, scope: .allWindows, dockFrame: dock), WindowCounts(minimized: 1, total: 3))
        let movedDock = dock.offsetBy(dx: 1000, dy: 0)
        XCTAssertEqual(snapshot.counts(for: entry, scope: .currentDesktop, dockFrame: movedDock), WindowCounts(minimized: 0, total: 1))
        XCTAssertEqual(snapshot.counts(for: entry, scope: .currentDisplay, dockFrame: movedDock), WindowCounts(minimized: 0, total: 1))
        XCTAssertEqual(snapshot.counts(for: entry, scope: .currentDisplay, dockFrame: nil), entry.counts)
    }

    func testSharedDesktopSpansDisplaysAndCurrentDisplayUsesWindowBounds() {
        let left = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        let right = left.offsetBy(dx: 1000, dy: 0)
        let dock = CGRect(x: -600, y: 760, width: 200, height: 40)
        let window = WindowRecord(element: AXUIElementCreateApplication(201), title: "Right", minimized: false)
        let entry = DockEntry(
            pid: 201, name: "App", url: URL(fileURLWithPath: "/Applications/App.app"), frame: dock, windows: [window]
        )
        let spaces = WindowScopeSnapshot.DisplaySpaces(active: 10, all: [10, 11])
        let snapshot = WindowScopeSnapshot(
            displays: [WindowScopeDisplay(id: 1, frame: left), WindowScopeDisplay(id: 2, frame: right)],
            displaySpaces: [1: spaces, 2: spaces],
            sharedSpaces: true,
            locations: [window.element: .init(spaces: [10], frame: right)],
            additionalWindows: [201: [.init(spaces: [11], frame: left), .init(spaces: [11], frame: right)]]
        )
        XCTAssertEqual(snapshot.counts(for: entry, scope: .currentDesktop, dockFrame: dock), WindowCounts(minimized: 0, total: 1))
        XCTAssertEqual(snapshot.counts(for: entry, scope: .currentDisplay, dockFrame: dock), WindowCounts(minimized: 0, total: 1))
        XCTAssertEqual(snapshot.counts(for: entry, scope: .allWindows, dockFrame: dock), WindowCounts(minimized: 0, total: 3))
    }

    func testTabGroupCollapsingAndOverlappingIndependentWindows() {
        let baseFrame = CGRect(x: 120, y: 80, width: 900, height: 640)
        func makeCandidate(
            id: Int,
            title: String,
            minimized: Bool = true,
            frame: CGRect? = baseFrame,
            tabTitles: [String] = []
        ) -> AX.WindowTabGrouper.Candidate {
            let record = WindowRecord(
                element: AXUIElementCreateApplication(pid_t(200 + id)),
                title: title,
                minimized: minimized,
                isMain: false,
                pid: 200
            )
            return AX.WindowTabGrouper.Candidate(record: record, frame: frame, tabTitles: tabTitles)
        }

        // 1. Reordered minimized 3-tab group collapses to the host window.
        let groupResult = AX.WindowTabGrouper.collapse([
            makeCandidate(id: 1, title: "Alpha", tabTitles: ["Alpha", "Beta", "Gamma"]),
            makeCandidate(id: 2, title: "Gamma"),
            makeCandidate(id: 3, title: "Beta"),
        ])
        XCTAssertEqual(groupResult.map(\.title), ["Alpha"])

        // 2. Completely overlapping independent minimized windows without AXTabGroup are never collapsed.
        let independentResult = AX.WindowTabGrouper.collapse([
            makeCandidate(id: 1, title: "Alpha"),
            makeCandidate(id: 2, title: "Alpha"),
            makeCandidate(id: 3, title: "Gamma"),
        ])
        XCTAssertEqual(independentResult.map(\.title), ["Alpha", "Alpha", "Gamma"])

        // 3. Merged 3-tab group plus an overlapping independent window (unique or duplicate title) keeps both.
        let mixedUniqueResult = AX.WindowTabGrouper.collapse([
            makeCandidate(id: 1, title: "Alpha", tabTitles: ["Alpha", "Beta", "Gamma"]),
            makeCandidate(id: 2, title: "Gamma"),
            makeCandidate(id: 3, title: "Beta"),
            makeCandidate(id: 4, title: "Delta"),
        ])
        XCTAssertEqual(mixedUniqueResult.map(\.title), ["Alpha", "Delta"])

        let mixedDuplicateTitleResult = AX.WindowTabGrouper.collapse([
            makeCandidate(id: 1, title: "Alpha", tabTitles: ["Alpha", "Beta", "Gamma"]),
            makeCandidate(id: 2, title: "Gamma"),
            makeCandidate(id: 3, title: "Beta"),
            makeCandidate(id: 4, title: "Beta"),
        ])
        XCTAssertEqual(mixedDuplicateTitleResult.map(\.title), ["Alpha", "Beta"])

        // 4. Duplicate tab titles inside the same group collapse cleanly via multiset slots.
        let duplicateTabsResult = AX.WindowTabGrouper.collapse([
            makeCandidate(id: 1, title: "Untitled", tabTitles: ["Untitled", "Untitled", "Notes"]),
            makeCandidate(id: 2, title: "Untitled"),
            makeCandidate(id: 3, title: "Notes"),
        ])
        XCTAssertEqual(duplicateTabsResult.map(\.title), ["Untitled"])

        // 5. Two separate minimized tab groups at the same frame remain 2 entries.
        let twoGroupsResult = AX.WindowTabGrouper.collapse([
            makeCandidate(id: 1, title: "Alpha", tabTitles: ["Alpha", "Beta"]),
            makeCandidate(id: 2, title: "Beta"),
            makeCandidate(id: 3, title: "One", tabTitles: ["One", "Two"]),
            makeCandidate(id: 4, title: "Two"),
        ])
        XCTAssertEqual(twoGroupsResult.map(\.title), ["Alpha", "One"])

        // 6. Non-minimized or different-frame windows are never absorbed.
        let nonMatchingResult = AX.WindowTabGrouper.collapse([
            makeCandidate(id: 1, title: "Alpha", tabTitles: ["Alpha", "Beta", "Gamma"]),
            makeCandidate(id: 2, title: "Beta", minimized: false, frame: baseFrame),
            makeCandidate(id: 3, title: "Gamma", minimized: true, frame: baseFrame.offsetBy(dx: 10, dy: 0)),
        ])
        XCTAssertEqual(nonMatchingResult.map(\.title), ["Alpha", "Beta", "Gamma"])
    }

    func testTabGroupMatchesPrimaryWindowTitlesWhenAXTitleIncludesSubtitle() {
        let frame = CGRect(x: 120, y: 80, width: 900, height: 640)
        let titles = ["Alpha", "Beta", "Gamma"]
        func candidate(_ id: Int, title: String, primaryTitle: String?, tabTitles: [String] = []) -> AX.WindowTabGrouper.Candidate {
            let record = WindowRecord(element: AXUIElementCreateApplication(pid_t(200 + id)), title: title, minimized: true)
            return .init(record: record, frame: frame, tabTitles: tabTitles, primaryTitle: primaryTitle)
        }

        let host = candidate(1, title: "Alpha – Projection A", primaryTitle: "Alpha", tabTitles: titles)
        let beta = candidate(2, title: "Beta – Projection B", primaryTitle: "Beta")
        let gamma = candidate(3, title: "Gamma – Projection C", primaryTitle: "Gamma")
        let independent = candidate(4, title: "Alpha – Projection D", primaryTitle: "Alpha")
        let samePrefix = candidate(5, title: "Beta notes – Projection B", primaryTitle: "Beta notes")
        let result = AX.WindowTabGrouper.collapse([host, independent, gamma, samePrefix, beta])
        XCTAssertEqual(result.map(\.title), [host.record.title, independent.record.title, samePrefix.record.title])
    }

    func testTabGroupUsesSpaceMembershipWhenBackingWindowHasAnOldFrame() {
        let frame = CGRect(x: 200, y: 30, width: 920, height: 800)
        let oldFrame = CGRect(x: 55, y: 35, width: 1210, height: 790)
        func candidate(_ id: Int, title: String, frame: CGRect, titles: [String] = [], hasSpace: Bool?) -> AX.WindowTabGrouper.Candidate {
            let record = WindowRecord(element: AXUIElementCreateApplication(pid_t(200 + id)), title: title, minimized: true)
            return .init(record: record, frame: frame, tabTitles: titles, hasSpace: hasSpace)
        }

        let host = candidate(1, title: "Alpha", frame: frame, titles: ["Alpha", "Beta"], hasSpace: true)
        let independent = candidate(2, title: "Beta", frame: frame, hasSpace: true)
        let backing = candidate(3, title: "Beta", frame: oldFrame, hasSpace: false)
        XCTAssertEqual(AX.WindowTabGrouper.collapse([host, independent, backing]), [host.record, independent.record])

        let unknown = candidate(4, title: "Beta", frame: oldFrame, hasSpace: nil)
        XCTAssertEqual(AX.WindowTabGrouper.collapse([host, unknown]), [host.record, unknown.record])
    }

    func testIdenticalTabGroupsKeepBothHostsWhenSpaceMembershipIsUnavailable() {
        let frame = CGRect(x: 120, y: 80, width: 900, height: 640)
        let titles = ["Alpha", "Beta"]
        func candidate(_ id: Int, title: String, tabs: [String] = []) -> AX.WindowTabGrouper.Candidate {
            let record = WindowRecord(element: AXUIElementCreateApplication(pid_t(200 + id)), title: title, minimized: true)
            return .init(record: record, frame: frame, tabTitles: tabs)
        }

        let alphaHost = candidate(1, title: "Alpha", tabs: titles)
        let betaHost = candidate(2, title: "Beta", tabs: titles)
        let betaTab = candidate(3, title: "Beta")
        let alphaTab = candidate(4, title: "Alpha")
        XCTAssertEqual(AX.WindowTabGrouper.collapse([alphaHost, betaHost, betaTab, alphaTab]), [alphaHost.record, betaHost.record])
    }
}
