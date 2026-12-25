//
//  PageContent.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import CoreGraphics
import Foundation

// What one PDF page contains, before anyone decides what is a paragraph and what is a heading.
//
// Everything here is plain values in PDF page space (origin bottom-left, points), so the layout
// rules in `DocumentLayout` can be tested without a PDF.

nonisolated struct TextSpan: Equatable, Sendable {
    var text: String
    var isBold = false
    var isItalic = false
}

/// One printed line of text.
nonisolated struct PageLine: Equatable, Sendable {
    var spans: [TextSpan]
    var frame: CGRect
    var fontSize: CGFloat

    var text: String { spans.map(\.text).joined() }

    var isBold: Bool { !spans.isEmpty && spans.allSatisfy { $0.isBold || $0.text.allSatisfy(\.isWhitespace) } }
}

/// A region kept as a picture: an illustration, a chart, a table or a displayed equation.
nonisolated struct PageFigure: Equatable, Sendable {
    var frame: CGRect
    var fileName: String
    /// Any text inside the region, so a table is still searchable and VoiceOver can read it.
    var altText = ""
}

nonisolated struct PageContent: Equatable, Sendable {
    /// Zero-based index in the PDF.
    var index: Int
    var bounds: CGRect
    var lines: [PageLine] = []
    var figures: [PageFigure] = []
    /// The text came from OCR, so its font sizes are estimates.
    var isScan = false
    /// The page could not be turned into text at all and is carried over as one picture.
    var isWholePagePicture = false
}

/// One entry of the PDF's own outline.
nonisolated struct OutlineEntry: Equatable, Sendable {
    var title: String
    var pageIndex: Int
}
