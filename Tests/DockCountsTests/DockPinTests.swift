import XCTest
import AppKit
@testable import DockCounts

final class DockPinTests: XCTestCase {
    private func display(
        id: CGDirectDisplayID,
        frame: CGRect,
        isPrimary: Bool = false,
        uuid: String? = nil,
        vendor: UInt32 = 100,
        model: UInt32 = 200,
        serial: UInt32 = 0,
        name: String? = nil
    ) -> DockPinDisplay {
        DockPinDisplay(
            id: id,
            frame: frame,
            isPrimary: isPrimary,
            fingerprint: DisplayFingerprint(
                uuid: uuid ?? "UUID-\(id)",
                vendor: vendor,
                model: model,
                serial: serial == 0 ? id : serial,
                name: name ?? "Display \(id)"
            )
        )
    }

    func testSideBySideDisplaysBlockOnlyNonTargetBottomEdges() {
        let left = display(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), isPrimary: true)
        let right = display(id: 2, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))

        let zones = DockPinGeometry.blockedZones(
            displays: [left, right],
            targetID: 1,
            orientation: .bottom
        )

        XCTAssertEqual(zones.count, 1)
        XCTAssertEqual(zones[0].displayID, 2)
        XCTAssertEqual(zones[0].minX, 1512)
        XCTAssertEqual(zones[0].maxX, 4072)
        XCTAssertEqual(zones[0].triggerY, 1438)
        XCTAssertEqual(zones[0].safeY, 1437.5)
        XCTAssertEqual(zones[0].maxY, 1440)
    }

    func testVerticallyStackedDisplaysLeaveSharedBorderOpenAndBlockOverhangs() {
        let externalTop = display(id: 10, frame: CGRect(x: -500, y: -1440, width: 2560, height: 1440))
        let laptopBottom = display(id: 11, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), isPrimary: true)

        let zones = DockPinGeometry.blockedZones(
            displays: [externalTop, laptopBottom],
            targetID: 11,
            orientation: .bottom
        )

        // externalTop spans [-500, 2060]; laptopBottom sits directly beneath [0, 1512].
        // Shared crossing [0, 1512] stays open, while left/right exposed overhangs remain guarded.
        XCTAssertEqual(zones.count, 2)
        XCTAssertEqual(zones[0].minX, -500)
        XCTAssertEqual(zones[0].maxX, 0)
        XCTAssertEqual(zones[1].minX, 1512)
        XCTAssertEqual(zones[1].maxX, 2060)
    }

    func testTShapedThreeDisplayLayoutComputesExposedSegments() {
        let topWide = display(id: 1, frame: CGRect(x: 0, y: -1080, width: 3000, height: 1080))
        let bottomCenter = display(id: 2, frame: CGRect(x: 1000, y: 0, width: 1000, height: 900), isPrimary: true)
        let bottomRight = display(id: 3, frame: CGRect(x: 2000, y: 0, width: 1000, height: 900))

        let zones = DockPinGeometry.blockedZones(
            displays: [topWide, bottomCenter, bottomRight],
            targetID: 2,
            orientation: .bottom
        )

        XCTAssertEqual(zones.count, 2)
        XCTAssertEqual(zones[0].displayID, 1)
        XCTAssertEqual(zones[0].minX, 0)
        XCTAssertEqual(zones[0].maxX, 1000)
        XCTAssertEqual(zones[1].displayID, 3)
        XCTAssertEqual(zones[1].minX, 2000)
        XCTAssertEqual(zones[1].maxX, 3000)
    }

    func testSingleDisplayAndNonBottomOrientationsProduceNoBlockedZones() {
        let primary = display(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), isPrimary: true)
        let secondary = display(id: 2, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080))

        XCTAssertTrue(DockPinGeometry.blockedZones(displays: [primary], targetID: 1, orientation: .bottom).isEmpty)
        XCTAssertTrue(DockPinGeometry.blockedZones(displays: [primary, secondary], targetID: 1, orientation: .left).isEmpty)
        XCTAssertTrue(DockPinGeometry.blockedZones(displays: [primary, secondary], targetID: 1, orientation: .right).isEmpty)
        XCTAssertTrue(DockPinGeometry.blockedZones(displays: [primary, secondary], targetID: 99, orientation: .bottom).isEmpty)
    }

    func testEvaluateClampingUpwardEscapeAndOptionMoveBehavior() {
        let primary = display(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), isPrimary: true)
        let secondary = display(id: 2, frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440))
        let zones = DockPinGeometry.blockedZones(displays: [primary, secondary], targetID: 1, orientation: .bottom)

        // Downward push at bottom edge clamps Y while keeping X.
        XCTAssertEqual(
            DockPinGeometry.evaluate(
                location: CGPoint(x: 2000, y: 1439.5),
                deltaY: 4,
                flags: [],
                zones: zones,
                moveWithOption: true
            ),
            .clamp(CGPoint(x: 2000, y: 1437.5))
        )

        // Horizontal slide inside guard band still clamps Y.
        XCTAssertEqual(
            DockPinGeometry.evaluate(
                location: CGPoint(x: 2100, y: 1438.2),
                deltaY: 0,
                flags: [],
                zones: zones,
                moveWithOption: true
            ),
            .clamp(CGPoint(x: 2100, y: 1437.5))
        )

        // Moving back up escapes immediately.
        XCTAssertEqual(
            DockPinGeometry.evaluate(
                location: CGPoint(x: 2000, y: 1439.0),
                deltaY: -2,
                flags: [],
                zones: zones,
                moveWithOption: true
            ),
            .pass
        )

        // Target screen passes freely.
        XCTAssertEqual(
            DockPinGeometry.evaluate(
                location: CGPoint(x: 700, y: 899.5),
                deltaY: 5,
                flags: [],
                zones: zones,
                moveWithOption: true
            ),
            .pass
        )

        // Holding Option allows move-and-re-pin when enabled.
        XCTAssertEqual(
            DockPinGeometry.evaluate(
                location: CGPoint(x: 2000, y: 1439.5),
                deltaY: 3,
                flags: .maskAlternate,
                zones: zones,
                moveWithOption: true
            ),
            .bypassForRepin(2)
        )

        // Disabling Option transfer or combining Command/Control keeps clamping.
        XCTAssertEqual(
            DockPinGeometry.evaluate(
                location: CGPoint(x: 2000, y: 1439.5),
                deltaY: 3,
                flags: .maskAlternate,
                zones: zones,
                moveWithOption: false
            ),
            .clamp(CGPoint(x: 2000, y: 1437.5))
        )
        XCTAssertEqual(
            DockPinGeometry.evaluate(
                location: CGPoint(x: 2000, y: 1439.5),
                deltaY: 3,
                flags: [.maskAlternate, .maskCommand],
                zones: zones,
                moveWithOption: true
            ),
            .clamp(CGPoint(x: 2000, y: 1437.5))
        )
    }

    func testDisplayFingerprintResolutionMatchesUUIDSerialModelAndDisconnected() {
        let primary = display(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), isPrimary: true, uuid: "UUID-BUILTIN", vendor: 1552, model: 4096, serial: 1, name: "Built-in")
        let studio = display(id: 2, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), uuid: "UUID-STUDIO-A", vendor: 1552, model: 44606, serial: 9988, name: "Studio Display")
        let connected = [primary, studio]

        XCTAssertEqual(DockPinDisplay.resolve(target: .primary, in: connected)?.id, 1)
        XCTAssertEqual(DockPinDisplay.resolve(target: .display(studio.fingerprint), in: connected)?.id, 2)

        // Falls back to vendor/model/serial if UUID rotates across ports.
        let rotatedUUID = DisplayFingerprint(uuid: "UUID-OTHER", vendor: 1552, model: 44606, serial: 9988, name: "Studio Display")
        XCTAssertEqual(DockPinDisplay.resolve(target: .display(rotatedUUID), in: connected)?.id, 2)

        // Falls back to unique vendor/model when serial is absent.
        let noSerial = DisplayFingerprint(uuid: nil, vendor: 1552, model: 44606, serial: 0, name: "Studio Display")
        XCTAssertEqual(DockPinDisplay.resolve(target: .display(noSerial), in: connected)?.id, 2)

        // Disconnected external display resolves to nil.
        let missing = DisplayFingerprint(uuid: "UUID-DELL", vendor: 4268, model: 16800, serial: 777, name: "DELL")
        XCTAssertNil(DockPinDisplay.resolve(target: .display(missing), in: connected))
    }

    func testPendingDockPinTransferConfirmationWindow() {
        let now = Date()
        let transfer = PendingDockPinTransfer(displayID: 2, expiresAt: now.addingTimeInterval(2.5))

        XCTAssertTrue(transfer.matches(dockDisplayID: 2, at: now.addingTimeInterval(1.0)))
        XCTAssertFalse(transfer.matches(dockDisplayID: 1, at: now.addingTimeInterval(1.0)))
        XCTAssertFalse(transfer.matches(dockDisplayID: nil, at: now.addingTimeInterval(1.0)))
        XCTAssertFalse(transfer.matches(dockDisplayID: 2, at: now.addingTimeInterval(3.0)))
    }
}
