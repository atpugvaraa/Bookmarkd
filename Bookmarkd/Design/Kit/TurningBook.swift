//
//  TurningBook.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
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
    /// Swings the cover open, on the way into the reader.
    var isOpen = false
    /// Answers the phone being tilted. Only for the book being looked at.
    var followsPhone = true
    var onTap: (() -> Void)?

    @State private var ratio: CGFloat?
    /// Half turns made so far. Odd means the back is showing.
    @State private var turns = 0
    /// How far a finger has turned it since, in radians.
    @State private var drag: Double = 0
    @State private var isDragging = false
    /// Held back while the book is open, so the bookmark slides to its new place as it shuts.
    @State private var progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat { width * (ratio ?? BookCover.knownRatio(of: book)) }
    /// Deeper than on the shelf, where the pages are only hinted at.
    private var depth: CGFloat { width * BookCard.thickness(pageCount: entry?.totalPages ?? book.pageCount) * 2.6 }
    private var showsBack: Bool { !turns.isMultiple(of: 2) }

    var body: some View {
        Button {
            guard !isDragging else { return }
            if let onTap { onTap() } else { turnOver() }
        } label: {
            PressableSolid(
                book: book, entry: entry, timeRead: timeRead, progress: progress,
                size: CGSize(width: width, height: height), depth: depth,
                yaw: BookSolid.restingYaw + Double(turns) * .pi + drag,
                isOpen: isOpen,
                followsPhone: followsPhone && !isOpen && !reduceMotion,
                ratio: $ratio
            )
        }
        .onChange(of: Marker(isOpen: isOpen, progress: BookHistory.progress(of: entry)), initial: true) { old, new in
            // A book opens from the front.
            if new.isOpen, showsBack { withAnimation(.spring(duration: 0.5, bounce: 0.08)) { turns += 1 } }
            guard !new.isOpen, progress != new.progress else { return }
            withAnimation(old == new ? nil : .spring(duration: 0.7, bounce: 0.15).delay(old.isOpen ? 0.45 : 0)) {
                progress = new.progress
            }
        }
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

    private func turnOver() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.7, bounce: 0.18)) { turns += 1 }
    }
}

private struct Marker: Equatable {
    var isOpen: Bool
    var progress: Double?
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
    let isOpen: Bool
    let followsPhone: Bool
    @Binding var ratio: CGFloat?

    @Environment(\.isBookPressed) private var isPressed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var opening: Double {
        if reduceMotion { return 0 }
        return isOpen ? 2.2 : isPressed ? 0.22 : 0
    }

    var body: some View {
        SolidFaces(
            book: book, entry: entry, timeRead: timeRead, progress: progress, size: size, depth: depth,
            tilt: followsPhone ? BookTilt.shared.angles : .init(), yaw: yaw, opening: opening, ratio: $ratio
        )
        .modifier(WatchesTilt(isOn: followsPhone))
        .animation(.spring(duration: 0.5, bounce: 0.08), value: isOpen)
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

private struct SolidFaces: View, Animatable {
    let book: Book
    let entry: ShelfEntry?
    let timeRead: TimeInterval
    let progress: Double?
    let size: CGSize
    let depth: CGFloat
    /// Kept out of the animation, which would otherwise restart sixty times a second.
    let tilt: BookTilt.Angles
    var yaw: Double
    var opening: Double
    @Binding var ratio: CGFloat?

    @Environment(\.palette) private var palette
    @Shared(.readerAppearance) private var reader

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(yaw, opening) }
        set { (yaw, opening) = (newValue.first, newValue.second) }
    }

    /// Room for corners that swing closer.
    private var frame: CGSize { CGSize(width: size.width * 1.24, height: size.height * 1.16) }

    var body: some View {
        let solid = BookSolid(
            size: size, depth: depth, yaw: yaw + tilt.yaw,
            pitch: BookSolid.restingPitch + tilt.pitch, roll: BookSolid.restingRoll, opening: opening,
            centre: CGPoint(x: frame.width / 2, y: frame.height * 0.5)
        )
        ZStack(alignment: .topLeading) {
            face(.top, of: solid) { PageStack(isAcross: true) }
            face(.bottom, of: solid) { PageStack(isAcross: true) }
            face(.pages, of: solid) { PageStack(isAcross: false) }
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
        return Color.black.opacity(min(max(0.7 - lit, 0) * 0.6, 0.5)).allowsHitTesting(false)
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
            }
        }
    }

    private var spine: some View {
        Color(palette.binding).overlay {
            Text(book.title)
                .font(.custom(BookmarkdFont.displayName, fixedSize: min(depth * 0.5, size.height * 0.05)))
                .foregroundStyle(Color(palette.onBinding))
                .lineLimit(1)
                .frame(width: size.height * 0.84, height: depth)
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
            for line in stride(from: board + 1.5, to: depth - board, by: 1.5) {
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
