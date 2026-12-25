//
//  DocumentLayout.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import CoreGraphics
import Foundation

/// A piece of running text, or the point where a printed page began.
///
/// Page starts are kept so the reader can move between the PDF and the text without losing the
/// reader's place.
nonisolated enum Inline: Equatable, Sendable {
    case text(TextSpan)
    case page(Int)
}

nonisolated enum Block: Equatable, Sendable {
    case heading(level: Int, [Inline])
    case paragraph([Inline])
    case figure(fileName: String, altText: String)
    case page(Int)

    var text: String {
        switch self {
        case let .heading(_, inlines), let .paragraph(inlines):
            inlines.map { if case let .text(span) = $0 { span.text } else { "" } }.joined()
        case .figure, .page:
            ""
        }
    }
}

nonisolated struct Chapter: Equatable, Sendable {
    /// `nil` for a continuation split only to keep files small; it gets no contents entry.
    var title: String?
    var blocks: [Block]
}

/// Turns printed pages back into flowing text.
///
/// Pure rules over `PageContent`, so every one of them is testable without a PDF.
nonisolated enum DocumentLayout {
    static func chapters(from pages: [PageContent], outline: [OutlineEntry]) -> [Chapter] {
        let pages = removingRunningHeads(from: pages)
        let blocks = blocks(from: pages)
        return split(blocks, outline: outline)
    }

    // MARK: - Running heads and page numbers

    /// Drops the book title, chapter title and page number printed at the edge of every page.
    ///
    /// Only the outermost printed row at the top and bottom is ever considered, and only when it
    /// is a page number or recurs across pages, so body text cannot be mistaken for one.
    static func removingRunningHeads(from pages: [PageContent]) -> [PageContent] {
        func key(_ line: PageLine) -> String {
            line.text.lowercased().filter { !$0.isNumber && !$0.isWhitespace && !$0.isPunctuation }
        }

        func edgeRows(_ page: PageContent) -> [[Int]] {
            let printed = page.lines.indices.filter { !page.lines[$0].text.allSatisfy(\.isWhitespace) }
            guard let top = printed.max(by: { page.lines[$0].frame.midY < page.lines[$1].frame.midY }),
                  let bottom = printed.min(by: { page.lines[$0].frame.midY < page.lines[$1].frame.midY })
            else { return [] }
            return [(top, true), (bottom, false)].compactMap { edge, isTop in
                let frame = page.lines[edge].frame
                let position = (frame.midY - page.bounds.minY) / page.bounds.height
                guard isTop ? position > 0.82 : position < 0.18 else { return nil }
                return printed.filter { abs(page.lines[$0].frame.midY - frame.midY) < frame.height * 0.5 }
            }
        }

        let bodySize = bodyFontSize(of: pages)
        var exactCounts: [String: Int] = [:]
        for line in pages.flatMap(\.lines) { exactCounts[line.text, default: 0] += 1 }
        /// "Chapter 2" set large, or printed once, opens a chapter even though "Chapter" recurs.
        func opensChapter(_ line: PageLine, isScan: Bool) -> Bool {
            (!isScan && line.fontSize > bodySize * 1.15)
                || (isChapterTitle(line.text) && exactCounts[line.text] == 1)
        }

        var counts: [String: Int] = [:]
        for page in pages {
            for text in Set(edgeRows(page).flatMap { $0 }.map { key(page.lines[$0]) }) where !text.isEmpty {
                counts[text, default: 0] += 1
            }
        }

        return pages.map { page in
            var doomed: Set<Int> = []
            for row in edgeRows(page) {
                let isRunningHead = row.allSatisfy { index in
                    let line = page.lines[index]
                    let key = key(line)
                    return key.isEmpty || isPageNumber(line.text) || counts[key, default: 0] >= 3
                }
                // A row of pure punctuation is a scene break ("* * *"), not a page number.
                let hasContent = row.contains { page.lines[$0].text.contains { $0.isLetter || $0.isNumber } }
                let opensChapter = row.contains { opensChapter(page.lines[$0], isScan: page.isScan) }
                if isRunningHead, hasContent, !opensChapter { doomed.formUnion(row) }
                if page.isScan, isScannedFurniture(row.map { page.lines[$0].text }) { doomed.formUnion(row) }
            }
            var page = page
            page.lines = page.lines.enumerated().filter { !doomed.contains($0.offset) }.map(\.element)
            return page
        }
    }

    /// Edge rows OCR reads too unevenly to recognise by repetition: "8 INTRODUCTION.", where a
    /// number shares the row with capitals, and the printer's lone letter at the foot.
    private static func isScannedFurniture(_ row: [String]) -> Bool {
        let words = row.flatMap { $0.split(separator: " ") }
        if words.count == 1, words[0].count <= 2 { return true }
        guard words.count > 1, let first = words.min(by: { $0.count < $1.count }) else { return false }
        let hasNumber = words.contains { $0.count <= 3 && $0.contains(where: \.isNumber) }
        let rest = words.filter { !$0.contains(where: \.isNumber) }.joined()
        return hasNumber && first.count <= 3 && rest.count <= 60 && !rest.contains(where: \.isLowercase)
    }

    static func isPageNumber(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        guard !trimmed.isEmpty, trimmed.count <= 6 else { return false }
        if trimmed.allSatisfy(\.isNumber) { return true }
        return trimmed.lowercased().allSatisfy { "ivxlc".contains($0) }
    }

    // MARK: - Reading order

    /// Splits a two-column page into left then right, keeping full-width lines where they fall.
    static func columns(of lines: [PageLine], in bounds: CGRect) -> [[PageLine]] {
        guard lines.count >= 12, let gutter = gutter(of: lines, in: bounds) else { return [topToBottom(lines)] }

        var result: [[PageLine]] = []
        var left: [PageLine] = []
        var right: [PageLine] = []
        func flush() {
            if !left.isEmpty { result.append(left) }
            if !right.isEmpty { result.append(right) }
            left = []
            right = []
        }

        for line in lines.sorted(by: { $0.frame.midY > $1.frame.midY }) {
            if line.frame.maxX <= gutter + 2 {
                left.append(line)
            } else if line.frame.minX >= gutter - 2 {
                right.append(line)
            } else {
                flush()
                if let last = result.indices.last, isFullWidth(result[last], gutter: gutter) {
                    result[last].append(line)
                } else {
                    result.append([line])
                }
            }
        }
        flush()
        return result
    }

    /// Some PDFs store a paragraph's lines out of order. Each line moves up past the ones just
    /// before it that sit directly below it; anything beside it, like a sidebar, stays put.
    private static func topToBottom(_ lines: [PageLine]) -> [PageLine] {
        var result: [PageLine] = []
        for line in lines {
            // The rest of a row whose beginning came earlier belongs straight after it.
            if let beginning = result.indices.suffix(6).last(where: {
                isSameRow(result[$0], line) && result[$0].frame.maxX <= line.frame.minX + 2
            }) {
                result.insert(line, at: beginning + 1)
                continue
            }
            var index = result.count
            while index > 0 {
                let other = result[index - 1].frame
                let overlap = min(other.maxX, line.frame.maxX) - max(other.minX, line.frame.minX)
                guard line.frame.midY - other.midY > line.frame.height * 0.5,
                      line.frame.midY - other.midY < line.frame.height * 10,
                      overlap > min(other.width, line.frame.width) * 0.5
                else { break }
                index -= 1
            }
            result.insert(line, at: index)
        }
        return result
    }

    static func isSameRow(_ one: PageLine, _ other: PageLine) -> Bool {
        abs(one.frame.midY - other.frame.midY) < min(one.frame.height, other.frame.height) * 0.4
    }

    private static func isFullWidth(_ lines: [PageLine], gutter: CGFloat) -> Bool {
        lines.allSatisfy { $0.frame.minX < gutter - 2 && $0.frame.maxX > gutter + 2 }
    }

    private static func gutter(of lines: [PageLine], in bounds: CGRect) -> CGFloat? {
        var best: (x: CGFloat, crossing: Int)?
        for step in 0...30 {
            let x = bounds.minX + bounds.width * (0.35 + 0.01 * CGFloat(step))
            let left = lines.filter { $0.frame.maxX <= x }
            let right = lines.filter { $0.frame.minX >= x }
            let crossing = lines.count - left.count - right.count
            // Both sides must read like columns of prose, not a table or an author list.
            guard min(left.count, right.count) >= 6, crossing * 4 <= lines.count,
                  [left, right].allSatisfy({ side in
                      median(side.map(\.frame.width)) > bounds.width * 0.28
                  })
            else { continue }
            if crossing < (best?.crossing ?? .max) { best = (x, crossing) }
        }
        return best?.x
    }

    // MARK: - Paragraphs

    static func blocks(from pages: [PageContent]) -> [Block] {
        let bodySize = bodyFontSize(of: pages)
        let vocabulary = vocabulary(of: pages)
        var builder = BlockBuilder(vocabulary: vocabulary)

        for page in pages {
            builder.startPage(page.index, isScan: page.isScan)
            let figures = page.figures.sorted { $0.frame.maxY > $1.frame.maxY }
            var pending = figures[...]

            for column in columns(of: page.lines, in: page.bounds) {
                let column = column.filter { !$0.text.allSatisfy(\.isWhitespace) }
                // Footnotes sit between a sentence and its continuation overleaf, so they are
                // set after the text without closing the paragraph they interrupt.
                let notes = page.isScan ? 0 : column.reversed().prefix { $0.fontSize < bodySize * 0.93 }.count
                let columnMetrics = ColumnMetrics(column)
                var previous: PageLine?
                for (position, line) in column.enumerated() {
                    if notes > 0, position == column.count - notes { builder.beginNotes(); previous = nil }
                    let metrics = columnMetrics.narrowed(to: line, at: position, in: column)
                    while let figure = pending.first, figure.frame.midY > line.frame.midY,
                          figure.frame.minX < line.frame.maxX, figure.frame.maxX > line.frame.minX {
                        builder.add(figure)
                        pending.removeFirst()
                    }
                    builder.add(
                        line,
                        role: page.isScan
                            ? scannedRole(of: line, next: column.dropFirst(position + 1).first, bodySize: bodySize, metrics: metrics)
                            : role(of: line, bodySize: bodySize, isScan: false, metrics: metrics),
                        after: previous,
                        metrics: metrics
                    )
                    previous = line
                }
                if notes > 0 { builder.endNotes() }
            }
            pending.forEach { builder.add($0) }
        }
        return builder.finish()
    }

    enum Role: Equatable {
        case body
        case heading(Int)
    }

    static func role(of line: PageLine, bodySize: CGFloat, isScan: Bool, metrics: ColumnMetrics) -> Role {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        guard text.count <= 120, text.contains(where: \.isLetter) else { return .body }
        let stands = line.frame.width < metrics.width * 0.8

        if stands, isChapterTitle(text) { return .heading(1) }

        let ratio = line.fontSize / max(bodySize, 1)
        // OCR estimates size from the height of the line, which varies with its letters.
        let threshold: CGFloat = isScan ? 1.5 : 1.15
        if ratio >= threshold {
            return .heading(ratio >= max(1.55, threshold) ? 1 : ratio >= 1.3 ? 2 : 3)
        }
        if line.isBold, stands, ratio >= 0.95, text.last.map({ !".,;:".contains($0) }) ?? false {
            return .heading(3)
        }
        return .body
    }

    /// OCR reports a line beside a drop capital as large, so in a scan size alone proves nothing.
    /// A title also stands apart: it is short, and no sentence runs through it.
    private static func scannedRole(
        of line: PageLine, next: PageLine?, bodySize: CGFloat, metrics: ColumnMetrics
    ) -> Role {
        func startsLowercase(_ text: String) -> Bool { text.first(where: \.isLetter)?.isLowercase ?? false }
        let isShort = line.frame.width < metrics.width * 0.8
        let isMidSentence = startsLowercase(line.text) || next.map { startsLowercase($0.text) } ?? false
        guard isShort, !isMidSentence else { return .body }
        return role(of: line, bodySize: bodySize, isScan: true, metrics: metrics)
    }

    static func isChapterTitle(_ text: String) -> Bool {
        let numbered = #"^(chapter|part|book|letter|canto|act|section)\s+([ivxlc]+|\d+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty([- ]\w+)?)\b[.:]?\s*[^a-z]?.{0,60}$"#
        let named = #"^(prologue|epilogue|preface|introduction|foreword|afterword|contents|acknowledge?ments|bibliography|glossary|index|appendix(\s+\w)?)[.:]?$"#
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        if text.range(of: named, options: options) != nil { return true }
        guard text.range(of: numbered, options: options) != nil else { return false }
        // "Part one of the plan was simple." is a sentence, not a title.
        return text.first?.isUppercase == true && !(text.hasSuffix(".") && text.split(separator: " ").count > 3)
    }

    static func bodyFontSize(of pages: [PageContent]) -> CGFloat {
        var weights: [CGFloat: Int] = [:]
        for line in pages.flatMap(\.lines) {
            weights[(line.fontSize * 2).rounded() / 2, default: 0] += line.text.count
        }
        if pages.contains(where: \.isScan) {
            return median(pages.flatMap(\.lines).filter { $0.text.count > 20 }.map(\.fontSize))
        }
        return weights.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 0
    }

    static func median(_ values: [CGFloat]) -> CGFloat {
        guard !values.isEmpty else { return 0 }
        return values.sorted()[values.count / 2]
    }

    /// Every word that appears whole on a line, used to decide what a line-end hyphen meant.
    private static func vocabulary(of pages: [PageContent]) -> Set<String> {
        var words: Set<String> = []
        for line in pages.flatMap(\.lines) {
            var tokens = line.text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "-" })
            if line.text.hasSuffix("-") { tokens = tokens.dropLast() }
            words.formUnion(tokens.map(String.init))
        }
        return words
    }

    // MARK: - Chapters

    static func split(_ blocks: [Block], outline: [OutlineEntry]) -> [Chapter] {
        var starts: [Int: String] = [:]

        // The PDF's own outline first: it is the author's, not a guess.
        for entry in outline {
            guard let pageStart = blocks.firstIndex(where: { block in block.pages.contains(entry.pageIndex) })
            else { continue }
            let pageEnd = blocks[(pageStart + 1)...].firstIndex { !$0.pages.isEmpty } ?? blocks.endIndex
            let wanted = simplified(entry.title)
            let match = (pageStart..<pageEnd).first { index in
                guard case .heading = blocks[index] else { return false }
                let found = simplified(blocks[index].text)
                return !found.isEmpty && (wanted.contains(found) || found.contains(wanted))
            }
            let index = match ?? pageStart
            if starts[index] == nil { starts[index] = entry.title }
        }

        // Then every top-level heading, because outlines are often coarse or missing.
        for (index, block) in blocks.enumerated() {
            if case .heading(level: 1, _) = block, starts[index] == nil {
                starts[index] = block.text.trimmingCharacters(in: .whitespaces)
            }
        }

        var chapters: [Chapter] = []
        var current = Chapter(title: nil, blocks: [])
        for (index, block) in blocks.enumerated() {
            if let title = starts[index] {
                // "Chapter 2" straight above "The Storm" is one chapter, not two.
                if current.title != nil, !current.blocks.isEmpty,
                   current.blocks.allSatisfy({ if case .paragraph = $0 { false } else { true } }) {
                    if case .heading = block { current.title = join(current.title, title) }
                } else {
                    // The page marker belongs with the chapter that opens on it.
                    var opening: [Block] = []
                    if case .page? = current.blocks.last { opening = [current.blocks.removeLast()] }
                    if !current.blocks.isEmpty { chapters.append(current) }
                    current = Chapter(title: title, blocks: opening)
                }
            }
            current.blocks.append(block)
        }
        if !current.blocks.isEmpty { chapters.append(current) }
        return chapters.flatMap(limitingLength)
    }

    private static func join(_ first: String?, _ second: String) -> String {
        guard let first, simplified(first) != simplified(second) else { return second }
        return "\(first): \(second)"
    }

    private static func simplified(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// A web view slows down on one enormous file, so very long chapters continue in another.
    private static func limitingLength(_ chapter: Chapter) -> [Chapter] {
        var result: [Chapter] = []
        var part = Chapter(title: chapter.title, blocks: [])
        var length = 0
        for block in chapter.blocks {
            if length > 120_000, case .paragraph = block {
                result.append(part)
                part = Chapter(title: nil, blocks: [])
                length = 0
            }
            part.blocks.append(block)
            length += block.text.utf8.count
        }
        result.append(part)
        return result
    }
}

