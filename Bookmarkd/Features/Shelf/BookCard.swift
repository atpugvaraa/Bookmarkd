//
//  BookCard.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 14/06/26.
//

import Kingfisher
import SwiftUI

/// A closed book seen from the front, with its pages showing along the top and right.
///
/// Every screen draws books with this, at whatever width it needs. The height follows the
/// cover art, and longer books are thicker.
struct BookCard: View {
    let book: Book
    var width: CGFloat = 130
    /// Share read, for the bookmark. Nil for none.
    var progress: Double?

    @State private var ratio: CGFloat?
    @Environment(\.isBookPressed) private var isPressed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat { width * (ratio ?? BookCover.knownRatio(of: book)) }
    private var depth: CGFloat { width * Self.thickness(pageCount: book.pageCount) }

    /// Share of the width: slim at 100 pages, thickest from 800 up.
    static func thickness(pageCount: Int?) -> CGFloat {
        let pages = CGFloat(pageCount ?? 300)
        return 0.03 + 0.035 * min(max((pages - 100) / 700, 0), 1)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PageBlock(depth: depth)
            // What shows when the cover lifts.
            Rectangle()
                .fill(Color.pageEdge)
                .frame(width: width, height: height)
            BookCover(book: book, size: CGSize(width: width, height: height), progress: progress, ratio: $ratio)
                .rotation3DEffect(
                    .degrees(isPressed && !reduceMotion ? -16 : 0),
                    axis: (x: 0, y: 1, z: 0),
                    anchor: .leading,
                    perspective: 0.5
                )
        }
        .frame(width: width + depth, height: height + depth)
        .compositingGroup()
        .shadow(color: .highlight.opacity(0.28), radius: width * 0.015, x: width * 0.01, y: width * 0.012)
        .shadow(color: .highlight.opacity(0.26), radius: width * 0.09, x: width * 0.05, y: width * 0.07)
        .animation(.spring(duration: 0.28, bounce: 0.1), value: isPressed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.label(for: book))
    }

    static func label(for book: Book) -> String {
        book.authors.isEmpty ? book.title : "\(book.title), \(book.authorDisplay)"
    }
}

/// The front of a book: its art, or its title on cloth, with the groove where the cover folds.
struct BookCover: View {
    let book: Book
    let size: CGSize
    var progress: Double?
    /// Set once the art has loaded and its shape is known.
    @Binding var ratio: CGFloat?

    private var width: CGFloat { size.width }

    /// Height over width, remembered so a book already seen never changes size on screen.
    private static var ratios: [URL: CGFloat] = [:]

    static func knownRatio(of book: Book) -> CGFloat {
        book.displayCoverURL.flatMap { ratios[$0] } ?? 1.5
    }

    var body: some View {
        KFImage(book.displayCoverURL)
            .onSuccess { result in
                let art = result.image.size
                guard art.width > 0, let url = book.displayCoverURL else { return }
                let loaded = min(max(art.height / art.width, 1.25), 1.7)
                Self.ratios[url] = loaded
                ratio = loaded
            }
            .placeholder { _ in clothCover.frame(width: width, height: size.height) }
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: width, height: size.height)
            .clipped()
            .overlay(alignment: .leading) { hinge }
            .overlay(alignment: .topTrailing) {
                Bookmark(length: progress ?? 0)
                    .frame(width: width * 0.075)
                    .padding(.trailing, width * 0.1)
            }
    }

    /// The groove where a hardback's cover folds.
    private var hinge: some View {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(0.14), location: 0),
                .init(color: .white.opacity(0.04), location: 0.45),
                .init(color: .black.opacity(0.26), location: 0.68),
                .init(color: .white.opacity(0.12), location: 0.84),
                .init(color: .clear, location: 1)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(width: width * 0.075)
    }

    /// Small enough that the longest word stays on one line.
    private var titleSize: CGFloat {
        let longestWord = book.title.split(separator: " ").map(\.count).max() ?? 1
        return width * min(0.12, 1.05 / CGFloat(max(longestWord, 1)))
    }

    /// A book without art still says which book it is.
    private var clothCover: some View {
        Color.cloth.overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: width * 0.05) {
                Text(book.title)
                    .font(.custom(BookmarkdFont.displayName, fixedSize: max(titleSize, 6)))
                    .lineLimit(5)
                Text(book.authorDisplay)
                    .font(.system(size: max(width * 0.07, 5)))
                    .opacity(0.8)
                    .lineLimit(2)
            }
            .foregroundStyle(Color.pageEdge)
            .multilineTextAlignment(.leading)
            .padding(.leading, width * 0.14)
            .padding([.trailing, .top], width * 0.09)
        }
    }
}

