import SwiftUI
import TeleopCore
import XCTest
@testable import Teleop

/// Where the guide goes on an iPhone Duo's inner screen (951 × 669 pt, the corner at (867, 0, 84, 124)), drawn in two
/// halves, for every operating fixture of every valid arm: the guide's proportions come from the arm's work area.
final class PanesLayoutTests: XCTestCase {
    typealias Rect = SurfaceLayout.Rect

    private func layout(_ profile: RobotProfile, cornerOnLeft: Bool = false) -> SurfaceLayout {
        SurfaceLayout(
            width: 951, height: 669, safeTop: 0, safeBottom: 34,
            systemCorner: Rect(x: cornerOnLeft ? 0 : 867, y: 0, width: 84, height: 124),
            constants: profile.inputConstants)
    }

    private func picture(_ profile: RobotProfile, aids: Bool) -> GuidePicture {
        let reading = ArmReading(pinchPoint: (profile.workspaceMin + profile.workspaceMax) / 2, gripping: false)
        return GuidePicture(reading: reading, profile: profile, views: aids ? profile.assist.views : nil)
    }

    private var profiles: [(id: String, profile: RobotProfile)] {
        [("so101", TestProfiles.so101), ("bench-arm-b", TestProfiles.benchB)]
    }

    private func contains(_ outer: Rect, _ inner: Rect) -> Bool {
        inner.x >= outer.x - 1e-9 && inner.maxX <= outer.maxX + 1e-9 && inner.y >= outer.y - 1e-9
            && inner.maxY <= outer.maxY + 1e-9
    }

    func testTheGuideKeepsToItsHalfAndClearOfEveryControl() throws {
        for (id, profile) in profiles {
            for cornerOnLeft in [false, true] {
                let layout = layout(profile, cornerOnLeft: cornerOnLeft)
                let keepOut = layout.cornerKeepOut!, cs = layout.controlSurface, scale = layout.height / 874
                for (name, fixture) in OperatingFixtures(profile: profile).displays {
                    for (hand, panel, aids) in Self.variants(of: fixture) {
                        var display = fixture
                        display.hand = hand
                        display.precisionPanelOpen = panel
                        let placement = OperatingPlacement(
                            layout: layout, plan: OperatingDrawing.plan(display, scale: scale, voiceEntry: false))
                        let panes = try XCTUnwrap(placement.panes)
                        let picture = picture(profile, aids: aids)
                        let what = "\(name), \(hand) hand, panel \(panel), aids \(aids), \(id), left \(cornerOnLeft)"
                        var parts: [(String, Rect)] = []
                        let guide: GuideSlots
                        if placement.guidePlace == .bothHalves {
                            let slots = BothHalvesLayout(
                                placement: placement, panes: panes, aboveAspect: picture.aboveAspect,
                                behindAspect: picture.behindAspect, practice: display.practice,
                                footerHeight: PanesSurface.bottomRowHeight)
                            guide = slots.guide
                            parts = [("word", slots.state.word), ("detail", slots.state.detail), ("hint", slots.hint)]
                            if let practice = slots.state.practice { parts.append(("practice mark", practice)) }
                        } else {
                            guide = .looking(
                                panes, surface: layout, aboveAspect: picture.aboveAspect,
                                behindAspect: picture.behindAspect)
                        }
                        parts += [("above", guide.above), ("behind", guide.behind), ("read-outs", guide.readout)]
                        let onScreen = parts.map { part in
                            (part.0, Rect(x: part.1.x, y: part.1.y + cs.y, width: part.1.width, height: part.1.height))
                        }
                        for (part, rect) in onScreen {
                            XCTAssertTrue(
                                contains(panes.left, rect) || contains(panes.right, rect), "\(part) at \(rect): \(what)"
                            )
                            XCTAssertFalse(rect.intersects(keepOut), "\(part) at \(rect) in the corner: \(what)")
                        }
                        for (i, one) in onScreen.enumerated() {
                            for other in onScreen[(i + 1)...] {
                                XCTAssertFalse(one.1.intersects(other.1), "\(one.0) over \(other.0): \(what)")
                            }
                        }
                        for target in placement.targets() where target.name != "state words" {
                            for (part, rect) in onScreen {
                                XCTAssertFalse(rect.intersects(target.rect), "\(part) under \(target.name): \(what)")
                            }
                        }
                        XCTAssertEqual(guide.above.width, guide.behind.width, accuracy: 1e-9, "one scale: \(what)")
                        // The phone's regular guide is 240 pt wide or more (`GuideLayoutTests`).
                        let least = placement.guidePlace == .bothHalves ? 340.0 : 240
                        if id == "so101" { XCTAssertGreaterThanOrEqual(guide.above.width, least, what) }
                        XCTAssertGreaterThan(guide.above.width, 180, what)
                    }
                }
            }
        }
    }

