import XCTest
@testable import TeleopCore

/// The system's corner on an iPhone Duo (the pill with the camera, the time and Wi-Fi): where it comes from, the zone
/// that ignores a touch there, and controls that keep clear of it. Sizes and corners as measured on the iOS 27.1
/// simulator: the cover screen 466 × 678 pt with its corner at (382, 0, 84, 174), the inner screen 951 × 669 pt with
/// its corner at (867, 0, 84, 124), a bottom safe area of 34 pt on both.
final class SystemCornerTests: XCTestCase {
    typealias Rect = SurfaceLayout.Rect

    struct Screen {
        var name: String
        var width, height: Double
        var corner: Rect
    }

    static let duo = [
        Screen(name: "cover 466 x 678", width: 466, height: 678, corner: Rect(x: 382, y: 0, width: 84, height: 174)),
        Screen(name: "inner 951 x 669", width: 951, height: 669, corner: Rect(x: 867, y: 0, width: 84, height: 124)),
    ]

    /// Phones with no side safe area, so no corner: the reference phone, an SE, a mini, a Pro Max.
    static let plain: [(Double, Double, Double, Double)] = [
        (402, 874, 62, 34), (375, 667, 20, 0), (375, 812, 50, 34), (440, 956, 62, 34),
    ]

    func layout(_ screen: Screen, corner: Bool = true) -> SurfaceLayout {
        SurfaceLayout(
            width: screen.width, height: screen.height, safeTop: 0, safeBottom: 34,
            systemCorner: corner ? screen.corner : nil, constants: .appendixA)
    }

    // MARK: Where the corner comes from

    func testTheCornerIsTheSideSafeAreaAboveTheBarRegion() {
        // The measured values: a right safe area of 84 pt and the right bar region starting at y 174 or 124.
        XCTAssertEqual(
            SystemCorner.rect(width: 466, safeLeft: 0, safeRight: 84, barTop: { $0 ? 174 : 17 }),
            Rect(x: 382, y: 0, width: 84, height: 174))
        XCTAssertEqual(
            SystemCorner.rect(width: 951, safeLeft: 0, safeRight: 84, barTop: { $0 ? 124 : 16 }),
            Rect(x: 867, y: 0, width: 84, height: 124))
        // The bar on the leading side: the corner is on the left.
        XCTAssertEqual(
            SystemCorner.rect(width: 466, safeLeft: 84, safeRight: 0, barTop: { $0 ? nil : 174 }),
            Rect(x: 0, y: 0, width: 84, height: 174))
    }

    func testNoSideSafeAreaOrNoBarRegionIsNoCorner() {
        XCTAssertNil(SystemCorner.rect(width: 402, safeLeft: 0, safeRight: 0, barTop: { _ in 120 }))
        XCTAssertNil(SystemCorner.rect(width: 466, safeLeft: 0, safeRight: 84, barTop: { _ in nil }))
        XCTAssertNil(SystemCorner.rect(width: 466, safeLeft: 0, safeRight: 84, barTop: { _ in 0 }))
    }

    // MARK: The zone

    func testATouchInTheCornerIsInTheCornersZone() {
        let cover = layout(Self.duo[0])
        XCTAssertEqual(cover.zone(x: 400, y: 20), .systemCorner, "level with the top band")
        XCTAssertEqual(cover.zone(x: 400, y: 120), .systemCorner, "level with the control surface")
        XCTAssertEqual(cover.zone(x: 382, y: 173.9), .systemCorner)
        XCTAssertEqual(cover.zone(x: 381.9, y: 20), .topBand, "the top band left of the corner still resets")
        XCTAssertEqual(cover.zone(x: 400, y: 174), .controlSurface, "under the corner the right edge works")
        XCTAssertEqual(cover.zone(x: 20, y: 20), .gear)
        XCTAssertEqual(cover.zone(x: 400, y: 600), .bottomBand, "STOP reaches the right edge")
    }

    /// Ignored as the gap is: no countdown, no hold, nothing sent, while the same touch left of it counts.
    func testTheRulesIgnoreATouchThatBeginsInTheCorner() {
        let corner = Rect(x: 318, y: 0, width: 84, height: 200)
        let layout = SurfaceLayout(
            width: 402, height: 874, safeTop: 62, safeBottom: 34, systemCorner: corner, constants: .appendixA)
        for scheme in [InputScheme.screenTurns, .keyTurns] {
            for point in [SIMD2<Double>(360, 90), SIMD2(360, 160)] {
                var rig = ArbiterRig(scheme)
                rig.arbiter.layout = layout
                var commands = rig.touchDown(1, at: point)
                XCTAssertFalse(rig.arbiter.isHoldingAnInput, "\(scheme) at \(point)")
                commands += rig.wait(0.5)
                commands += rig.wait(3)
                commands += rig.lift(1)
                XCTAssertEqual(commands, [], "\(scheme) at \(point)")
            }
            var rig = ArbiterRig(scheme)
            rig.arbiter.layout = layout
            rig.touchDown(1, at: SIMD2(200, 90))
            XCTAssertFalse(rig.wait(1).isEmpty, "\(scheme): the top band left of the corner counts down to a reset")
        }
    }