/// A ribbon hanging down the cover, as long as the part of the book already read.
private struct Bookmark: View, Animatable {
    /// 0 to 1. Zero is no bookmark.
    var length: Double
    @Environment(\.palette) private var palette

    var animatableData: Double {
        get { length }
        set { length = newValue }
    }

    var body: some View {
        GeometryReader { geo in
            let notch = geo.size.width * 0.55
            // Never so short that it stops looking like a bookmark.
            let end = length > 0 ? max(geo.size.height * length, geo.size.width * 1.7) : 0
            Path { path in
                guard end > 0 else { return }
                path.addLines([
                    .zero, CGPoint(x: geo.size.width, y: 0), CGPoint(x: geo.size.width, y: end),
                    CGPoint(x: geo.size.width / 2, y: end - notch), CGPoint(x: 0, y: end)
                ])
                path.closeSubpath()
            }
            .fill(Color(palette.bookmark))
            .shadow(color: .black.opacity(0.35), radius: 1.2, x: 0.5, y: 0.8)
        }
    }
}

/// The pages and back cover behind the front one, drawn as two real faces so they meet at the
/// corner.
private struct PageBlock: View {
    let depth: CGFloat

    var body: some View {
        Canvas { context, size in
            let w = size.width - depth, h = size.height - depth

            var top = Path()
            top.addLines([
                CGPoint(x: 0, y: depth), CGPoint(x: depth, y: 0),
                CGPoint(x: w + depth, y: 0), CGPoint(x: w, y: depth)
            ])
            top.closeSubpath()
            context.fill(top, with: .color(.pageEdge))

            var side = Path()
            side.addLines([
                CGPoint(x: w, y: depth), CGPoint(x: w + depth, y: 0),
                CGPoint(x: w + depth, y: h), CGPoint(x: w, y: h + depth)
            ])
            side.closeSubpath()
            context.fill(side, with: .color(.pageEdgeShade))

            // Pages, about one line every two points.
            let count = max(Int(depth / 2), 2)
            for index in 1..<count {
                let d = depth * CGFloat(index) / CGFloat(count)
                var line = Path()
                line.move(to: CGPoint(x: d, y: depth - d))
                line.addLine(to: CGPoint(x: w + d, y: depth - d))
                line.addLine(to: CGPoint(x: w + d, y: h + depth - d))
                context.stroke(line, with: .color(.highlight.opacity(0.18)), lineWidth: 0.5)
            }

            var back = Path()
            back.move(to: CGPoint(x: depth, y: 0.5))
            back.addLine(to: CGPoint(x: w + depth - 0.5, y: 0.5))
            back.addLine(to: CGPoint(x: w + depth - 0.5, y: h))
            context.stroke(back, with: .color(.highlight.opacity(0.75)), lineWidth: 1)
        }
    }
}

// MARK: - Pressing

/// Lifts the cover of any `BookCard` inside the button while it is held.
struct BookButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .environment(\.isBookPressed, configuration.isPressed)
    }
}

extension ButtonStyle where Self == BookButtonStyle {
    static var book: BookButtonStyle { BookButtonStyle() }
}

extension EnvironmentValues {
    @Entry var isBookPressed = false
}

#Preview {
    HStack(alignment: .bottom, spacing: 24) {
        BookCard(book: Book(id: "1", title: "Letters to a Young Poet", authors: ["Rainer Maria Rilke"], pageCount: 90))
        BookCard(book: Book(id: "2", title: "Middlemarch", authors: ["George Eliot"], pageCount: 880))
    }
    .padding(40)
    .background(.accent)
}
