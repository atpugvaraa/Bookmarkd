//
//  TurningBook.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
import Portal
import SwiftUI

/// One large book you can turn over in your hand.
///
/// The bookmark is as long as the part you have read, and the back cover carries your own
/// history with the book instead of a blurb.
struct TurningBook: View {
    let book: Book
    /// Nil when the book is not on the shelf.
    var entry: ShelfEntry?
    var timeRead: TimeInterval = 0
    var width: CGFloat
    /// Sends the book to the stage, to become the page you read, and brings it back.
    var isOpen = false
    /// The page fills the screen: time for the reader.
    var onOpened: () -> Void = {}
    /// Answers the phone being tilted. Only for the book being looked at.
    var followsPhone = true
    /// Its part when a book moves between screens.
    var role = BookRole.source
    var onTap: (() -> Void)?

    @State private var ratio: CGFloat?
    /// Half turns made so far. Odd means the back is showing.
    @State private var turns = 0
    /// How far a finger has turned it since, in radians.
    @State private var drag: Double = 0
    @State private var isDragging = false
    @State private var id = UUID()
    /// Not state: it changes with every scroll, and nothing is drawn from it.
    @State private var place = Place()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat { width * (ratio ?? BookCover.knownRatio(of: book)) }
    private var depth: CGFloat {
        width * BookCard.thickness(pageCount: entry?.totalPages ?? book.pageCount) * BookSolid.deepening
    }
    private var showsBack: Bool { !turns.isMultiple(of: 2) }

    var body: some View {
        Button {
            guard !isDragging else { return }
            if let onTap { onTap() } else { turnOver() }
        } label: {
            PressableSolid(
                book: book, entry: entry, timeRead: timeRead, progress: BookHistory.progress(of: entry),
                size: CGSize(width: width, height: height), depth: depth,
                yaw: BookSolid.restingYaw + Double(turns) * .pi + drag,
                followsPhone: followsPhone && !isOpen && !reduceMotion,
                role: role,
                ratio: $ratio
            )
        }
        .onGeometryChange(for: CGPoint.self) { geo in
            let frame = geo.frame(in: .global)
            return CGPoint(x: frame.midX, y: frame.midY)
        } action: { centre in
            place.centre = centre
            BookStage.shared.move(id, to: centre)
        }
        .onChange(of: isOpen) { _, isOpen in if isOpen { open() } else { BookStage.shared.close(id) } }
        // It is on the stage instead.
        .opacity(BookStage.shared.act?.owner == id ? 0 : 1)
        .buttonStyle(.book)
        .gesture(SidewaysPan(onChange: { x in
            isDragging = true
            withAnimation(.interactiveSpring(duration: 0.12)) { drag = Double(x / width) * 2.4 }
        }, onEnd: { x, velocity in
            // Lands where the flick was heading, by at most one turn at a time.
            let heading = BookSolid.restingYaw + Double(turns) * .pi + Double((x + velocity * 0.18) / width) * 2.4
            let landing = min(max(BookSolid.restingTurn(near: heading), turns - 1), turns + 1)
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.55, bounce: 0.22)) {
                turns = landing
                drag = 0
            }
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                isDragging = false
            }
        }))
        .sensoryFeedback(.impact(weight: .light), trigger: turns)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsBack ? "Back of \(book.title)" : BookCard.label(for: book))
        .accessibilityValue(showsBack ? history.joined(separator: ", ") : entry?.progressLine ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let onTap { onTap() } else { turnOver() } }
        .accessibilityAction(named: "Turn over") { turnOver() }
    }

    private var history: [String] { BookHistory.lines(entry: entry, timeRead: timeRead) }

    private func open() {
        guard !reduceMotion else { return onOpened() }
        let tilt = BookTilt.shared.angles
        BookStage.shared.open(.init(
            owner: id, book: book, entry: entry, timeRead: timeRead,
            size: CGSize(width: width, height: height), depth: depth, centre: place.centre,
            yaw: BookSolid.restingYaw + (showsBack ? .pi : 0) + tilt.yaw, pitch: BookSolid.restingPitch + tilt.pitch,
            onOpened: onOpened
        ))
        // A book is read from the front, and comes back that way up.
        if showsBack { turns += 1 }
    }

    private func turnOver() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.7, bounce: 0.18)) { turns += 1 }
    }
}

