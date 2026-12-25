//
//  PDFPageReader.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Reads one PDF page into lines of text and pictures.
///
/// Three routes, tried in order: the page's own text; OCR when the page is a scan; and, when
/// neither gives text, the page itself as a picture. Nothing on a page is ever silently dropped.
nonisolated struct PDFPageReader {
    /// Where pictures are written as they are found, so a long book never holds them in memory.
    let imageDirectory: URL

    func read(_ page: PDFPage, index: Int) throws -> PageContent {
        let bounds = page.bounds(for: .cropBox)
        var content = PageContent(index: index, bounds: bounds)
        let scan = page.pageRef.map(PDFContentScanner.scan)

        let coversPage = scan?.imageFrames.contains { frame in
            let visible = frame.intersection(bounds)
            return visible.width * visible.height > bounds.width * bounds.height * 0.8
        } ?? false
        let text = page.string ?? ""
        let letters = text.unicodeScalars.count { CharacterSet.alphanumerics.contains($0) }

        // A cover is kept exactly as printed, unless the scan simply starts with a page of text.
        if index == 0, coversPage || letters == 0 {
            let read = try readByOCR(page, content, hasDrawing: true)
            let isPageOfText = read.figures.isEmpty && read.lines.count { $0.text.count > 25 } >= 2
            return isPageOfText ? read : try wholePagePicture(page, content)
        }
        if page.rotation % 360 != 0 || coversPage || letters < 8 || isGarbled(text) {
            return try readByOCR(page, content, hasDrawing: coversPage || !(scan?.pathFrames.isEmpty ?? true) || !(scan?.imageFrames.isEmpty ?? true) || letters > 0)
        }

        var lines = printedLines(on: page, runs: scan?.runs ?? [])
        let regions = pictureRegions(scan: scan, lines: lines, bounds: bounds)
        for region in regions {
            let inside = lines.filter { region.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            lines.removeAll { region.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            content.figures.append(try picture(
                of: region, on: page, index: index, number: content.figures.count,
                altText: inside.map(\.text).joined(separator: " ")
            ))
        }
        content.lines = lines
        return content
    }

    // MARK: - The page's own text

    private func printedLines(on page: PDFPage, runs: [PDFContentScanner.FontRun]) -> [PageLine] {
        guard let selection = page.selection(for: page.bounds(for: .cropBox)) else { return [] }
        var lines: [PageLine] = []
        for piece in selection.selectionsByLine() {
            let frame = piece.bounds(for: page)
            guard let attributed = piece.attributedString, attributed.length > 0,
                  frame.width > 0, frame.height > 0 else { continue }
            let text = clean(attributed.string)
            // Sideways text in a margin (arXiv stamps, scanner marks) is not part of the book.
            guard !text.allSatisfy(\.isWhitespace), !(text.count > 3 && frame.height > frame.width * 2)
            else { continue }

            let line = PageLine(
                spans: spans(of: piece, on: page, frame: frame, text: text, runs: runs),
                frame: frame,
                fontSize: dominantFontSize(of: attributed)
            )
            // PDFKit breaks a row wherever the font or spacing changes; put those pieces back.
            if let last = lines.last, isSameRow(last, line) {
                var merged = last
                let gap = line.frame.minX - last.frame.maxX
                if gap > last.fontSize * 0.15, last.text.last?.isWhitespace == false, let end = merged.spans.indices.last {
                    merged.spans[end].text += " "
                }
                merged.spans = coalesced(merged.spans + line.spans)
                merged.frame = last.frame.union(line.frame)
                merged.fontSize = max(last.text.count, line.text.count) == line.text.count ? line.fontSize : last.fontSize
                lines[lines.count - 1] = merged
            } else {
                lines.append(line)
            }
        }
        return lines
    }

    private func isSameRow(_ first: PageLine, _ second: PageLine) -> Bool {
        let overlap = min(first.frame.maxY, second.frame.maxY) - max(first.frame.minY, second.frame.minY)
        let gap = second.frame.minX - first.frame.maxX
        let height = min(first.frame.height, second.frame.height)
        return overlap > height * 0.5 && gap > -2 && gap < max(first.fontSize, 6) * 1.5
    }

    private func dominantFontSize(of string: NSAttributedString) -> CGFloat {
        var weights: [CGFloat: Int] = [:]
        string.enumerateAttribute(.font, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            guard let value else { return }
            // UIFont and CTFont are the same object; CoreText keeps this file free of UIKit.
            weights[(CTFontGetSize(value as! CTFont) * 10).rounded() / 10, default: 0] += range.length
        }
        return weights.max { $0.value < $1.value }?.key ?? 0
    }

    /// Splits a line wherever its real font turns bold or italic.
    private func spans(
        of piece: PDFSelection, on page: PDFPage, frame: CGRect, text: String, runs: [PDFContentScanner.FontRun]
    ) -> [TextSpan] {
        let nearby = runs.filter { run in
            run.frame.midY > frame.minY && run.frame.midY < frame.maxY
                && run.frame.maxX > frame.minX && run.frame.minX < frame.maxX
        }
        guard let first = nearby.first else { return [TextSpan(text: text)] }
        if nearby.allSatisfy({ $0.isBold == first.isBold && $0.isItalic == first.isItalic && !$0.isMath }) {
            return [TextSpan(text: text, isBold: first.isBold, isItalic: first.isItalic)]
        }

        guard let pageText = page.string as NSString? else { return [TextSpan(text: text)] }
        var characters: [TextSpan] = []
        var style = (isBold: first.isBold, isItalic: first.isItalic)
        var previousEnd: CGFloat?
        for rangeIndex in 0..<piece.numberOfTextRanges(on: page) {
            let range = piece.range(at: rangeIndex, on: page)
            for location in range.location..<min(range.location + range.length, pageText.length) {
                let character = pageText.substring(with: NSRange(location: location, length: 1))
                if character.allSatisfy(\.isWhitespace) {
                    previousEnd = nil
                } else {
                    let box = page.characterBounds(at: location)
                    if let run = nearby.first(where: { $0.frame.minX <= box.midX && box.midX <= $0.frame.maxX }) {
                        style = (run.isBold, run.isItalic)
                    }
                    // PDFKit often loses the space where italic meets roman.
                    if let previousEnd, box.minX - previousEnd > frame.height * 0.18 {
                        characters.append(TextSpan(text: " "))
                    }
                    previousEnd = box.maxX
                }
                characters.append(TextSpan(text: character, isBold: style.isBold, isItalic: style.isItalic))
            }
        }
        var result = coalesced(styledByWord(characters))
        for index in result.indices { result[index].text = clean(result[index].text) }
        // Splitting must never change the words; fall back to plain text if it would.
        let squash = { (string: String) in string.filter { !$0.isWhitespace } }
        guard squash(result.map(\.text).joined()) == squash(text) else { return [TextSpan(text: text)] }
        return result.filter { !$0.text.isEmpty }
    }

    /// Gives each word one style. Run edges are computed from font widths and can be a hair off,
    /// which would otherwise italicise the last letter of a neighbouring word.
    private func styledByWord(_ characters: [TextSpan]) -> [TextSpan] {
        var result: [TextSpan] = []
        for word in characters.split(omittingEmptySubsequences: false, whereSeparator: { $0.text.allSatisfy(\.isWhitespace) }) {
            if !result.isEmpty {
                let last = result[result.count - 1]
                result.append(TextSpan(text: " ", isBold: last.isBold, isItalic: last.isItalic))
            }
            let isBold = word.count(where: \.isBold) * 2 > word.count
            let isItalic = word.count(where: \.isItalic) * 2 > word.count
            result += word.map { TextSpan(text: $0.text, isBold: isBold, isItalic: isItalic) }
        }
        return result
    }

    private func coalesced(_ spans: [TextSpan]) -> [TextSpan] {
        spans.reduce(into: []) { result, span in
            if let last = result.last, last.isBold == span.isBold, last.isItalic == span.isItalic {
                result[result.count - 1].text += span.text
            } else {
                result.append(span)
            }
        }
    }

    private func clean(_ string: String) -> String {
        let ligatures: [Character: String] = [
            "\u{FB00}": "ff", "\u{FB01}": "fi", "\u{FB02}": "fl", "\u{FB03}": "ffi", "\u{FB04}": "ffl",
            "\u{FB05}": "st", "\u{FB06}": "st",
        ]
        var result = ""
        for character in string {
            if let plain = ligatures[character] {
                result += plain
            } else if character.isNewline || character == "\t" || character == "\u{A0}" {
                result += " "
            } else if character.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0xFFFE || $0.value == 0xFFFF }) {
                continue
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// Some PDFs embed fonts with no usable character map, so the "text" is private-use noise.
    private func isGarbled(_ text: String) -> Bool {
        let scalars = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        guard scalars.count > 20 else { return false }
        let bad = scalars.count {
            $0.value == 0xFFFD || (0xE000...0xF8FF).contains($0.value) || CharacterSet.controlCharacters.contains($0)
        }
        return bad * 10 > scalars.count
    }

    // MARK: - Regions that stay pictures

    private func pictureRegions(scan: PDFContentScanner?, lines: [PageLine], bounds: CGRect) -> [CGRect] {
        guard let scan else { return [] }
        let pageArea = bounds.width * bounds.height

        var regions = scan.imageFrames
            .map { $0.intersection(bounds) }
            .filter { !$0.isNull && $0.width > 24 && $0.height > 24 && $0.width * $0.height < pageArea * 0.95 }

        // Charts, diagrams and ruled tables: many strokes close together. A lone rule or a tinted
        // box behind a paragraph is decoration, and its text should stay text.
        let strokes = scan.pathFrames
            .map { $0.intersection(bounds) }
            .filter { !$0.isNull && $0.width * $0.height < pageArea * 0.8 }
        regions += clusters(of: strokes, within: 8)
            .filter { $0.count >= 6 && $0.frame.width > 40 && $0.frame.height > 30 }
            .map { $0.frame.insetBy(dx: -4, dy: -4).intersection(bounds) }

        let rules = scan.pathFrames.filter { $0.height < 3 && $0.width > 60 }
        regions += tableRegions(lines, bounds: bounds).map { table in
            // The rules above and below a table mark where its header and footer really end.
            let near = rules.filter { $0.minX < table.maxX && $0.maxX > table.minX }
            let top = near.filter { $0.midY >= table.maxY - 2 && $0.midY < table.maxY + 60 }.map(\.midY).max()
            let bottom = near.filter { $0.midY <= table.minY + 2 && $0.midY > table.minY - 40 }.map(\.midY).min()
            let low = bottom ?? table.minY
            return CGRect(x: table.minX, y: low, width: table.width, height: (top ?? table.maxY) - low)
        }
        regions += ruledTableRegions(rules, lines: lines, bounds: bounds)
        regions += equationRegions(lines, runs: scan.runs, bounds: bounds)

        // Labels sit just outside the shapes they describe; pull them in.
        regions = merged(regions).map { region in
            lines.reduce(region) { grown, line in
                let overlap = grown.intersection(line.frame)
                guard !overlap.isNull, line.frame.width < bounds.width * 0.5
                    || overlap.width * overlap.height > line.frame.width * line.frame.height * 0.5
                else { return grown }
                return grown.union(line.frame)
            }
        }
        return merged(regions).map { $0.insetBy(dx: -3, dy: -3).intersection(bounds) }
            .sorted { $0.maxY > $1.maxY }
    }

    private func clusters(of frames: [CGRect], within distance: CGFloat) -> [(frame: CGRect, count: Int)] {
        // Some vector maps hold tens of thousands of strokes; a coarse grid is plenty to find
        // where they are.
        var cells: [CGRect: (CGRect, Int)] = [:]
        for frame in frames {
            let key = CGRect(
                x: (frame.minX / 12).rounded(), y: (frame.minY / 12).rounded(),
                width: (frame.width / 12).rounded(), height: (frame.height / 12).rounded()
            )
            let existing = cells[key] ?? (frame, 0)
            cells[key] = (existing.0.union(frame), existing.1 + 1)
        }
        var groups = cells.values.map { (frame: $0.0, count: $0.1) }
        var changed = true
        while changed {
            changed = false
            var next: [(frame: CGRect, count: Int)] = []
            for group in groups {
                if let index = next.firstIndex(where: {
                    $0.frame.insetBy(dx: -distance, dy: -distance).intersects(group.frame)
                }) {
                    next[index] = (next[index].frame.union(group.frame), next[index].count + group.count)
                    changed = true
                } else {
                    next.append(group)
                }
            }
            groups = next
        }
        return groups
    }

    private func merged(_ regions: [CGRect]) -> [CGRect] {
        clusters(of: regions, within: 2).map(\.frame)
    }

    /// Three or more rows in a row, each split into cells by wide gaps.
    /// The usual printed table: three or more rules sharing both ends, with cells between them.
    private func ruledTableRegions(_ rules: [CGRect], lines: [PageLine], bounds: CGRect) -> [CGRect] {
        var groups: [[CGRect]] = []
        for rule in rules.sorted(by: { $0.midY > $1.midY }) {
            let match = groups.firstIndex { group in
                abs(group[0].minX - rule.minX) < 3 && abs(group[0].maxX - rule.maxX) < 3
                    && group[group.count - 1].midY - rule.midY < bounds.height * 0.3
            }
            if let match { groups[match].append(rule) } else { groups.append([rule]) }
        }
        return groups.filter { $0.count >= 3 }.map { $0.reduce(.null) { $0.union($1) } }.filter { region in
            let inside = lines.filter { region.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            // Prose packs a line; a table leaves gaps between its cells.
            let looseness = Dictionary(grouping: inside) { ($0.frame.midY / 4).rounded() }.values.map { row in
                let width = row.map(\.frame.maxX).max()! - row.map(\.frame.minX).min()!
                return width / CGFloat(row.reduce(0) { $0 + $1.text.count }) / row[0].fontSize
            }
            return DocumentLayout.median(looseness) > 0.58
        }
    }

    private func tableRegions(_ lines: [PageLine], bounds: CGRect) -> [CGRect] {
        guard DocumentLayout.columns(of: lines, in: bounds).count == 1 else { return [] }
        var rows: [(frame: CGRect, cells: Int)] = []
        for line in lines.sorted(by: { $0.frame.midY > $1.frame.midY }) {
            if let last = rows.last, abs(last.frame.midY - line.frame.midY) < line.frame.height * 0.5 {
                rows[rows.count - 1] = (last.frame.union(line.frame), last.cells + 1)
            } else {
                rows.append((line.frame, 1))
            }
        }

        var regions: [CGRect] = []
        var run: [(frame: CGRect, cells: Int)] = []
        func close() {
            if run.count >= 3 { regions.append(run.map(\.frame).reduce(.null) { $0.union($1) }) }
            run = []
        }
        for row in rows {
            let isClose = run.last.map { $0.frame.minY - row.frame.maxY < row.frame.height * 1.5 } ?? true
            if row.cells >= 2 {
                if !isClose { close() }
                run.append(row)
            } else {
                close()
            }
        }
        close()
        return regions
    }

    /// Displayed equations: rows set mostly in a maths font.
    private func equationRegions(
        _ lines: [PageLine], runs: [PDFContentScanner.FontRun], bounds: CGRect
    ) -> [CGRect] {
        guard runs.contains(where: \.isMath) else { return [] }
        let margin = ColumnMetrics(lines).left
        return lines.compactMap { line in
            // A displayed equation is set in from the margin; at the margin it is a sentence.
            guard line.frame.minX - margin > line.fontSize * 1.5 else { return nil }
            let inside = runs.filter { line.frame.insetBy(dx: -1, dy: -1).contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            let total = inside.reduce(0) { $0 + $1.glyphCount }
            let math = inside.filter(\.isMath).reduce(0) { $0 + $1.glyphCount }
            let words = line.text.split(whereSeparator: { !$0.isLetter }).count { $0.count >= 4 }
            guard total > 2, math * 10 >= total * 3, words <= 2 else { return nil }
            return line.frame.insetBy(dx: -2, dy: -4)
        }
    }

    // MARK: - Scans

    private func readByOCR(_ page: PDFPage, _ content: PageContent, hasDrawing: Bool) throws -> PageContent {
        guard hasDrawing else { return content }
        guard let image = render(page, longestSide: 2400) else { return content }
        let upright = CGSize(width: image.width, height: image.height)

        let observations = try recognizeText(in: image)

        // Work in the upright picture's own space so a rotated page needs no special case.
        var content = content
        content.isScan = true
        content.bounds = CGRect(origin: .zero, size: upright)
        var confidence: Float = 0
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let frame = VNImageRectForNormalizedRect(observation.boundingBox, image.width, image.height)
            guard !(candidate.string.count > 3 && frame.height > frame.width * 2) else { continue }
            confidence += candidate.confidence
            content.lines.append(PageLine(
                spans: [TextSpan(text: candidate.string)], frame: frame, fontSize: frame.height * 0.8
            ))
        }

        let ink = InkMap(image)
        guard ink.coverage > 0.002 else { return PageContent(index: content.index, bounds: content.bounds) }

        let characters = content.lines.reduce(0) { $0 + $1.text.count }
        let isReadable = !content.lines.isEmpty && confidence / Float(content.lines.count) >= 0.4
        let pictures = ink.pictures(excluding: content.lines.map(\.frame))
        let pictureArea = pictures.reduce(0) { $0 + $1.width * $1.height }
        if !isReadable || characters < 12 || (characters < 160 && pictureArea > upright.width * upright.height * 0.35) {
            return try wholePagePicture(page, content)
        }

        content.lines.sort { $0.frame.midY > $1.frame.midY }
        for region in pictures {
            // Row 0 of a bitmap is its top edge; page space counts up from the bottom.
            let crop = CGRect(x: region.minX, y: upright.height - region.maxY, width: region.width, height: region.height)
            guard let cropped = image.cropping(to: crop.integral) else { continue }
            content.lines.removeAll { region.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            let name = "p\(content.index + 1)-\(content.figures.count + 1).jpg"
            try write(cropped, name: name, type: .jpeg)
            content.figures.append(PageFigure(frame: region, fileName: name))
        }
        return content
    }

    private func recognizeText(in image: CGImage) throws -> [VNRecognizedTextObservation] {
        func request() -> VNRecognizeTextRequest {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            return request
        }

        let first = request()
        do {
            try VNImageRequestHandler(cgImage: image).perform([first])
            return first.results ?? []
        } catch {
            // The Neural Engine can be unavailable or busy; the same model runs on the CPU.
            let second = request()
            for (stage, devices) in try second.supportedComputeStageDevices {
                if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) {
                    second.setComputeDevice(cpu, for: stage)
                }
            }
            try VNImageRequestHandler(cgImage: image).perform([second])
            return second.results ?? []
        }
    }

    // MARK: - Pictures

    private func wholePagePicture(_ page: PDFPage, _ content: PageContent) throws -> PageContent {
        var content = content
        guard let image = render(page, longestSide: 1800) else { return content }
        let name = "p\(content.index + 1).jpg"
        try write(image, name: name, type: .jpeg)
        content.lines = []
        content.figures = [PageFigure(frame: content.bounds, fileName: name, altText: "Page \(content.index + 1)")]
        content.isWholePagePicture = true
        return content
    }

    private func picture(
        of region: CGRect, on page: PDFPage, index: Int, number: Int, altText: String
    ) throws -> PageFigure {
        let bounds = page.bounds(for: .cropBox)
        let scale = min(3, 1800 / max(region.width, region.height))
        let name = "p\(index + 1)-\(number + 1).png"
        let image = draw(size: CGSize(width: region.width * scale, height: region.height * scale)) { context in
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: bounds.minX - region.minX, y: bounds.minY - region.minY)
            page.draw(with: .cropBox, to: context)
        }
        if let image { try write(image, name: name, type: .png) }
        return PageFigure(frame: region, fileName: name, altText: altText)
    }

    func render(_ page: PDFPage, longestSide: CGFloat) -> CGImage? {
        var size = page.bounds(for: .cropBox).size
        if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = longestSide / max(size.width, size.height)
        return draw(size: CGSize(width: size.width * scale, height: size.height * scale)) { context in
            context.scaleBy(x: scale, y: scale)
            page.draw(with: .cropBox, to: context)
        }
    }

    private func draw(size: CGSize, _ body: (CGContext) -> Void) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: max(1, Int(size.width)), height: max(1, Int(size.height)),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        body(context)
        return context.makeImage()
    }

    func write(_ image: CGImage, name: String, type: UTType) throws {
        let url = imageDirectory.appending(component: name)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// A coarse map of where a scanned page has ink, used to find illustrations OCR skips.
private nonisolated struct InkMap {
    private static let columns = 64
    private let rows: Int
    private let size: CGSize
    /// Fraction of dark pixels per cell, bottom row first to match page space.
    private var cells: [[CGFloat]]

    var coverage: CGFloat {
        cells.joined().reduce(0, +) / CGFloat(max(1, rows * Self.columns))
    }

    init(_ image: CGImage) {
        size = CGSize(width: image.width, height: image.height)
        let samples = 8
        let width = Self.columns * samples
        rows = max(1, Int((CGFloat(Self.columns) * size.height / size.width).rounded()))
        let height = rows * samples
        var pixels = [UInt8](repeating: 255, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
            context?.interpolationQuality = .medium
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        // Old paper is not white, so "dark" is relative to the page's own background.
        let paper = pixels.sorted()[pixels.count * 3 / 4]
        let threshold = UInt8(Double(paper) * 0.72)
        cells = Array(repeating: Array(repeating: 0, count: Self.columns), count: rows)
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] < threshold {
                cells[rows - 1 - y / samples][x / samples] += 1 / CGFloat(samples * samples)
            }
        }
    }

    func pictures(excluding text: [CGRect]) -> [CGRect] {
        let cell = CGSize(width: size.width / CGFloat(Self.columns), height: size.height / CGFloat(rows))
        func frame(_ row: Int, _ column: Int) -> CGRect {
            CGRect(x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height, width: cell.width, height: cell.height)
        }

        var isInk = cells.map { $0.map { $0 > 0.08 } }
        for row in 0..<rows {
            for column in 0..<Self.columns where isInk[row][column] {
                // The outer edge of a scan is usually binding shadow.
                let isEdge = row == 0 || column == 0 || row == rows - 1 || column == Self.columns - 1
                let cellFrame = frame(row, column)
                if isEdge || text.contains(where: { $0.insetBy(dx: -4, dy: -4).intersects(cellFrame) }) {
                    isInk[row][column] = false
                }
            }
        }

        var regions: [CGRect] = []
        for row in 0..<rows {
            for column in 0..<Self.columns where isInk[row][column] {
                var region = CGRect.null
                var count = 0
                var queue = [(row, column)]
                isInk[row][column] = false
                while let (r, c) = queue.popLast() {
                    region = region.union(frame(r, c))
                    count += 1
                    for (nr, nc) in [(r + 1, c), (r - 1, c), (r, c + 1), (r, c - 1), (r + 2, c), (r - 2, c), (r, c + 2), (r, c - 2)]
                    where nr >= 0 && nr < rows && nc >= 0 && nc < Self.columns && isInk[nr][nc] {
                        isInk[nr][nc] = false
                        queue.append((nr, nc))
                    }
                }
                let isLarge = region.width > size.width * 0.18 && region.height > size.height * 0.08
                if isLarge, count > 20 { regions.append(region) }
            }
        }
        return regions
    }
}