nonisolated extension Block {
    /// Printed pages that begin inside this block.
    var pages: [Int] {
        switch self {
        case let .page(index): [index]
        case let .heading(_, inlines), let .paragraph(inlines):
            inlines.compactMap { if case let .page(index) = $0 { index } else { nil } }
        case .figure: []
        }
    }
}

// MARK: - Column metrics

nonisolated struct ColumnMetrics: Equatable {
    var left: CGFloat = 0
    var right: CGFloat = 0
    /// Distance between baselines of consecutive lines.
    var pitch: CGFloat = 0

    var width: CGFloat { max(right - left, 1) }

    init(_ lines: [PageLine]) {
        guard !lines.isEmpty else { return }
        // The margin most lines share, not the leftmost thing on the page.
        var margins: [Int: Int] = [:]
        for line in lines { margins[Int((line.frame.minX / 3).rounded()), default: 0] += 1 }
        let common = margins.max { ($0.value, -$0.key) < ($1.value, -$1.key) }!.key
        left = CGFloat(common) * 3
        let ends = lines.map(\.frame.maxX).sorted()
        right = ends[min(ends.count - 1, ends.count * 9 / 10)]
        let steps = zip(lines, lines.dropFirst()).map { $0.frame.midY - $1.frame.midY }.filter { $0 > 1 }
        pitch = DocumentLayout.median(steps)
    }
}

