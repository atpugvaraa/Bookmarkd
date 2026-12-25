//
//  DocumentLayoutTests.swift
//  BookmarkdTests
//

import CoreGraphics
import Foundation
import Testing

@testable import Bookmarkd

/// The rules that turn positioned lines back into prose. No PDF involved.
@Suite("Document layout")
struct DocumentLayoutTests {
    private static let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)

    /// One line of a page whose text runs from x 50 to x 350.
    private func line(_ text: String, y: CGFloat, x: CGFloat = 50, to right: CGFloat = 350, size: CGFloat = 10) -> PageLine {
        PageLine(
            spans: [TextSpan(text: text)],
            frame: CGRect(x: x, y: y, width: right - x, height: size * 1.2),
            fontSize: size
        )
    }

    private func page(_ index: Int, _ lines: [PageLine]) -> PageContent {
        PageContent(index: index, bounds: Self.bounds, lines: lines, figures: [])
    }

    private func paragraphs(_ chapters: [Chapter]) -> [String] {
        chapters.flatMap(\.blocks).compactMap { block in
            guard case let .paragraph(inlines) = block else { return nil }
            return inlines.map { if case let .text(span) = $0 { span.text } else { "" } }.joined()
                .trimmingCharacters(in: .whitespaces)
        }
    }

    @Test("full lines join into one paragraph, and an indent starts the next")
    func linesJoin() {
        let chapters = DocumentLayout.chapters(from: [page(0, [
            line("It was a long evening and nobody had thought to", y: 500),
            line("light the lamps, so we sat and talked in the dark", y: 486),
            line("until it was time to go.", y: 472, to: 180),
            line("In the morning everything looked ordinary again,", y: 458, x: 65),
            line("which was almost a disappointment.", y: 444, to: 240),
        ])], outline: [])

        #expect(paragraphs(chapters) == [
            "It was a long evening and nobody had thought to light the lamps, so we sat and talked in the dark until it was time to go.",
            "In the morning everything looked ordinary again, which was almost a disappointment.",
        ])
    }

    @Test("lines the PDF stored out of order are read from the top down")
    func storedOutOfOrder() {
        let chapters = DocumentLayout.chapters(from: [page(0, [
            line("and for all of the corrections.", y: 472, to: 190),
            line("We are grateful to everyone who read the early", y: 500),
            line("drafts of this book, for their patience with it", y: 486),
        ])], outline: [])

        #expect(paragraphs(chapters) == [
            "We are grateful to everyone who read the early drafts of this book, for their patience with it and for all of the corrections.",
        ])
    }

    @Test("a paragraph carries on across a page, and the page is still marked")
    func paragraphCrossesPages() {
        let chapters = DocumentLayout.chapters(from: [
            page(0, [line("The road went on past the last of the houses and", y: 60)]),
            page(1, [line("into the trees.", y: 540, to: 130)]),
        ], outline: [])

        #expect(paragraphs(chapters) == ["The road went on past the last of the houses and into the trees."])
        #expect(chapters.flatMap(\.blocks).flatMap(\.pages) == [0, 1])
    }

    @Test("a word split at the line end is rejoined, but a real hyphen survives")
    func hyphenation() {
        let chapters = DocumentLayout.chapters(from: [page(0, [
            line("She had a well-known habit of finishing every con-", y: 500),
            line("versation early, and it was a habit as well-", y: 486),
            line("known as her hat.", y: 472, to: 150),
        ])], outline: [])

        #expect(paragraphs(chapters) == [
            "She had a well-known habit of finishing every conversation early, and it was a habit as well-known as her hat.",
        ])
    }

    @Test("running heads and page numbers are dropped, but a chapter title is not")
    func runningHeads() {
        let pages = (0..<6).map { index in
            page(index, [
                line("THE LONG ROAD", y: 580, x: 150, to: 250),
                line("Chapter \(index + 1)", y: 500, x: 150, to: 250, size: 18),
                line("Something different happened on day number \(index).", y: 460),
                line("\(index + 1)", y: 20, x: 195, to: 205),
            ])
        }
        let chapters = DocumentLayout.chapters(from: pages, outline: [])

        #expect(chapters.compactMap(\.title) == (1...6).map { "Chapter \($0)" })
        #expect(paragraphs(chapters) == (0..<6).map { "Something different happened on day number \($0)." })
    }
}