    func testACornerOnTheLeftMovesTheGearOutOfItsWay() {
        let left = SurfaceLayout(
            width: 466, height: 678, safeTop: 0, safeBottom: 34, systemCorner: Rect(x: 0, y: 0, width: 84, height: 174),
            constants: .appendixA)
        XCTAssertEqual(left.gear.x, 92)
        XCTAssertEqual(left.zone(x: 100, y: 20), .gear)
        XCTAssertEqual(left.zone(x: 40, y: 20), .systemCorner)
        XCTAssertEqual(left.topRow.x, left.gear.maxX + 4)
        XCTAssertFalse(left.topRow.intersects(left.cornerKeepOut!))
        XCTAssertFalse(left.gear.intersects(left.cornerKeepOut!))
    }

    // MARK: The gear

    /// On an iPhone Duo the gear is drawn past the strip the edge-grip filter drops. On the inner screen, either way
    /// round and with or without the system's corner, its top left corner lies on the arc of the glass's own corner.
    func testOnAnIPhoneDuoTheGearStartsPastTheEdgeStripAndTheRoundedCorner() {
        let cover = layout(Self.duo[0])
        XCTAssertEqual(cover.gear.x, 12)
        XCTAssertEqual(cover.gearTouch.x, 0)
        XCTAssertEqual(cover.gearTouch.maxX, 56, accuracy: 1e-9)
        XCTAssertEqual(cover.topRow.x, 60, accuracy: 1e-9)
        XCTAssertEqual(cover.resetHintInset, 0)

        let turned = Screen(
            name: "inner 669 x 951", width: 669, height: 951, corner: Rect(x: 585, y: 0, width: 84, height: 124))
        for (screen, x) in [(Self.duo[1], 38.62), (turned, 33.56)] {
            for corner in [true, false] {
                let inner = layout(screen, corner: corner)
                let what = "\(screen.name), corner \(corner)"
                XCTAssertEqual(inner.gear.x, x, accuracy: 0.01, what)
                let dx = 55 - inner.gear.x, dy = 55 - inner.gear.y
                XCTAssertEqual((dx * dx + dy * dy).squareRoot(), 55, accuracy: 1e-6, what)
                XCTAssertEqual(inner.gearTouch.x, 0, what)
                XCTAssertEqual(inner.gearTouch.maxX, inner.gear.maxX, accuracy: 1e-9, what)
                XCTAssertEqual(inner.topRow.x, inner.gear.maxX + 4, accuracy: 1e-9, what)
                XCTAssertEqual(inner.resetHintInset, 0, what)
            }
        }
    }

    /// The glass left of the inner screen's gear is the gear's, not the reset hold's.
    func testAFingerRestingLeftOfTheInnerScreensGearStartsNoReset() {
        for scheme in [InputScheme.screenTurns, .keyTurns] {
            var rig = ArbiterRig(scheme)
            rig.arbiter.layout = layout(Self.duo[1])
            var commands = rig.touchDown(1, at: SIMD2(20, 24))
            commands += rig.wait(3)
            commands += rig.lift(1)
            XCTAssertEqual(commands, [], "\(scheme)")
        }
    }

    // MARK: Keeping clear

    /// The lift column starts 8 pt under the corner and Up and Down share the rest down to where Down ended, never
    /// under the minimum.
    func testTheLiftColumnStartsUnderTheCorner() {
        for screen in Self.duo {
            let with = OperatingPlacement(
                layout: layout(screen), plan: .init(buttonsMode: true, stripHeight: 96 * screen.height / 874))
            let without = OperatingPlacement(
                layout: layout(screen, corner: false),
                plan: .init(buttonsMode: true, stripHeight: 96 * screen.height / 874))
            let pad = with.pad!
            let up = with.padLayout!.buttons[.up]!, down = with.padLayout!.buttons[.down]!
            let oldUp = without.padLayout!.buttons[.up]!, oldDown = without.padLayout!.buttons[.down]!
            guard oldUp.y + pad.y < screen.corner.maxY + 8 else {
                XCTAssertEqual(up, oldUp, "\(screen.name): clear of the corner already, nothing moves")
                continue
            }
            XCTAssertEqual(pad.y + up.y, screen.corner.maxY + 8, accuracy: 1e-9, screen.name)
            XCTAssertEqual(down.maxY, oldDown.maxY, accuracy: 1e-9, screen.name)
            XCTAssertEqual(up.height, down.height, accuracy: 1e-9, screen.name)
            XCTAssertGreaterThanOrEqual(up.height, ButtonPadLayout.minimumTargetPt, screen.name)
            XCTAssertLessThan(up.height, oldUp.height, screen.name)
            for button in ButtonID.allCases where button != .up && button != .down {
                XCTAssertEqual(with.padLayout!.buttons[button], without.padLayout!.buttons[button], "\(button)")
            }
            XCTAssertEqual(with.padLayout!.speedSwitch, without.padLayout!.speedSwitch)
        }
    }

