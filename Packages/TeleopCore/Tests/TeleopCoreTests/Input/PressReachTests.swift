import XCTest
@testable import TeleopCore

/// What a finger can really press of everything on the operating screen: a target's rectangle less what lies off the
/// glass, less the system's strip under STOP, less the gap, and for a target the input rules judge less the strip the
/// edge-grip filter drops. On every screen size, in every state, for either hand, a 44 x 44 pt square must fit in it.
final class PressReachTests: XCTestCase {
    typealias Rect = SurfaceLayout.Rect

    struct Screen {
        var name: String
        var width, height, safeTop, safeBottom: Double
        var corner: Rect?
        /// The glass's corner radii: the left side's and the right side's, top and bottom alike.
        var left = 0.0, right = 0.0

        var layout: SurfaceLayout {
            SurfaceLayout(
                width: width, height: height, safeTop: safeTop, safeBottom: safeBottom, systemCorner: corner,
                constants: .appendixA)
        }

        /// Whether a point is on the glass.
        func shows(_ x: Double, _ y: Double) -> Bool {
            guard x >= -1e-6, y >= -1e-6, x <= width + 1e-6, y <= height + 1e-6 else { return false }
            let onLeft = x < width / 2
            let radius = onLeft ? left : right
            let dx = onLeft ? radius - x : x - (width - radius)
            let dy = max(radius - y, y - (height - radius))
            guard dx > 0, dy > 0 else { return true }
            return (dx * dx + dy * dy).squareRoot() <= radius + 1e-6
        }
    }

    /// Radii from the simulator's device files.
    static let screens: [Screen] = [
        Screen(name: "402 x 874", width: 402, height: 874, safeTop: 62, safeBottom: 34, left: 62, right: 62),
        Screen(name: "375 x 667", width: 375, height: 667, safeTop: 20, safeBottom: 0),
        Screen(name: "375 x 812", width: 375, height: 812, safeTop: 50, safeBottom: 34, left: 44, right: 44),
        Screen(name: "390 x 844", width: 390, height: 844, safeTop: 47, safeBottom: 34, left: 47.34, right: 47.34),
        Screen(name: "393 x 852", width: 393, height: 852, safeTop: 59, safeBottom: 34, left: 55, right: 55),
        Screen(name: "440 x 956", width: 440, height: 956, safeTop: 62, safeBottom: 34, left: 62, right: 62),
        duo("cover", 466, 678, corner: Rect(x: 382, y: 0, width: 84, height: 174)),
        duo("cover, no corner reported", 466, 678, corner: nil),
        duo("cover", 461, 678, corner: Rect(x: 377, y: 0, width: 84, height: 174)),
        duo("inner", 951, 669, corner: Rect(x: 867, y: 0, width: 84, height: 124)),
        duo("inner, corner on the left", 951, 669, corner: Rect(x: 0, y: 0, width: 84, height: 124)),
        duo("inner, no corner reported", 951, 669, corner: nil),
        // Turned a quarter. Where the system puts its corner then has not been measured.
        duo("inner turned", 669, 951, corner: Rect(x: 585, y: 0, width: 84, height: 124)),
        duo("inner turned, no corner reported", 669, 951, corner: nil),
    ]

    private static func duo(_ name: String, _ width: Double, _ height: Double, corner: Rect?) -> Screen {
        let inner = min(width, height) > 600
        return Screen(
            name: "Duo \(name) \(Int(width)) x \(Int(height))", width: width, height: height, safeTop: 0,
            safeBottom: 34, corner: corner, left: inner ? 55 : 8, right: inner ? 55 : 59)
    }

    struct State {
        var name: String
        var plan: OperatingPlacement.Plan
        var notConnected = false
    }

