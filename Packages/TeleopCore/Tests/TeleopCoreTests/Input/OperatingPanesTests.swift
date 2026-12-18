import XCTest
@testable import TeleopCore

/// The operating screen in two halves, on an iPhone Duo's inner screen (951 × 669 pt): one half to press, one to look
/// at, and nothing to be pressed within 8 pt of the fold down the middle or of the system's corner.
final class OperatingPanesTests: XCTestCase {
    typealias Rect = SurfaceLayout.Rect

    private static let corners: [(name: String, rect: Rect?)] = [
        ("corner on the right", Rect(x: 867, y: 0, width: 84, height: 124)),
        ("corner on the left", Rect(x: 0, y: 0, width: 84, height: 124)),
        ("no corner", nil),
    ]
    private static let fold = 475.5

    private func inner(corner: Rect? = Rect(x: 867, y: 0, width: 84, height: 124)) -> SurfaceLayout {
        SurfaceLayout(
            width: 951, height: 669, safeTop: 0, safeBottom: 34, systemCorner: corner, constants: .appendixA)
    }

    func testOnlyAWideScreenHasHalves() {
        for width in [320.0, 402, 440, 466, 700] {
            let layout = SurfaceLayout(width: width, height: 678, safeTop: 0, safeBottom: 34, constants: .appendixA)
            XCTAssertNil(OperatingPanes(layout: layout, nearSideIsRight: true), "\(width)")
            for plan in SystemCornerTests.plans(scale: 678 / 874) {
                XCTAssertEqual(OperatingPlacement(layout: layout, plan: plan).guidePlace, .column, "\(width)")
            }
        }
    }

    func testTheHalvesKeepFromTheFoldAndTheControlsAreOnTheHoldingHandsSide() throws {
        let layout = inner()
        let cs = layout.controlSurface
        for nearSideIsRight in [true, false] {
            let panes = try XCTUnwrap(OperatingPanes(layout: layout, nearSideIsRight: nearSideIsRight))
            XCTAssertEqual(panes.left, Rect(x: 0, y: cs.y, width: 467.5, height: cs.height))
            XCTAssertEqual(panes.right, Rect(x: 483.5, y: cs.y, width: 467.5, height: cs.height))
            XCTAssertEqual(panes.controls, nearSideIsRight ? panes.right : panes.left)
            XCTAssertEqual(panes.looking, nearSideIsRight ? panes.left : panes.right)
        }
    }

    /// Every plan the screen can be in, either hand, the corner on either side or absent: every button is whole within
    /// the controls' half, the voice row within the other while a hold can start, all clear of the corner, none under its minimum size, and
    /// no two over each other. Under the tallest strips the pad's last row ends below the control surface on a phone this
    /// short (1.11.1 did the same); in a half it must not end any lower than on a phone as wide as the half.
    func testEveryControlIsWholeWithinOneHalf() throws {
        for (name, corner) in Self.corners {
            let layout = inner(corner: corner)
            let scale = layout.height / 874
            let cs = layout.controlSurface
            let words = Rect(x: 500, y: cs.y + 16, width: 200, height: 70)
            let phone = SurfaceLayout(
                width: 467.5, height: 669, safeTop: 0, safeBottom: 34, constants: .appendixA)
            let plans = SystemCornerTests.plans(scale: scale)
            let withRoom = plans.filter { !$0.buttonsMode }.map { plan in
                var plan = plan
                plan.stateNeedsRoom = true
                return plan
            }
            for plan in plans + withRoom {
                let placement = OperatingPlacement(layout: layout, plan: plan)
                let panes = try XCTUnwrap(placement.panes)
                let notConnected = !plan.buttonsMode && !plan.linkUp
                let targets = placement.targets(words: notConnected ? words : nil)
                let onPhone = OperatingPlacement(layout: phone, plan: plan).targets()
                var buttons: [OperatingPlacement.Target] = []
                for target in targets {
                    let what = "\(target.name) at \(target.rect), \(name), \(plan)"
                    // The top band runs across the screen, as STOP does.
                    if target.name == "gear" || target.name.hasPrefix("top row") { continue }
                    if let keepOut = layout.cornerKeepOut { XCTAssertFalse(target.rect.intersects(keepOut), what) }
                    XCTAssertTrue(
                        target.rect.maxX <= Self.fold - 8 || target.rect.x >= Self.fold + 8, "over the fold: \(what)")
                    if target.name == "state words" { continue }
                    let half = target.name == "voice row" && !plan.stateNeedsRoom ? panes.looking : panes.controls
                    let lowest = max(half.maxY, onPhone.first { $0.name == target.name }?.rect.maxY ?? 0)
                    XCTAssertTrue(
                        target.rect.x >= half.x && target.rect.maxX <= half.maxX && target.rect.y >= half.y
                            && target.rect.maxY <= lowest + 1e-9, "outside its half: \(what)")
                    let least = ["voice row", "fine panel entry"].contains(target.name) ? 44.0 : 60
                    XCTAssertGreaterThanOrEqual(target.rect.height, least - 1e-9, what)
                    XCTAssertGreaterThanOrEqual(target.rect.width, 60 - 1e-9, what)
                    // Reconnect is drawn over the open fine panel, as on every phone.
                    if !(target.name == "reconnect" && plan.precisionPanelOpen) { buttons.append(target) }
                }
                for (i, one) in buttons.enumerated() {
                    for other in buttons[(i + 1)...] where one.name != "connect word" && other.name != "connect word" {
                        XCTAssertFalse(
                            one.rect.intersects(other.rect), "\(one.name) and \(other.name), \(name), \(plan)")
                    }
                }
            }
        }
    }

    /// The pad in half the inner screen has the sizes of the reference phone: the cross 88 pt a key, the gripper row
    /// 72 pt, and Up from just under the corner.
    func testThePadInAHalfIsAsLargeAsOnTheReferencePhone() throws {
        let layout = inner()
        let placement = OperatingPlacement(
            layout: layout, plan: .init(buttonsMode: true, stripHeight: 96 * layout.height / 874))
        let pad = try XCTUnwrap(placement.pad), buttons = try XCTUnwrap(placement.padLayout).buttons
        XCTAssertEqual(pad.x, 483.5)
        XCTAssertEqual(try XCTUnwrap(buttons[.forward]).width, 88, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(buttons[.open]).height, 72, accuracy: 1e-9)
        XCTAssertEqual(pad.y + (try XCTUnwrap(buttons[.up])).y, 132, accuracy: 1e-9)
        XCTAssertEqual(pad.x + (try XCTUnwrap(buttons[.up])).maxX, 951 - 16, accuracy: 1e-9)
    }

    /// The guide stands in both halves only while the phone moves the arm.
    func testTheGuideLeavesTheControlsHalfWhenItIsNeeded() {
        let layout = inner()
        func place(_ plan: OperatingPlacement.Plan) -> OperatingPlacement.GuidePlace {
            OperatingPlacement(layout: layout, plan: plan).guidePlace
        }
        XCTAssertEqual(place(.init(buttonsMode: false)), .bothHalves)
        XCTAssertEqual(place(.init(buttonsMode: false, voiceEntry: true, nearSideIsRight: false)), .bothHalves)
        XCTAssertEqual(place(.init(buttonsMode: true, stripHeight: 74)), .looking)
        XCTAssertEqual(place(.init(buttonsMode: false, precisionPanelOpen: true)), .looking)
        XCTAssertEqual(place(.init(buttonsMode: false, wideButton: .release)), .looking)
        XCTAssertEqual(place(.init(buttonsMode: false, stateNeedsRoom: true)), .looking)
    }
}