    /// The plans the operating screen can be in, for every mode: the strip's heights in buttons mode as the screen
    /// builds them (practice, stopped with and without the recording line and the release, paused while stopped,
    /// reconnect), and the phone modes with each bottom row, the fine panel, and either wide button.
    static func plans(scale: Double) -> [OperatingPlacement.Plan] {
        let wide = OperatingPlacement.wideButtonHeight(scale: scale)
        var heights: [Double] = []
        for practice in [0.0, 24 * scale] {
            let base = 96 * scale + practice
            heights += [
                base, base + 34 * scale, base + 34 * scale + wide + 12 * scale,
                base + 34 * scale + 44 * scale + wide + 12 * scale, base + 34 * scale + wide + 12 * scale,
            ]
        }
        var plans: [OperatingPlacement.Plan] = []
        for hand in [true, false] {
            for height in heights {
                for wideButton in [nil] + OperatingPlacement.WideButton.allCases.map(Optional.some) {
                    plans.append(
                        .init(buttonsMode: true, stripHeight: height, wideButton: wideButton, nearSideIsRight: hand))
                }
            }
            for wideButton in [nil] + OperatingPlacement.WideButton.allCases.map(Optional.some) {
                for panel in [false, true] {
                    for linkUp in [false, true] {
                        for voiceEntry in [false, true] {
                            plans.append(
                                .init(
                                    buttonsMode: false, wideButton: wideButton, precisionPanelOpen: panel,
                                    linkUp: linkUp, voiceEntry: voiceEntry, nearSideIsRight: hand))
                        }
                    }
                }
            }
        }
        return plans
    }

    /// Nothing a finger can press reaches within 8 pt of the corner, on either screen, in any plan. The not-connected
    /// word sits at the top of the control surface, where the state words begin.
    func testNoControlReachesWithin8PointsOfTheCorner() {
        assertNoControlReachesTheCorner(on: Self.duo)
    }

    /// The same with the corner on the left, as on a phone whose bar is on the leading side.
    func testNoControlReachesWithin8PointsOfACornerOnTheLeft() {
        let mirrored = Self.duo.map { screen in
            var left = screen
            left.name += ", corner on the left"
            left.corner.x = 0
            return left
        }
        assertNoControlReachesTheCorner(on: mirrored)
    }

    private func assertNoControlReachesTheCorner(on screens: [Screen]) {
        for screen in screens {
            let layout = layout(screen)
            let keepOut = layout.cornerKeepOut!
            let scale = screen.height / 874
            let cs = layout.controlSurface
            let words = Rect(x: 120, y: cs.y + 10 * scale, width: 200, height: 70)
            for plan in Self.plans(scale: scale) {
                let placement = OperatingPlacement(layout: layout, plan: plan)
                for target in placement.targets(words: plan.buttonsMode ? nil : words) {
                    XCTAssertFalse(
                        target.rect.intersects(keepOut),
                        "\(target.name) at \(target.rect) reaches the corner's 8 pt margin on the \(screen.name) "
                            + "screen, \(plan)")
                }
            }
        }
    }

    // MARK: No corner, nothing changes

