import TeleopCore
import XCTest
@testable import Teleop

/// Every operating fixture of every valid arm profile on both iPhone Duo screens: nothing a finger can press reaches
/// within 8 pt of the system's corner, in all three modes, with the fine panel open or not. The corners are the ones the iOS 27.1 simulator
/// reports: the cover screen 466 × 678 pt with (382, 0, 84, 174), the inner screen 951 × 669 pt with (867, 0, 84, 124).
/// Where the inner screen's two halves put the guide is `PanesLayoutTests`' part.
final class SystemCornerLayoutTests: XCTestCase {
    typealias Rect = SurfaceLayout.Rect

    private static let duo: [(name: String, frame: String)] = [
        ("cover", "466x678x0x34+corner=382,0,84,174"),
        ("inner", "951x669x0x34+corner=867,0,84,124"),
    ]

    private func layout(_ frame: String, profile: RobotProfile) -> SurfaceLayout {
        let parsed = parseScreenFrame(frame)!
        return SurfaceLayout(
            width: parsed.width, height: parsed.height, safeTop: parsed.insets.top, safeBottom: parsed.insets.bottom,
            systemCorner: parsed.insets.corner, constants: profile.inputConstants)
    }

    /// Every valid profile in the repository: each one the app bundles, which must load, and each one the tests bundle
    /// that loads. The guide's pictures take their proportions from the arm's work area, so each arm draws them anew.
    private func everyProfile() throws -> [(id: String, profile: RobotProfile)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        func ids(_ folder: String) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)
                .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
        }
        var found: [(String, RobotProfile)] = []
        for id in try ids("App/Resources/Profiles") {
            found.append((id, try ProfileLoader.load(id: id, bundle: Bundle(for: AppModel.self))))
        }
        for id in try ids("Tests/TeleopTests/Profiles") {
            if let profile = try? ProfileLoader.load(id: id, bundle: Bundle(for: SystemCornerLayoutTests.self)) {
                found.append((id, profile))
            }
        }
        return found
    }

    func testTheScreenFrameArgumentCarriesTheCorner() {
        let duo = parseScreenFrame("466x678x0x34+corner=382,0,84,174")
        XCTAssertEqual(duo?.width, 466)
        XCTAssertEqual(
            duo?.insets, SurfaceInsets(top: 0, bottom: 34, corner: Rect(x: 382, y: 0, width: 84, height: 174)))
        XCTAssertEqual(duo?.sideSafeArea.trailing, 84)
        XCTAssertEqual(duo?.sideSafeArea.leading, 0)
        XCTAssertEqual(
            parseScreenFrame("375x667x20x0"), ScreenFrame(width: 375, height: 667, insets: .init(top: 20, bottom: 0)))
        XCTAssertNil(parseScreenFrame("375x667x20x0+corner=1,2,3"))
        XCTAssertNil(parseScreenFrame("375x667x20x0+edge=1,2,3,4"))
    }

    func testAnEmptyOrSizelessScreenFrameIsNil() {
        for text in ["", "+", "+corner=382,0,84,174"] {
            XCTAssertNil(parseScreenFrame(text), "\"\(text)\"")
        }
    }

    func testNoFixtureDrawsAControlWithin8PointsOfTheCorner() throws {
        let profiles = try everyProfile()
        XCTAssertTrue(profiles.contains { $0.id == "so101-s4-sim" }, "\(profiles.map(\.id))")
        XCTAssertTrue(profiles.contains { $0.id == "bench-arm-b" }, "\(profiles.map(\.id))")
        for (id, profile) in profiles {
            checkEveryFixture(profile: profile, named: id)
        }
    }

    private func checkEveryFixture(profile: RobotProfile, named id: String) {
        let fixtures = OperatingFixtures(profile: profile).displays
        XCTAssertTrue(Set(fixtures.values.map(\.mode)) == Set(ControlMode.allCases), "all three modes are covered")
        // The fixtures draw the guide without the views' aim, so its fixed layout is built here as the app builds it
        // with the aids on. Its proportions come from the profile alone, wherever the arm is.
        let reading = ArmReading(pinchPoint: (profile.workspaceMin + profile.workspaceMax) / 2, gripping: false)
        let fixed = GuidePicture(reading: reading, profile: profile, views: profile.assist.views)
        XCTAssertTrue(fixed.fixedLayout, "\(id) has the views' aim")
        for (screen, frame) in Self.duo {
            let layout = layout(frame, profile: profile)
            let keepOut = layout.cornerKeepOut!
            let scale = layout.height / 874
            let cs = layout.controlSurface
            for (name, fixture) in fixtures.sorted(by: { $0.key < $1.key }) {
                var variants = [fixture]
                if fixture.mode != .buttons, fixture.linkUp {
                    var panel = fixture
                    panel.precisionPanelOpen = true
                    variants.append(panel)
                }
                for (index, display) in variants.enumerated() {
                    for voiceEntry in [false, true] {
                        let plan = OperatingDrawing.plan(display, scale: scale, voiceEntry: voiceEntry)
                        let placement = OperatingPlacement(layout: layout, plan: plan)
                        // The not-connected word is drawn at the top of the control surface.
                        let words = Rect(x: 120, y: cs.y + 10 * scale, width: layout.width - 240, height: 80)
                        var targets = placement.targets(words: plan.buttonsMode ? nil : words)
                        if placement.guidePlace == .column, display.mode != .buttons, display.guide != nil {
                            let picture = fixed
                            for footer in [0.0, 48] {
                                let slots = GuideLayout(
                                    surface: layout, aboveAspect: picture.aboveAspect,
                                    behindAspect: picture.behindAspect, practice: display.practice,
                                    footerHeight: footer)
                                for (slot, rect) in [
                                    ("guide's view from above", slots.above), ("state word", slots.word),
                                    ("state detail", slots.detail),
                                ] {
                                    targets.append(
                                        .init(
                                            name: slot,
                                            rect: Rect(
                                                x: cs.x + rect.x, y: cs.y + rect.y, width: rect.width,
                                                height: rect.height)))
                                }
                            }
                        }
                        let what =
                            "\(name)\(index == 1 ? " with the fine panel open" : "")"
                            + "\(voiceEntry ? " with the axis control" : "") on the \(screen) screen, \(id)"
                        for target in targets {
                            XCTAssertFalse(
                                target.rect.intersects(keepOut),
                                "\(target.name) at \(target.rect) reaches the corner's 8 pt margin: \(what)")
                        }
                    }
                }
            }
        }
    }
}