    /// Every state the screen can be in, with the strip heights `OperatingDrawing.stripHeight` gives
    /// (`PressReachStatesTests` in the app tests holds the two together).
    static func states(scale: Double) -> [State] {
        let wide = OperatingPlacement.wideButtonHeight(scale: scale)
        var all: [State] = []
        for right in [true, false] {
            let hand = right ? "right hand" : "left hand"
            func buttons(
                _ name: String, _ height: Double, _ button: OperatingPlacement.WideButton? = nil,
                notConnected: Bool = false
            ) {
                all.append(
                    State(
                        name: "buttons, \(name), \(hand)",
                        plan: .init(
                            buttonsMode: true, stripHeight: height * scale + (button == nil ? 0 : wide),
                            wideButton: button, linkUp: !notConnected, nearSideIsRight: right),
                        notConnected: notConnected))
            }
            buttons("ready", 96)
            buttons("not connected", 96, notConnected: true)
            buttons("practice", 120)
            buttons("stopped or paused", 130)
            buttons("stopped, release", 142, .release)
            buttons("stopped, recording line, release", 186, .release)
            buttons("practice stopped, release", 166, .release)
            buttons("stalled, reconnect", 142, .reconnect)
            func phone(_ name: String, _ plan: OperatingPlacement.Plan, notConnected: Bool = false) {
                var plan = plan
                plan.nearSideIsRight = right
                all.append(State(name: "phone modes, \(name), \(hand)", plan: plan, notConnected: notConnected))
            }
            phone("ready", .init(buttonsMode: false))
            phone("ready, axis control", .init(buttonsMode: false, voiceEntry: true))
            phone("fine panel", .init(buttonsMode: false, precisionPanelOpen: true))
            phone("stopped, no release", .init(buttonsMode: false, stateNeedsRoom: true))
            phone("stopped, release", .init(buttonsMode: false, wideButton: .release, stateNeedsRoom: true))
            phone("stalled, reconnect", .init(buttonsMode: false, wideButton: .reconnect, stateNeedsRoom: true))
            phone("not connected", .init(buttonsMode: false, linkUp: false, stateNeedsRoom: true), notConnected: true)
        }
        return all
    }

    struct Press {
        var name: String
        var rect: Rect
        /// The input rules judge it, so the edge-grip filter applies; every other target takes its own touches.
        var byTheRules = false
        var isStop = false
    }

    /// Everything a finger presses in a state. A target added to `OperatingPlacement.targets` is in it by itself.
    static func presses(_ screen: Screen, _ state: State) -> [Press] {
        let layout = screen.layout
        let placement = OperatingPlacement(layout: layout, plan: state.plan)
        let area = placement.panes?.controls ?? layout.controlSurface
        let gap: Double = 8 * screen.height / 874
        let words = Rect(x: area.x + 120, y: area.y + gap, width: area.width - 240, height: 50)
        var all: [Press] = []
        for target in placement.targets(words: state.notConnected ? words : nil) {
            switch target.name {
            case "gear": all.append(Press(name: "gear", rect: layout.gearTouch, byTheRules: true))
            case "state words": continue  // For reading.
            case let name where name.hasPrefix("top row"):
                let end = layout.systemCorner.map { $0.x > 0 ? $0.x : layout.width } ?? layout.width
                let x = layout.gearTouch.maxX
                all.append(
                    Press(
                        name: "hold to reset", rect: Rect(x: x, y: 0, width: end - x, height: layout.topBand.height),
                        byTheRules: true))
            case "voice row":
                all.append(Press(name: "voice row", rect: target.rect))
                // The voice check's buttons: Listen, then two of 44 pt, 8 pt apart (`VoiceCheckControls`).
                var listen = target.rect
                listen.width -= 104
                all.append(Press(name: "voice check Listen", rect: listen))
                for (name, x) in [("Redo", target.rect.maxX - 96), ("Restart", target.rect.maxX - 44)] {
                    all.append(
                        Press(name: "voice check \(name)", rect: Rect(x: x, y: target.rect.y, width: 44, height: 44)))
                }
            case "fine panel page switch":
                // Its two halves, less the 4 pt beside the way back (`ButtonPadView`).
                var half = target.rect
                half.width = (half.width - 4) / 2
                all.append(Press(name: "fine panel Move", rect: half))
                half.x += half.width
                all.append(Press(name: "fine panel Wrist", rect: half))
            case "fine panel close":
                var close = target.rect
                close.x += 4
                close.width -= 4
                all.append(Press(name: "fine panel close", rect: close))
            case "pad Fine | Coarse":
                var half = target.rect
                half.width /= 2
                all.append(Press(name: "pad Fine", rect: half))
                half.x += half.width
                all.append(Press(name: "pad Coarse", rect: half))
            default: all.append(Press(name: target.name, rect: target.rect))
            }
        }
        all.append(Press(name: "STOP", rect: layout.bottomBand, byTheRules: true, isStop: true))
        return all
    }

    /// The largest rectangle of `press` a finger can use, before the glass's rounded corners.
    static func usable(_ press: Press, on screen: Screen) -> Rect {
        let layout = screen.layout
        var left = max(0, press.rect.x), right = min(layout.width, press.rect.maxX)
        // STOP takes a touch at the very edge too.
        if press.byTheRules, !press.isStop {
            left = max(left, layout.edgeExclusionPt)
            right = min(right, layout.width - layout.edgeExclusionPt)
        }
        let top = max(0, press.rect.y)
        let bottom = min(press.rect.maxY, press.isStop ? layout.bottomSafeArea.y : layout.gap.y)
        return Rect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
    }