private final class Place {
    var centre = CGPoint.zero
}

/// What the back cover says. Facts only, never a day missed.
enum BookHistory {
    static func lines(entry: ShelfEntry?, timeRead: TimeInterval) -> [String] {
        guard let entry else { return ["Not on your shelf yet"] }
        let isThisYear = Calendar.current.isDate(entry.dateAdded, equalTo: .now, toGranularity: .year)
        let added = entry.dateAdded.formatted(isThisYear ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
        return [
            "On your shelf since \(added)",
            timeRead.readingTime.map { "\($0) read" },
            entry.progressLine
        ].compactMap(\.self)
    }

    /// Share of the book read, for the bookmark. Nil before starting and once finished.
    static func progress(of entry: ShelfEntry?) -> Double? {
        guard let entry, entry.status != .completed, let page = entry.currentPage, page > 0,
              let total = entry.totalPages ?? entry.book.pageCount, total > 0
        else { return nil }
        return min(Double(page) / Double(total), 1)
    }
}

/// Reads the press here, inside the button's label, so only the angles animate.
private struct PressableSolid: View {
    let book: Book
    let entry: ShelfEntry?
    let timeRead: TimeInterval
    let progress: Double?
    let size: CGSize
    let depth: CGFloat
    let yaw: Double
    let followsPhone: Bool
    let role: BookRole
    @Binding var ratio: CGFloat?

    @Environment(\.isBookPressed) private var isPressed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tilt = followsPhone ? BookTilt.shared.angles : .init()
        TravellingBook(faces: SolidFaces(
            book: book, entry: entry, timeRead: timeRead, progress: progress, size: size, depth: depth,
            tilt: tilt.yaw, yaw: yaw, pitch: BookSolid.restingPitch + tilt.pitch,
            opening: isPressed && !reduceMotion ? 0.14 : 0, ratio: $ratio
        ), role: role)
        .modifier(WatchesTilt(isOn: followsPhone))
        .animation(.spring(duration: 0.28, bounce: 0.1), value: isPressed)
    }
}

/// Keeps the sensor on for exactly as long as a book is on screen and wants it.
private struct WatchesTilt: ViewModifier {
    let isOn: Bool
    @State private var isWatching = false

    func body(content: Content) -> some View {
        content
            .onAppear { watch(isOn) }
            .onDisappear { watch(false) }
            .onChange(of: isOn) { _, isOn in watch(isOn) }
    }

    private func watch(_ wanted: Bool) {
        guard wanted != isWatching else { return }
        isWatching = wanted
        if wanted { BookTilt.shared.start() } else { BookTilt.shared.stop() }
    }
}

/// A book flies from its source on one screen to its destination on the next, and back.
enum BookRole { case source, destination }

extension EnvironmentValues {
    /// Shared by the screens of one tab, so the same book can be found on both.
    @Entry var bookshelf: Namespace.ID?
}

/// A book that can fly to another screen.
///
/// Portal draws it in a hosting view of its own, where an animation started out here arrives as a
/// jump to its last frame. So the animation runs on this side, and hands over one pose a frame.
struct TravellingBook: View, Animatable {
    var faces: SolidFaces
    let role: BookRole
    @Environment(\.bookshelf) private var bookshelf

    var animatableData: SolidFaces.AnimatableData {
        get { faces.animatableData }
        set { faces.animatableData = newValue }
    }

    var body: some View {
        if let bookshelf {
            // On the faces themselves, not a wrapper: with the same view at both ends, Portal turns
            // the book as well as moving it.
            Group {
                switch role {
                case .source: faces.sharedElementSource(id: faces.book.id, in: bookshelf)
                case .destination: faces.sharedElementDestination(id: faces.book.id, in: bookshelf)
                }
            }
            .transaction { $0.animation = nil }
            // Portal fades each layer by itself, so the page would show through the cover.
            .sharedElementFade(.never)
            // A hosted view would keep touches from the button.
            .allowsHitTesting(false)
        } else {
            faces
        }
    }
}