nonisolated extension ColumnMetrics {
    /// The right edge that applies to one line. An abstract or a quotation is set narrower than
    /// the rest of the page, and judging its lines by the page's margin would break every one.
    func narrowed(to line: PageLine, at position: Int, in column: [PageLine]) -> ColumnMetrics {
        let range = max(0, position - 3)...min(column.count - 1, position + 3)
        let neighbours = column[range].filter {
            abs($0.frame.minX - line.frame.minX) < line.fontSize * 2.5
                && abs($0.fontSize - line.fontSize) < line.fontSize * 0.08
        }
        var metrics = self
        if neighbours.count >= 3, let edge = neighbours.map(\.frame.maxX).max() {
            metrics.right = min(edge, max(right, left + 1))
        }
        return metrics
    }
}

// MARK: - Building blocks

private nonisolated struct BlockBuilder {
    let vocabulary: Set<String>
    private var blocks: [Block] = []
    /// The paragraph or heading that the next line may continue.
    private var open: (index: Int, role: DocumentLayout.Role, line: PageLine, metrics: ColumnMetrics, isListItem: Bool)?
    private var interrupted: (index: Int, role: DocumentLayout.Role, line: PageLine, metrics: ColumnMetrics, isListItem: Bool)?
    private var pendingPage: Int?
    private var isScan = false

    init(vocabulary: Set<String>) {
        self.vocabulary = vocabulary
    }

    mutating func startPage(_ index: Int, isScan: Bool) {
        self.isScan = isScan
        if let pendingPage { blocks.append(.page(pendingPage)) }
        pendingPage = index
    }

    mutating func beginNotes() {
        interrupted = open
        open = nil
    }

    mutating func endNotes() {
        open = interrupted
        interrupted = nil
    }

    mutating func finish() -> [Block] {
        if let pendingPage { blocks.append(.page(pendingPage)) }
        return blocks
    }

    mutating func add(_ figure: PageFigure) {
        // The open paragraph stays open: text often continues on the far side of a picture.
        if let pendingPage {
            blocks.append(.page(pendingPage))
            self.pendingPage = nil
        }
        blocks.append(.figure(fileName: figure.fileName, altText: figure.altText))
    }

    mutating func add(
        _ line: PageLine, role: DocumentLayout.Role, after previous: PageLine?, metrics: ColumnMetrics
    ) {
        if let open, open.role == role, continues(line, role: role, after: previous, metrics: metrics) {
            append(line, to: open.index)
            self.open = (open.index, role, line, metrics, open.isListItem)
            return
        }

        if let pendingPage {
            blocks.append(.page(pendingPage))
            self.pendingPage = nil
        }
        let inlines = line.spans.map(Inline.text)
        switch role {
        case .body: blocks.append(.paragraph(inlines))
        case let .heading(level): blocks.append(.heading(level: level, inlines))
        }
        open = (blocks.count - 1, role, line, metrics, Self.isListItem(line.text))
    }

    private func continues(
        _ line: PageLine, role: DocumentLayout.Role, after previous: PageLine?, metrics: ColumnMetrics
    ) -> Bool {
        guard let open else { return false }
        let last = open.line

        if case .heading = role {
            // A title wrapped over two lines, but never two titles.
            guard let previous, previous == last else { return false }
            return previous.frame.minY - line.frame.maxY < line.frame.height * 0.7
                && abs(previous.fontSize - line.fontSize) < 1
                && !DocumentLayout.isChapterTitle(line.text)
                && !DocumentLayout.isChapterTitle(previous.text)
        }

        let text = line.text.trimmingCharacters(in: .whitespaces)
        // A scanned page curves and its lines come out uneven, so there the words decide first.
        let isUnfinished = isScan && !endsSentence(last.text)
        if isUnfinished, text.first(where: \.isLetter)?.isLowercase ?? false { return true }
        if Self.isBullet(text) || (Self.isListItem(text) && endsSentence(last.text)) { return false }
        // The rule a typesetter follows: a line only stops early when the paragraph is over. If
        // the next line's first word would have fitted, this break was deliberate.
        let isWellShort = last.frame.maxX < open.metrics.right - open.metrics.width * 0.35
        if isUnfinished ? isWellShort : endsEarly(last, before: text, line: line, metrics: open.metrics) {
            return false
        }

        let em = max(line.fontSize, 4)
        let isIndented = line.frame.minX - metrics.left > em * 0.7
        let wasIndented = last.frame.minX - open.metrics.left > em * 0.7

        guard let previous, previous == last else {
            // Across a page, a column or a picture.
            let startsLowercase = text.first?.isLowercase ?? false
            return startsLowercase || (!isIndented && !endsSentence(last.text))
        }

        let step = previous.frame.midY - line.frame.midY
        if step < -metrics.pitch * 0.5 { return false }
        if metrics.pitch > 0, step > metrics.pitch * 1.4 { return false }
        if abs(previous.fontSize - line.fontSize) > max(1.2, line.fontSize * 0.2) { return false }
        // A first-line indent starts a paragraph; a block that is indented throughout does not.
        return !isIndented || open.isListItem || wasIndented && abs(line.frame.minX - previous.frame.minX) < em * 0.7
            || line.frame.midY > previous.frame.minY
    }

    private static func isBullet(_ text: String) -> Bool {
        text.range(of: #"^\s*[•▪◦‣●–—-]\s"#, options: .regularExpression) != nil
    }

    private static func isListItem(_ text: String) -> Bool {
        isBullet(text) || text.range(of: #"^\s*(\(?\d{1,3}[.)]\s|\[\d+\])"#, options: .regularExpression) != nil
    }

    private func endsEarly(
        _ last: PageLine, before text: String, line: PageLine, metrics: ColumnMetrics
    ) -> Bool {
        guard !last.text.hasSuffix("-"), !text.isEmpty, !DocumentLayout.isSameRow(last, line) else { return false }
        let firstWord = text.prefix { !$0.isWhitespace }.count
        let characterWidth = line.frame.width / CGFloat(text.count)
        let needed = CGFloat(firstWord + 1) * characterWidth
        return last.frame.maxX + needed < metrics.right - metrics.width * 0.03
    }

    private func endsSentence(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'”’»)]")))
        return trimmed.last.map { ".!?:…".contains($0) } ?? false
    }

    // MARK: Joining lines

    private mutating func append(_ line: PageLine, to index: Int) {
        guard var inlines = blocks[index].inlines else { return }
        var spans = line.spans
        if !spans.isEmpty {
            spans[0].text = String(spans[0].text.drop(while: \.isWhitespace))
        }
        let marker: [Inline] = pendingPage.map { [.page($0)] } ?? []
        pendingPage = nil

        if case var .text(tail)? = inlines.last {
            tail.text = Self.join(tail.text, to: spans.first?.text ?? "", vocabulary: vocabulary)
            inlines[inlines.count - 1] = .text(tail)
        }
        inlines += marker

        for span in spans {
            if case var .text(tail)? = inlines.last,
               tail.isBold == span.isBold, tail.isItalic == span.isItalic {
                tail.text += span.text
                inlines[inlines.count - 1] = .text(tail)
            } else {
                inlines.append(.text(span))
            }
        }
        blocks[index].inlines = inlines
    }

    /// Prepares the end of one line to meet the start of the next: a space, nothing, or an
    /// undone hyphen.
    static func join(_ head: String, to next: String, vocabulary: Set<String>) -> String {
        var head = head
        while head.last?.isWhitespace == true { head.removeLast() }
        guard let last = head.last, let first = next.first else { return head }

        if last == "\u{AD}" { return String(head.dropLast()) }
        if last == "-", first.isLetter, head.dropLast().last?.isLetter == true {
            let front = head.dropLast().reversed().prefix { $0.isLetter || $0 == "-" }.reversed()
            let back = next.prefix { $0.isLetter }
            let hyphenated = (String(front) + "-" + back).lowercased()
            let solid = (String(front) + back).lowercased()
            // The book itself usually shows how it spells the word elsewhere.
            if vocabulary.contains(solid) { return String(head.dropLast()) }
            if vocabulary.contains(hyphenated) || first.isUppercase { return head }
            // "state-of-the-" + "art-based": the word is still hyphenating.
            if next.dropFirst(back.count).first == "-" { return head }
            if front.count >= 4, back.count >= 4,
               vocabulary.contains(String(front).lowercased()), vocabulary.contains(back.lowercased()) {
                return head
            }
            return String(head.dropLast())
        }
        if last == "—" || last == "–" || last == "-" || last == "/" { return head }
        // Chinese and Japanese run lines together with no space.
        if last.isIdeographic || first.isIdeographic { return head }
        return head + " "
    }
}

private nonisolated extension Character {
    var isIdeographic: Bool {
        unicodeScalars.first.map { (0x3000...0x9FFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) } ?? false
    }
}

private nonisolated extension Block {
    var inlines: [Inline]? {
        get {
            switch self {
            case let .heading(_, inlines), let .paragraph(inlines): inlines
            case .figure, .page: nil
            }
        }
        set {
            guard let newValue else { return }
            switch self {
            case let .heading(level, _): self = .heading(level: level, newValue)
            case .paragraph: self = .paragraph(newValue)
            case .figure, .page: break
            }
        }
    }
}