    /// A `side` x `side` square inside what can be pressed, on the glass and clear of the system's corner, or nil.
    static func square(_ side: Double, in press: Press, on screen: Screen) -> Rect? {
        let area = usable(press, on: screen)
        guard area.width >= side - 1e-6, area.height >= side - 1e-6 else { return nil }
        func starts(_ from: Double, _ length: Double) -> [Double] {
            let last = max(from, from + length - side)
            return [from, last] + Array(stride(from: from, to: last, by: 1))
        }
        for y in starts(area.y, area.height) {
            for x in starts(area.x, area.width) {
                let square = Rect(x: x, y: y, width: side, height: side)
                if let corner = screen.corner, square.outset(by: -1e-6).intersects(corner) { continue }
                if screen.shows(x, y), screen.shows(square.maxX, y), screen.shows(x, square.maxY),
                    screen.shows(square.maxX, square.maxY)
                {
                    return square
                }
            }
        }
        return nil
    }

    func testEverythingAFingerPressesHas44PointsOfReach() {
        var seen: Set<String> = []
        for screen in Self.screens {
            for state in Self.states(scale: screen.height / 874) {
                for press in Self.presses(screen, state) {
                    seen.insert(press.name)
                    XCTAssertNotNil(
                        Self.square(44, in: press, on: screen),
                        "\(press.name): of \(press.rect) a finger can use \(Self.usable(press, on: screen)), less the "
                            + "glass's corners, which holds no 44 x 44 pt square; \(screen.name), \(state.name)")
                }
            }
        }
        let expected = [
            "gear", "hold to reset", "STOP", "release", "reconnect", "connect word", "pad forward", "pad Fine",
            "pad Coarse", "fine panel entry", "fine panel Move", "fine panel Wrist", "fine panel close", "voice row",
            "voice check Listen", "voice check Redo", "voice check Restart",
        ]
        for name in expected {
            XCTAssertTrue(seen.contains(name), "\(name) was never measured: \(seen.sorted())")
        }
    }

    /// The gear by the input rules themselves: a tap anywhere in its 44 pt square opens Settings, one in the strip the
    /// edge-grip filter drops does not, and a finger resting at the edge beside it opens nothing and starts no reset.
    func testATapAnywhereInTheGearsReachOpensSettings() throws {
        for screen in Self.screens {
            let gear = Press(name: "gear", rect: screen.layout.gearTouch, byTheRules: true)
            let square = try XCTUnwrap(Self.square(44, in: gear, on: screen), screen.name)
            let area = Self.usable(gear, on: screen)
            for scheme in [InputScheme.screenTurns, .keyTurns] {
                func tap(_ x: Double, _ y: Double, for time: Double = 0.1) -> [InputCommand] {
                    var rig = ArbiterRig(scheme)
                    rig.arbiter.layout = screen.layout
                    return rig.touchDown(1, at: SIMD2(x, y)) + rig.wait(time) + rig.lift(1)
                }
                for x in [square.x + 0.01, square.x + 22, square.maxX - 0.01, area.x + 0.01] {
                    for y in [square.y + 0.01, square.y + 22, square.maxY - 0.01] {
                        XCTAssertEqual(tap(x, y), [.openSettings], "\(screen.name), \(scheme), (\(x), \(y))")
                    }
                }
                let y = square.y + 22
                XCTAssertEqual(tap(6, y), [], "\(screen.name), \(scheme): the edge-grip strip")
                XCTAssertEqual(tap(6, y, for: 3), [], "\(screen.name), \(scheme): a finger round the edge")
                XCTAssertEqual(tap(square.x + 22, y, for: 3), [], "\(screen.name), \(scheme): resting on the gear")
            }
        }
    }

    /// Known, and left as it is in this version: under the tallest strip on the inner screen, Fine and Coarse end
    /// 4.4 pt into the 12.2 pt gap above STOP. The list must match exactly, so a new overrun fails, and so does one
    /// that is gone while its line is still here.
    static let knownOverruns: [String: Double] = {
        var known: [String: Double] = [:]
        for screen in screens where screen.width == 951 {
            for hand in ["right hand", "left hand"] {
                let state = "buttons, stopped, recording line, release, \(hand)"
                for half in ["Fine", "Coarse"] { known["pad \(half); \(screen.name); \(state)"] = 4.4 }
            }
        }
        return known
    }()

    func testNoButtonRunsPastTheControlSurface() {
        var found: [String: Double] = [:]
        for screen in Self.screens {
            let end = screen.layout.controlSurface.maxY
            for state in Self.states(scale: screen.height / 874) {
                for press in Self.presses(screen, state) where !press.isStop && press.rect.maxY > end + 1e-6 {
                    found["\(press.name); \(screen.name); \(state.name)"] =
                        ((press.rect.maxY - end) * 10).rounded() / 10
                }
            }
        }
        XCTAssertEqual(found, Self.knownOverruns)
    }
}