/// Every book in the app, in any pose.
struct SolidFaces: View, Animatable {
    /// The whole screen, for a book on its way to being a page.
    struct Stage {
        let screen: CGSize
        let centre: CGPoint
    }

    let book: Book
    let entry: ShelfEntry?
    let timeRead: TimeInterval
    let progress: Double?
    private(set) var size: CGSize
    private(set) var depth: CGFloat
    /// See `BookSolid.flatness`.
    var flatness: Double = 0
    var stage: Stage?
    /// What the open page shows while it is large.
    var lastPage: UIImage?
    /// Kept out of the animation, which would otherwise restart sixty times a second.
    var tilt: Double = 0
    var yaw: Double
    let pitch: Double
    /// See `BookOpening`.
    var opening: Double
    @Binding var ratio: CGFloat?

    @Environment(\.palette) private var palette
    @Shared(.readerAppearance) private var reader

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, CGFloat>> {
        get { AnimatablePair(AnimatablePair(yaw, opening), AnimatablePair(flatness, size.width)) }
        set {
            (yaw, opening) = (newValue.first.first, newValue.first.second)
            flatness = newValue.second.first
            let scale = size.width > 0 ? newValue.second.second / size.width : 1
            size = CGSize(width: size.width * scale, height: size.height * scale)
            depth *= scale
        }
    }

    private func between(_ turned: CGFloat, _ flat: CGFloat) -> CGFloat { turned + (flat - turned) * flatness }

    /// Room for corners that swing closer. Flat, exactly the book.
    private var frame: CGSize {
        if let stage { return stage.screen }
        let slant = depth / BookSolid.deepening
        return CGSize(
            width: between(size.width * 1.24, size.width + slant),
            height: between(size.height * 1.16, size.height + slant)
        )
    }

    private var centre: CGPoint {
        stage?.centre ?? CGPoint(
            x: between(frame.width / 2, size.width / 2),
            y: between(frame.height / 2, frame.height - size.height / 2)
        )
    }

    private var solid: BookSolid {
        let opened = BookOpening(progress: opening)
        let facing = stage == nil ? flatness : opened.facing
        return BookSolid(
            size: size, depth: depth, yaw: (yaw + tilt) * (1 - facing), pitch: pitch * (1 - facing),
            roll: BookSolid.restingRoll * (1 - facing), opening: opened.coverAngle,
            flatness: flatness, centre: centre,
            growth: stage == nil ? 0 : opened.growth, screen: frame
        )
    }