    private static func variants(of display: OperatingDisplay) -> [(Hand, Bool, Bool)] {
        let panels = display.mode != .buttons && display.linkUp ? [false, true] : [false]
        return [Hand.right, .left].flatMap { hand in
            panels.flatMap { panel in [true, false].map { (hand, panel, $0) } }
        }
    }

    /// While the phone moves the arm the guide is in one place, whatever the state says and whichever hand holds it.
    func testTheGuideStaysPutInEveryStateAHoldCanStartFrom() throws {
        let profile = TestProfiles.so101
        let layout = layout(profile), picture = picture(profile, aids: true)
        var seen: [GuideSlots] = []
        for fixture in OperatingFixtures(profile: profile).displays.values where !fixture.practice {
            for hand in [Hand.right, .left] {
                var display = fixture
                display.hand = hand
                let placement = OperatingPlacement(
                    layout: layout, plan: OperatingDrawing.plan(display, scale: layout.height / 874, voiceEntry: false))
                guard placement.guidePlace == .bothHalves else { continue }
                seen.append(
                    BothHalvesLayout(
                        placement: placement, panes: try XCTUnwrap(placement.panes), aboveAspect: picture.aboveAspect,
                        behindAspect: picture.behindAspect, practice: false,
                        footerHeight: PanesSurface.bottomRowHeight
                    ).guide)
            }
        }
        XCTAssertGreaterThan(seen.count, 10)
        XCTAssertTrue(seen.allSatisfy { $0 == seen[0] })
    }

    /// The voice check's card takes room from the views, as on a phone, and stays clear of them.
    func testTheVoiceChecksCardStaysClearOfTheGuide() throws {
        let profile = TestProfiles.so101
        let layout = layout(profile), picture = picture(profile, aids: true)
        let cs = layout.controlSurface
        for right in [true, false] {
            let placement = OperatingPlacement(
                layout: layout, plan: .init(buttonsMode: false, nearSideIsRight: right))
            for lines in [2, 8] {
                let card = VoiceCheckControls.cardHeight(lines: lines)
                let footer = VoiceCheckControls.rowTop + VoiceCheckControls.gap + card
                let slots = BothHalvesLayout(
                    placement: placement, panes: try XCTUnwrap(placement.panes), aboveAspect: picture.aboveAspect,
                    behindAspect: picture.behindAspect, practice: false, footerHeight: footer)
                XCTAssertGreaterThan(slots.guide.above.width, 180)
                for rect in [slots.guide.above, slots.guide.behind, slots.guide.readout, slots.hint] {
                    XCTAssertLessThanOrEqual(rect.maxY, cs.height - footer)
                }
            }
        }
    }

    /// An arm whose profile asks for the direction labels says which way is forward and up on a screen in two halves
    /// too, whether or not the profile aims the views (no shipped profile leaves that out).
    @MainActor
    func testTheDirectionLabelsShowWithOrWithoutTheViewsAim() throws {
        let profile = TestProfiles.so101
        let layout = layout(profile)
        let panes = try XCTUnwrap(OperatingPanes(layout: layout, nearSideIsRight: true))
        let reading = ArmReading(pinchPoint: (profile.workspaceMin + profile.workspaceMax) / 2, gripping: false)
        func drawn(labels: Bool, views: ViewAim?) throws -> Data {
            let aids = GuideAids(
                workAreaWords: false, lowestCue: false, shadow: false, directionLabels: labels, widerOnTarget: false)
            let picture = GuidePicture(reading: reading, profile: profile, aids: aids, views: views)
            let slots = GuideSlots.looking(
                panes, surface: layout, aboveAspect: picture.aboveAspect, behindAspect: picture.behindAspect)
            let view = GuideView(picture: picture, scale: layout.height / 874, layout: slots)
                .frame(width: layout.controlSurface.width, height: layout.controlSurface.height, alignment: .topLeading)
            return try XCTUnwrap(ImageRenderer(content: view).uiImage?.pngData())
        }
        XCTAssertNotEqual(try drawn(labels: true, views: nil), try drawn(labels: false, views: nil))
        let aim = try XCTUnwrap(profile.assist.views)
        XCTAssertEqual(
            try drawn(labels: true, views: aim), try drawn(labels: false, views: aim),
            "the views' aim already says it, once")
    }
}