    /// With no corner every rectangle is the one the screen drew before the corner existed. A screen wide enough for
    /// two halves is laid out anew (`OperatingPanesTests`).
    func testWithNoCornerEverythingIsWhereItWas() {
        for (width, height, safeTop, safeBottom) in Self.plain + [(466, 678, 0, 34)] {
            let layout = SurfaceLayout(
                width: width, height: height, safeTop: safeTop, safeBottom: safeBottom, constants: .appendixA)
            let what = "\(width) x \(height)"
            XCTAssertNil(layout.cornerKeepOut)
            XCTAssertEqual(layout.gear.x, 0, what)
            XCTAssertEqual(
                layout.topRow,
                Rect(
                    x: layout.gear.maxX + 4, y: safeTop, width: width - layout.gear.maxX - 16,
                    height: layout.topBand.maxY - safeTop), what)
            let cs = layout.controlSurface
            let scale = height / 874
            let wide = max(60, 60 * scale)
            for plan in Self.plans(scale: scale) {
                let placement = OperatingPlacement(layout: layout, plan: plan)
                XCTAssertEqual(placement.stateWordsInset, 16, what)
                if plan.buttonsMode {
                    let strip = Rect(x: cs.x, y: cs.y, width: cs.width, height: min(plan.stripHeight, cs.height))
                    XCTAssertEqual(placement.strip, strip, what)
                    XCTAssertEqual(
                        placement.pad, Rect(x: cs.x, y: strip.maxY, width: cs.width, height: cs.maxY - strip.maxY))
                    if plan.wideButton != nil {
                        XCTAssertEqual(
                            placement.wideButton,
                            Rect(x: cs.x + 16, y: strip.maxY - 8 * scale - wide, width: cs.width - 32, height: wide))
                    }
                } else if placement.wideButton != nil {
                    XCTAssertEqual(
                        placement.wideButton,
                        Rect(x: cs.x + 16, y: cs.maxY - 10 * scale - wide, width: cs.width - 32, height: wide))
                }
                if let panel = placement.precisionPanel {
                    let panelHeight = min(400, cs.height - 64)
                    XCTAssertEqual(panel, Rect(x: cs.x, y: cs.maxY - panelHeight, width: cs.width, height: panelHeight))
                }
                if let pad = placement.pad {
                    XCTAssertEqual(
                        placement.padLayout,
                        ButtonPadLayout.make(
                            width: pad.width, height: pad.height, nearSideIsRight: plan.nearSideIsRight),
                        what)
                }
                if let open = placement.precisionOpen {
                    XCTAssertEqual(open, Rect(x: cs.maxX - 144, y: cs.maxY - 52, width: 128, height: 44))
                }
                if let axis = placement.voiceAxis {
                    XCTAssertEqual(
                        axis, Rect(x: cs.x + 16, y: cs.maxY - 52, width: max(100, cs.width - 176), height: 44))
                }
            }
            let words = Rect(x: 100, y: cs.y + 20, width: 180, height: 30)
            let placement = OperatingPlacement(layout: layout, plan: .init(buttonsMode: false, linkUp: false))
            XCTAssertEqual(
                placement.connectButton(around: words),
                Rect(x: cs.x + 16, y: words.y + 15 - 30, width: cs.width - 32, height: 60))
        }
    }

    /// A keep-out that leaves too little room under it for two buttons of the minimum height moves nothing: Down never
    /// runs into the gripper row and Up never leaves the pad. Just enough room still moves the column.
    func testAKeepOutThatLeavesNoRoomForTwoButtonsMovesNothing() {
        let plain = ButtonPadLayout.make(width: 402, height: 530)
        let down = plain.buttons[.down]!
        let gripperTop = min(plain.buttons[.open]!.y, plain.buttons[.close]!.y)
        let rowGap = down.y - plain.buttons[.up]!.maxY
        let column = PadRect(x: down.x - 10, y: -300, width: down.width + 20, height: 0)
        let room = 2 * ButtonPadLayout.minimumTargetPt + rowGap
        for bottom in [down.maxY - room + 0.5, down.maxY - 40, down.maxY + 30, plain.buttons[.close]!.maxY + 50] {
            var keepOut = column
            keepOut.height = bottom - keepOut.y
            let layout = ButtonPadLayout.make(width: 402, height: 530, keepOut: keepOut)
            XCTAssertEqual(layout, plain, "keep-out down to \(bottom)")
        }
        var keepOut = column
        keepOut.height = down.maxY - room - keepOut.y
        let moved = ButtonPadLayout.make(width: 402, height: 530, keepOut: keepOut)
        XCTAssertEqual(moved.buttons[.up]!.y, keepOut.maxY, accuracy: 1e-9)
        XCTAssertEqual(moved.buttons[.up]!.height, ButtonPadLayout.minimumTargetPt, accuracy: 1e-9)
        XCTAssertEqual(moved.buttons[.down]!.maxY, down.maxY, accuracy: 1e-9)
        for layout in [moved] + [plain] {
            XCTAssertLessThanOrEqual(layout.buttons[.down]!.maxY, gripperTop)
            XCTAssertGreaterThanOrEqual(layout.buttons[.up]!.y, 0)
        }
    }

    func testAKeepOutThePadDoesNotReachChangesNothing() {
        let plain = ButtonPadLayout.make(width: 402, height: 530)
        XCTAssertEqual(ButtonPadLayout.make(width: 402, height: 530, keepOut: nil), plain)
        XCTAssertEqual(
            ButtonPadLayout.make(width: 402, height: 530, keepOut: PadRect(x: 310, y: -300, width: 100, height: 290)),
            plain)
    }
}