    var body: some View {
        let solid = solid
        ZStack(alignment: .topLeading) {
            face(.top, of: solid) { PageStack(isAcross: true, spacing: between(1.5, 5)) }
            face(.bottom, of: solid) { PageStack(isAcross: true, spacing: between(1.5, 5)) }
            face(.pages, of: solid) { PageStack(isAcross: false, spacing: between(1.5, 5)) }
            face(.spine, of: solid) { spine }
            face(.front, of: solid) { page }
            BookCover(book: book, size: size, progress: progress, ratio: $ratio)
                .overlay { shade(.front, solid) }
                // The inside of the board.
                .overlay { Color.pageEdgeShade.opacity(solid.showsCoverArt ? 0 : 1) }
                .projectionEffect(solid.coverProjection)
                .opacity(solid.isVisible(.front) ? 1 : 0)
            face(.back, of: solid) { back }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .compositingGroup()
        .shadow(color: .black.opacity(0.2), radius: size.width * 0.02, x: 0, y: size.width * 0.015)
        .shadow(color: .black.opacity(0.28), radius: size.width * 0.12, x: size.width * 0.03, y: size.width * 0.1)
        .contentShape(Rectangle())
    }

    /// Hidden rather than removed when it turns away, so a cover never has to load again.
    private func face(_ face: BookSolid.Face, of solid: BookSolid, @ViewBuilder content: () -> some View) -> some View {
        let flat = solid.faceSize(face)
        return content()
            .frame(width: flat.width, height: flat.height)
            .overlay { shade(face, solid) }
            .projectionEffect(solid.projection(face))
            .opacity(solid.isVisible(face) ? 1 : 0)
    }

    /// Light from above and to the left. Faces darken as they turn from it.
    private func shade(_ face: BookSolid.Face, _ solid: BookSolid) -> some View {
        let light = SIMD3(-0.12, -0.2, 0.97)
        let lit = (solid.normal(face) * light).sum()
        return Color.black.opacity(min(max(0.7 - lit, 0) * 0.6, 0.5) * (1 - flatness)).allowsHitTesting(false)
    }

    /// The page you left off on, seen for a moment as the cover opens.
    private var page: some View {
        // The reader's own paper, so the page does not change colour as it takes over.
        Color(hex: reader.theme.background).overlay(alignment: .bottom) {
            if let page = entry?.currentPage {
                Text(page, format: .number)
                    .font(.custom(BookmarkdFont.displayName, fixedSize: size.width * 0.07))
                    .foregroundStyle(Color(hex: reader.theme.text).opacity(0.7))
                    .padding(.bottom, size.height * 0.05)
                    // Gone before the page stretches enough to show.
                    .opacity(1 - min(BookOpening(progress: opening).growth * 2.5, 1))
            }
        }
        .overlay {
            if let lastPage {
                Image(uiImage: lastPage).resizable().opacity(min(BookOpening(progress: opening).growth * 1.5, 1))
            }
        }
    }

    private var spine: some View {
        // Scaled, because text whose font changes mid-flight keeps its old size until it lands.
        let scale = min(depth * 0.5, size.height * 0.05) / 16
        return Color(palette.binding).overlay {
            Text(book.title)
                .font(.custom(BookmarkdFont.displayName, fixedSize: 16))
                .foregroundStyle(Color(palette.onBinding))
                .lineLimit(1)
                .frame(width: size.height * 0.84 / max(scale, 0.01))
                .fixedSize()
                .scaleEffect(scale)
                .rotationEffect(.degrees(90))
        }
        .clipped()
    }

    private var back: some View {
        let lines = BookHistory.lines(entry: entry, timeRead: timeRead)
        return Color(palette.binding).overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: size.width * 0.05) {
                ForEach(lines, id: \.self) { line in
                    Text(line).font(.custom(BookmarkdFont.displayName, fixedSize: size.width * 0.085))
                }
            }
            .foregroundStyle(Color(palette.onBinding))
            .multilineTextAlignment(.leading)
            .padding(size.width * 0.11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The edges of the pages between two cover boards.
private struct PageStack: View {
    /// True for the top and bottom, false for the side.
    let isAcross: Bool
    let spacing: CGFloat
    @Environment(\.palette) private var palette

    var body: some View {
        Canvas { context, size in
            let depth = isAcross ? size.height : size.width
            let board = depth * BookSolid.board
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(isAcross ? .pageEdge : .pageEdgeShade))
            func band(_ start: CGFloat, _ thickness: CGFloat) -> Path {
                Path(isAcross
                    ? CGRect(x: 0, y: start, width: size.width, height: thickness)
                    : CGRect(x: start, y: 0, width: thickness, height: size.height))
            }
            for line in stride(from: board + spacing, to: depth - board, by: spacing) {
                context.fill(band(line, 0.4), with: .color(.highlight.opacity(0.2)))
            }
            context.fill(band(0, board), with: .color(Color(palette.binding)))
            context.fill(band(depth - board, board), with: .color(Color(palette.binding)))
        }
    }
}

/// A pan that only starts sideways, so the page underneath still scrolls up and down.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let onChange: (CGFloat) -> Void
    let onEnd: (_ x: CGFloat, _ velocity: CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: onChange(x)
        case .ended: onEnd(x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: onEnd(0, 0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            // Not the velocity, which can still be zero at this point.
            let moved = pan.translation(in: pan.view)
            return abs(moved.x) > abs(moved.y)
        }
    }
}

#Preview {
    TurningBook(book: Book(id: "2", title: "Middlemarch", authors: ["George Eliot"], pageCount: 880), width: 200)
        .environment(\.palette, .cloth)
}
