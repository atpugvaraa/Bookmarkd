//
//  BookStage.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
import SwiftUI

/// How far along a book is in becoming the page you read, all from one number so the parts
/// can never drift apart.
nonisolated struct BookOpening {
    /// 0 is shut and at rest, 1 is a page the size of the screen.
    var progress: Double

    /// The cover goes first.
    var coverAngle: Double { 2.4 * Self.eased(progress / 0.8) }
    /// Then the book turns to face you.
    var facing: Double { Self.eased(progress / 0.8) }
    /// Its page grows until it is the screen, a little early: a spring takes long over the last
    /// few points, and a strip of the cover would hang at the edge meanwhile.
    var growth: Double { Self.eased((progress - 0.1) / 0.84) }

    private static func eased(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// Carries a book from its place on a screen to a full page and back, above the tab bar.
///
/// The system's zoom can only start from a flat rectangle, so the book itself does the growing
/// and the zoom takes over from the finished page.
@Observable
final class BookStage {
    static let shared = BookStage()

    struct Act {
        /// The `TurningBook` it was picked up from.
        let owner: UUID
        let book: Book
        let entry: ShelfEntry?
        let timeRead: TimeInterval
        let size: CGSize
        let depth: CGFloat
        /// Kept up to date by the owner, whose screen can change while you read.
        var centre: CGPoint
        var yaw: Double
        var pitch: Double
        var isClosing = false
        let onOpened: () -> Void
    }

    fileprivate(set) var act: Act?
    /// The page has reached the edges of the screen.
    fileprivate(set) var isFull = false
    /// The page as it was when the reader closed, to shrink back into the book.
    fileprivate(set) var lastPage: UIImage?

    func open(_ act: Act) {
        guard self.act == nil else { return }
        self.act = act
    }

    func move(_ owner: UUID, to centre: CGPoint) {
        guard act?.owner == owner else { return }
        act?.centre = centre
    }

    /// Photographs the reader just before it goes. False when no book is waiting for it, and
    /// the reader should leave the usual way.
    func keepPage(in window: UIWindow?) -> Bool {
        guard act != nil, let window else { return false }
        lastPage = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        return true
    }

    func close(_ owner: UUID) {
        guard act?.owner == owner else { return }
        // It always goes back front cover up.
        act?.yaw = BookSolid.restingYaw
        act?.pitch = BookSolid.restingPitch
        act?.isClosing = true
    }
}

/// Goes over everything, once, at the root of the app.
struct BookStageView: View {
    private let stage = BookStage.shared

    var body: some View {
        GeometryReader { geo in
            if let act = stage.act {
                StagedBook(act: act, screen: geo.size) {
                    stage.act = nil
                    stage.lastPage = nil
                }
                    .id(act.owner)
                    .palette(of: act.book)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct StagedBook: View {
    let act: BookStage.Act
    let screen: CGSize
    let onClosed: () -> Void

    @State private var progress: Double = 0
    @State private var bookmark: Double?
    @Shared(.shelf) private var shelf
    @Shared(.readerAppearance) private var reader

    private var entry: ShelfEntry? { shelf[id: act.book.id] ?? act.entry }

    var body: some View {
        SolidFaces(
            book: act.book, entry: entry, timeRead: act.timeRead, progress: bookmark,
            size: act.size, depth: act.depth, stage: .init(screen: screen, centre: act.centre),
            lastPage: BookStage.shared.lastPage, yaw: act.yaw, pitch: act.pitch, opening: progress, ratio: .constant(act.size.height / act.size.width)
        )
        // Nothing of the screen behind may show at the edges while the reader takes over.
        .overlay { if BookStage.shared.isFull, BookStage.shared.lastPage == nil { Color(hex: reader.theme.background) } }
        .clipped()
        .onAppear {
            bookmark = BookHistory.progress(of: act.entry)
            withAnimation(.spring(duration: 0.65, bounce: 0)) {
                progress = 1
            }
            Task {
                // Full by now. What is left of the spring is too small to see.
                try? await Task.sleep(for: .milliseconds(500))
                BookStage.shared.isFull = true
                // Once the page is really there for the zoom to start from.
                await Task.yield()
                act.onOpened()
            }
        }
        .onChange(of: act.isClosing) { _, isClosing in
            guard isClosing else { return }
            BookStage.shared.isFull = false
            // The bookmark moves to your new place once the cover is nearly shut.
            withAnimation(.spring(duration: 0.5, bounce: 0.15).delay(0.4)) {
                bookmark = BookHistory.progress(of: entry)
            }
            withAnimation(.spring(duration: 0.55, bounce: 0), completionCriteria: .removed) {
                progress = 0
            } completion: {
                onClosed()
            }
        }
    }
}

extension View {
    /// Where the reader comes from and goes back to: a page the size of the screen, which is
    /// what the book on the stage has grown into by then.
    func readerTransitionSource(in namespace: Namespace.ID) -> some View {
        overlay { FullPage(namespace: namespace) }
    }

    func readerTransition(in namespace: Namespace.ID) -> some View {
        navigationTransition(.zoom(sourceID: "page", in: namespace))
            // Pulling down to scroll must never close the book.
            .interactiveDismissDisabled()
    }
}

/// Something has to be drawn here: from a clear view, the zoom starts at a dot in the middle.
private struct FullPage: View {
    let namespace: Namespace.ID
    @Shared(.readerAppearance) private var reader

    var body: some View {
        Color(hex: reader.theme.background)
            .ignoresSafeArea()
            .matchedTransitionSource(id: "page", in: namespace)
            .ignoresSafeArea()
            .opacity(BookStage.shared.isFull ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
