import SwiftUI
import TeleopCore

/// The guide in the control surface: the workspace from above and from behind, one under the other on one left-right
/// axis, and the read-outs under them. It draws `GuidePicture` and decides nothing. Translucent, so the state colour
/// shows through; its words and drawings sit on dark backing, so they read on every state colour, gold included. It
/// takes no touches.
struct GuideView: View {
    let picture: GuidePicture
    /// The operating screen's height over the reference 874 pt.
    let scale: Double
    /// Where the parts go; nil lays them out one under the other in the space given.
    var layout: GuideSlots? = nil

    private var captionSize: Double { max(11, 13 * scale) }
    private var lineSize: Double { max(13, 15 * scale) }

    var body: some View {
        Group {
            if let layout { fixed(layout) } else { flowing }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide")
    }

    private var flowing: some View {
        GeometryReader { proxy in
            let width = viewWidth(in: proxy.size)
            VStack(spacing: 4) {
                caption("guide.from_above")
                GuideAbove(picture: picture)
                    .frame(width: width, height: width / picture.aboveAspect)
                    .anchorPreference(key: GuidePanelBounds.self, value: .bounds) { $0 }
                caption("guide.from_behind")
                GuideBehind(picture: picture)
                    .frame(width: width, height: width / picture.behindAspect)
                VStack(spacing: 0) {
                    ForEach(Array(picture.lines.enumerated()), id: \.offset) { _, line in
                        lineView(line)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(GuideInk.words, in: RoundedRectangle(cornerRadius: 8))
                .padding(.top, 4)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
    }

    private func fixed(_ layout: GuideSlots) -> some View {
        ZStack(alignment: .topLeading) {
            GuideAbove(picture: picture, drawsDirection: false)
                .overlay(alignment: .topLeading) { chip("guide.from_above", "guide.arrow_forward") }
                .frame(width: layout.above.width, height: layout.above.height)
                .anchorPreference(key: GuidePanelBounds.self, value: .bounds) { $0 }
                .offset(x: layout.above.x, y: layout.above.y)
            GuideBehind(picture: picture, drawsDirection: false)
                .overlay(alignment: .topLeading) { chip("guide.from_behind", "guide.arrow_up") }
                .frame(width: layout.behind.width, height: layout.behind.height)
                .anchorPreference(key: GuideBehindBounds.self, value: .bounds) { $0 }
                .offset(x: layout.behind.x, y: layout.behind.y)
            VStack(spacing: 0) {
                ForEach(0..<3) { row in
                    HStack(spacing: 8) {
                        ForEach(Array(readoutRows[row].enumerated()), id: \.offset) { _, line in
                            lineView(line).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .frame(height: lineSize * 1.45)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: layout.readout.width, height: layout.readout.height)
            .background(GuideInk.words, in: RoundedRectangle(cornerRadius: 8))
            .offset(x: layout.readout.x, y: layout.readout.y)
        }
    }

    private var readoutRows: [[GuidePicture.Line]] {
        var rows: [[GuidePicture.Line]] = [[], [], []]
        for line in picture.lines {
            switch line {
            case .height, .heightLowest, .jaws: rows[0].append(line)
            case .target, .goal, .onTarget, .holding: rows[1].append(line)
            case .outside, .commandOutside, .approximate, .wrist: rows[2].append(line)
            }
        }
        return rows
    }

    private func chip(_ title: LocalizedStringKey, _ arrow: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Text(title)
            // Which way is up in the view is one of the guide's aids: the views' aim says it, and so do the labels.
            if picture.fixedLayout || picture.directionLabels { Text(arrow) }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(GuideInk.words, in: Capsule())
        .padding(4)
        .accessibilityHidden(true)
    }

    /// The width both views get: the height left once the captions and read-outs are placed, shared by the two views
    /// by their aspects, and never wider than the guide. Typed step by step so older compilers check it in time.
    private func viewWidth(in size: CGSize) -> Double {
        let captions: Double = 2 * (captionSize * 1.4 + 2 + 2)
        let lines: Double = Double(picture.lines.count) * (lineSize * 1.45)
        let spacing: Double = 2 * 4 + 4 * 4
        let room: Double = max(0, size.height - (captions + lines + spacing))
        let heightPerWidth: Double = 1 / picture.aboveAspect + 1 / picture.behindAspect
        return max(0, min(size.width, room / heightPerWidth))
    }

    private func caption(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.system(size: captionSize, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 1)
            .background(GuideInk.words, in: Capsule())
    }

    private func lineView(_ line: GuidePicture.Line) -> some View {
        let text = GuideWords.text(line)
        let flag: Color? =
            switch line {
            case .onTarget, .holding: TeleopColors.guideOnTarget
            case .outside, .approximate, .commandOutside: TeleopColors.guideTarget
            default: nil
            }
        return Text(verbatim: text)
            .font(.system(size: lineSize, weight: flag == nil ? .medium : .bold))
            .foregroundStyle(flag ?? .white)
            .multilineTextAlignment(.center)
            .frame(minHeight: lineSize * 1.45)
            .accessibilityIdentifier(Self.identifier(line))
    }

    static func identifier(_ line: GuidePicture.Line) -> String {
        switch line {
        // The lowest height keeps the height's identifier, so whatever reads the height finds it either way.
        case .height, .heightLowest: return "readout.height"
        case .jaws: return "readout.jaws"
        case .wrist: return "readout.wrist"
        case .approximate: return "readout.approximate"
        case .target: return "readout.target"
        case .onTarget: return "readout.on_target"
        case .holding: return "readout.holding"
        case .goal: return "readout.goal"
        case .commandOutside: return "readout.command_outside"
        case .outside: return "readout.outside"
        }
    }
}

/// Where the view from above is laid out, as an anchor the operating screen resolves in its own coordinates, which
/// touches arrive in. SwiftUI's own layout is the one source of that rectangle; nothing computes it again.
struct GuidePanelBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Shared drawing for the two views.
struct GuideBehindBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

private enum GuideInk {
    /// Dark enough that white, the orange target and the green flags stay readable over the gold Saved state too.
    static let panel = Color.black.opacity(0.45)
    static let words = Color.black.opacity(0.55)
    static let frame = Color.white.opacity(0.25)
    static let box = Color.white.opacity(0.55)

    static func point(_ spot: GuidePicture.Spot, in size: CGSize) -> CGPoint {
        CGPoint(x: spot.x * size.width, y: spot.y * size.height)
    }

    static func square(at centre: CGPoint, edge: Double) -> CGRect {
        CGRect(x: centre.x - edge / 2, y: centre.y - edge / 2, width: edge, height: edge)
    }

    static func rect(_ area: GuidePicture.Area, in size: CGSize) -> CGRect {
        CGRect(
            x: area.minX * size.width, y: area.minY * size.height,
            width: (area.maxX - area.minX) * size.width, height: (area.maxY - area.minY) * size.height)
    }

    /// The ring around the pinch point: a little wider than the target, never too small to see.
    static func ringRadius(_ picture: GuidePicture, width: Double) -> Double {
        max(7, picture.targetEdge * width * 0.95)
    }

    static func jaws(_ picture: GuidePicture) -> Color { picture.onTarget ? TeleopColors.guideOnTarget : .white }

    /// The dot at the pinch point. An approximate pinch point has none: its marker is hollow. Its outline stays solid,
    /// unlike the dashed ring of where the arm is being sent.
    static func centre(_ context: inout GraphicsContext, at pinch: CGPoint, _ picture: GuidePicture) {
        guard !picture.approximate else { return }
        context.fill(Path(ellipseIn: square(at: pinch, edge: 4)), with: .color(jaws(picture)))
    }

    /// What VoiceOver says of a view beyond its name: that the pinch point is approximate, as the read-out does.
    static func value(_ picture: GuidePicture) -> Text {
        Text(verbatim: picture.approximate ? GuideWords.text(.approximate) : "")
    }

    static func commanded(_ context: inout GraphicsContext, from: CGPoint, to: CGPoint, radius: Double) {
        context.stroke(
            Path {
                $0.move(to: from); $0.addLine(to: to)
            }, with: .color(.white.opacity(0.7)),
            style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
        context.stroke(
            Path(ellipseIn: square(at: to, edge: radius * 2)), with: .color(.white.opacity(0.7)),
            style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
    }

    /// Where a move to a point tapped on the guide is headed: a white cross, since white is what belongs to the arm
    /// (the ring of the jaws, the dashed ring of where the arm is being sent now) and the orange of the task object
    /// would make the cross read as a mark on it. Its arms are a little longer than the ring's radius, so its shape
    /// reads apart from both rings.
    static func goTarget(_ context: inout GraphicsContext, at centre: CGPoint, ring radius: Double) {
        let reach = radius * 1.6
        var cross = Path()
        cross.move(to: CGPoint(x: centre.x - reach, y: centre.y))
        cross.addLine(to: CGPoint(x: centre.x + reach, y: centre.y))
        cross.move(to: CGPoint(x: centre.x, y: centre.y - reach))
        cross.addLine(to: CGPoint(x: centre.x, y: centre.y + reach))
        context.stroke(cross, with: .color(.white), lineWidth: 2)
    }

    /// The shadow under the pinch point (the guide's aid): at the table it is the ring's size, and the higher the jaws
    /// the wider and fainter it is. How it looks, not what it says: these are drawing numbers.
    static func shadowWidth(ring radius: Double, lift: Double) -> Double { radius * 2 * (1 + 1.2 * lift) }

    static func shadowInk(lift: Double) -> Color { .white.opacity(0.30 - 0.18 * lift) }

    /// Which way the view's top is (the guide's aid): a small arrow pointing up at the view's top left, its word
    /// beside it, in the captions' colour, inside the view so the layout does not change.
    static func direction(_ context: inout GraphicsContext, _ word: LocalizedStringKey) {
        let ink = Color.white.opacity(0.85)
        let x = 9.0, top = 3.0, bottom = 14.0
        var arrow = Path()
        arrow.move(to: CGPoint(x: x, y: bottom))
        arrow.addLine(to: CGPoint(x: x, y: top))
        arrow.move(to: CGPoint(x: x - 3, y: top + 3))
        arrow.addLine(to: CGPoint(x: x, y: top))
        arrow.addLine(to: CGPoint(x: x + 3, y: top + 3))
        context.stroke(arrow, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        let label = Text(word).font(.system(size: 10, weight: .semibold)).foregroundStyle(ink)
        context.draw(label, at: CGPoint(x: x + 6, y: (top + bottom) / 2), anchor: .leading)
    }

    static func backdrop<Content: View>(_ content: Content) -> some View {
        content
            .background(panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(frame, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// From above: the workspace box, the goal and the target when reported, where the arm is asked to go and where a move
/// to a tapped point is headed, and a ring where the jaws pinch. Up is the operator's forward. With the guide's aids, a
/// shadow under the ring and an arrow that says so.
private struct GuideAbove: View {
    let picture: GuidePicture
    var drawsDirection = true

    private var label: LocalizedStringKey {
        picture.directionLabels ? "guide.from_above_directions" : "guide.from_above"
    }

    var body: some View {
        GuideInk.backdrop(
            Canvas { context, size in
                if let lift = picture.lift {
                    let width = GuideInk.shadowWidth(ring: GuideInk.ringRadius(picture, width: size.width), lift: lift)
                    let under = GuideInk.point(picture.pinch.above, in: size)
                    context.fill(
                        Path(ellipseIn: GuideInk.square(at: under, edge: width)),
                        with: .color(GuideInk.shadowInk(lift: lift)))
                }
                context.stroke(
                    Path(GuideInk.rect(picture.boxAbove, in: size)), with: .color(GuideInk.box),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                if let goal = picture.goal {
                    let rect = GuideInk.square(
                        at: GuideInk.point(goal.above, in: size), edge: picture.goalEdge * size.width)
                    context.stroke(
                        Path(roundedRect: rect, cornerRadius: 3), with: .color(TeleopColors.guideGoal),
                        style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                }
                if let target = picture.target {
                    let rect = GuideInk.square(
                        at: GuideInk.point(target.above, in: size), edge: picture.targetEdge * size.width)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(TeleopColors.guideTarget))
                }
                let pinch = GuideInk.point(picture.pinch.above, in: size)
                let radius = GuideInk.ringRadius(picture, width: size.width)
                if let commanded = picture.commanded {
                    GuideInk.commanded(
                        &context, from: pinch, to: GuideInk.point(commanded.above, in: size), radius: radius)
                }
                if let goTarget = picture.goTarget {
                    GuideInk.goTarget(&context, at: GuideInk.point(goTarget.above, in: size), ring: radius)
                }
                context.stroke(
                    Path(ellipseIn: GuideInk.square(at: pinch, edge: radius * 2)), with: .color(GuideInk.jaws(picture)),
                    lineWidth: picture.onTarget ? 4 : 2.5)
                GuideInk.centre(&context, at: pinch, picture)
                if picture.directionLabels, drawsDirection { GuideInk.direction(&context, "guide.arrow_forward") }
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(GuideInk.value(picture))
        .accessibilityIdentifier("guide.above")
    }
}

/// From behind: the table, the workspace box above it, the target and the goal when reported, a dotted drop from the
/// pinch point to the table, where a move to a tapped point is headed, and the jaws opened as far as they are. Up is
/// up. With the guide's aids, a shadow on the table under the jaws, the lowest height a downward stall reached, and an
/// arrow that says up is up.
private struct GuideBehind: View {
    let picture: GuidePicture
    var drawsDirection = true

    private var label: LocalizedStringKey {
        picture.directionLabels ? "guide.from_behind_directions" : "guide.from_behind"
    }

    var body: some View {
        GuideInk.backdrop(
            Canvas { context, size in
                let tableY = picture.tableY * size.height
                if picture.fixedLayout {
                    let centre = (picture.goTarget ?? picture.pinch).behind.x * size.width
                    let halfWidth = GoPanel.heightColumnHalfWidth
                    let left = max(0, centre - halfWidth)
                    let right = min(size.width, centre + halfWidth)
                    context.fill(
                        Path(CGRect(x: left, y: 0, width: right - left, height: size.height)),
                        with: .color(.white.opacity(0.14)))
                }
                context.fill(
                    Path(CGRect(x: 0, y: tableY, width: size.width, height: size.height - tableY)),
                    with: .color(.white.opacity(0.12)))
                if let lift = picture.lift {
                    let radius = GuideInk.ringRadius(picture, width: size.width)
                    let width = GuideInk.shadowWidth(ring: radius, lift: lift)
                    let height = radius * 0.6
                    let x = picture.pinch.behind.x * size.width
                    context.fill(
                        Path(ellipseIn: CGRect(x: x - width / 2, y: tableY - height / 2, width: width, height: height)),
                        with: .color(GuideInk.shadowInk(lift: lift)))
                }
                context.stroke(
                    Path {
                        $0.move(to: CGPoint(x: 0, y: tableY)); $0.addLine(to: CGPoint(x: size.width, y: tableY))
                    },
                    with: .color(.white.opacity(0.7)), lineWidth: 2)
                context.stroke(
                    Path(GuideInk.rect(picture.boxBehind, in: size)), with: .color(GuideInk.box),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                if let lowestY = picture.lowestY {
                    let y = lowestY * size.height
                    let box = GuideInk.rect(picture.boxBehind, in: size)
                    context.stroke(
                        Path {
                            $0.move(to: CGPoint(x: box.minX, y: y)); $0.addLine(to: CGPoint(x: box.maxX, y: y))
                        },
                        with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                if let goal = picture.goal {
                    let centre = GuideInk.point(goal.behind, in: size)
                    let half = picture.goalEdge * size.width / 2
                    context.stroke(
                        Path {
                            $0.move(to: CGPoint(x: centre.x - half, y: centre.y));
                            $0.addLine(to: CGPoint(x: centre.x + half, y: centre.y))
                        },
                        with: .color(TeleopColors.guideGoal), style: StrokeStyle(lineWidth: 4, dash: [5, 4]))
                }
                if let target = picture.target {
                    let rect = GuideInk.square(
                        at: GuideInk.point(target.behind, in: size), edge: picture.targetEdge * size.width)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(TeleopColors.guideTarget))
                }
                let pinch = GuideInk.point(picture.pinch.behind, in: size)
                context.stroke(
                    Path {
                        $0.move(to: pinch); $0.addLine(to: CGPoint(x: pinch.x, y: tableY))
                    },
                    with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                let radius = GuideInk.ringRadius(picture, width: size.width)
                if let commanded = picture.commanded {
                    GuideInk.commanded(
                        &context, from: pinch, to: GuideInk.point(commanded.behind, in: size), radius: radius)
                }
                if let goTarget = picture.goTarget {
                    GuideInk.goTarget(&context, at: GuideInk.point(goTarget.behind, in: size), ring: radius)
                }
                if picture.pinchAboveRearView {
                    context.stroke(
                        Path {
                            $0.move(to: CGPoint(x: pinch.x - 5, y: 12))
                            $0.addLine(to: CGPoint(x: pinch.x, y: 5))
                            $0.addLine(to: CGPoint(x: pinch.x + 5, y: 12))
                        },
                        with: .color(GuideInk.jaws(picture)), lineWidth: 2)
                } else {
                    drawJaws(&context, at: pinch, radius: radius)
                }
                if picture.directionLabels, drawsDirection { GuideInk.direction(&context, "guide.arrow_up") }
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(GuideInk.value(picture))
        .accessibilityIdentifier("guide.behind")
    }

    /// Two jaws hanging from a bar, their tips at the pinch point, apart by how far they are open. Unreported, a
    /// plain ring.
    private func drawJaws(_ context: inout GraphicsContext, at pinch: CGPoint, radius: Double) {
        let ink = GuideInk.jaws(picture)
        guard let open = picture.jawOpening else {
            context.stroke(
                Path(ellipseIn: GuideInk.square(at: pinch, edge: radius * 2)), with: .color(ink), lineWidth: 2.5)
            return
        }
        let half = 2 + (radius - 2) * open
        let rise = radius * 2.2
        context.stroke(
            Path {
                $0.move(to: CGPoint(x: pinch.x - half, y: pinch.y))
                $0.addLine(to: CGPoint(x: pinch.x - half, y: pinch.y - rise))
                $0.addLine(to: CGPoint(x: pinch.x + half, y: pinch.y - rise))
                $0.addLine(to: CGPoint(x: pinch.x + half, y: pinch.y))
            },
            with: .color(ink),
            style: StrokeStyle(lineWidth: picture.onTarget ? 4 : 3, lineCap: .round, lineJoin: .round)
        )
        GuideInk.centre(&context, at: pinch, picture)
    }
}
