//
//  PDFContentScanner.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import CoreGraphics
import Foundation

/// Walks a page's drawing commands for the things PDFKit does not report: which font each run
/// of text really uses, and where pictures and drawings sit.
///
/// PDFKit substitutes Helvetica for most embedded fonts, so bold and italic are lost by the time
/// they reach an attributed string. The page's own font names still carry them.
nonisolated final class PDFContentScanner {
    struct FontRun {
        var frame: CGRect
        var isBold: Bool
        var isItalic: Bool
        var isMath: Bool
        var glyphCount: Int
    }

    private(set) var runs: [FontRun] = []
    private(set) var imageFrames: [CGRect] = []
    private(set) var pathFrames: [CGRect] = []

    static func scan(_ page: CGPDFPage) -> PDFContentScanner {
        let scanner = PDFContentScanner()
        scanner.run(CGPDFContentStreamCreateWithPage(page))
        return scanner
    }

    // MARK: - State

    private struct Font {
        var isBold = false
        var isItalic = false
        var isMath = false
        var isComposite = false
        var widths: [Int: CGFloat] = [:]
        var defaultWidth: CGFloat = 500
    }

    private struct GraphicsState {
        var ctm = CGAffineTransform.identity
        var font = Font()
        var fontSize: CGFloat = 0
        var leading: CGFloat = 0
        var charSpacing: CGFloat = 0
        var wordSpacing: CGFloat = 0
        var horizontalScale: CGFloat = 1
    }

    private var state = GraphicsState()
    private var stack: [GraphicsState] = []
    private var textMatrix = CGAffineTransform.identity
    private var lineMatrix = CGAffineTransform.identity
    private var path = CGRect.null
    private var streams: [CGPDFContentStreamRef] = []
    private var fontCache: [CGPDFDictionaryRef: Font] = [:]

    // MARK: - Scanning

    private func run(_ stream: CGPDFContentStreamRef) {
        // Forms can nest, and a malformed file can nest one inside itself.
        guard streams.count < 8 else { return }
        streams.append(stream)
        let scanner = CGPDFScannerCreate(stream, Self.table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)
        streams.removeLast()
    }

    private static func from(_ info: UnsafeMutableRawPointer?) -> PDFContentScanner {
        Unmanaged<PDFContentScanner>.fromOpaque(info!).takeUnretainedValue()
    }

    private nonisolated(unsafe) static let table: CGPDFOperatorTableRef = {
        let table = CGPDFOperatorTableCreate()!
        func on(_ name: String, _ callback: @escaping CGPDFOperatorCallback) {
            CGPDFOperatorTableSetCallback(table, name, callback)
        }

        // Graphics state
        on("q") { _, info in let s = from(info); s.stack.append(s.state) }
        on("Q") { _, info in let s = from(info); if let last = s.stack.popLast() { s.state = last } }
        on("cm") { scanner, info in
            let s = from(info)
            if let matrix = popMatrix(scanner) { s.state.ctm = matrix.concatenating(s.state.ctm) }
        }
        on("Do") { scanner, info in from(info).drawObject(scanner) }
        on("EI") { _, info in let s = from(info); s.addImage(CGRect(x: 0, y: 0, width: 1, height: 1)) }

        // Paths
        on("re") { scanner, info in
            guard let v = popNumbers(scanner, 4) else { return }
            from(info).extendPath(CGRect(x: v[0], y: v[1], width: v[2], height: v[3]).standardized)
        }
        for name in ["m", "l"] {
            on(name) { scanner, info in
                guard let v = popNumbers(scanner, 2) else { return }
                from(info).extendPath(CGRect(x: v[0], y: v[1], width: 0, height: 0))
            }
        }
        on("c") { scanner, info in
            guard let v = popNumbers(scanner, 6) else { return }
            from(info).extendPath(CGRect(x: v[4], y: v[5], width: 0, height: 0))
        }
        for name in ["v", "y"] {
            on(name) { scanner, info in
                guard let v = popNumbers(scanner, 4) else { return }
                from(info).extendPath(CGRect(x: v[2], y: v[3], width: 0, height: 0))
            }
        }
        for name in ["S", "s", "f", "F", "f*", "B", "B*", "b", "b*"] {
            on(name) { _, info in from(info).paintPath() }
        }
        on("n") { _, info in from(info).path = .null }

        // Text
        on("BT") { _, info in let s = from(info); s.textMatrix = .identity; s.lineMatrix = .identity }
        on("Tf") { scanner, info in from(info).setFont(scanner) }
        on("TL") { scanner, info in if let v = popNumbers(scanner, 1) { from(info).state.leading = v[0] } }
        on("Tc") { scanner, info in if let v = popNumbers(scanner, 1) { from(info).state.charSpacing = v[0] } }
        on("Tw") { scanner, info in if let v = popNumbers(scanner, 1) { from(info).state.wordSpacing = v[0] } }
        on("Tz") { scanner, info in if let v = popNumbers(scanner, 1) { from(info).state.horizontalScale = v[0] / 100 } }
        on("Td") { scanner, info in if let v = popNumbers(scanner, 2) { from(info).moveLine(v[0], v[1]) } }
        on("TD") { scanner, info in
            guard let v = popNumbers(scanner, 2) else { return }
            let s = from(info)
            s.state.leading = -v[1]
            s.moveLine(v[0], v[1])
        }
        on("Tm") { scanner, info in
            let s = from(info)
            if let matrix = popMatrix(scanner) { s.textMatrix = matrix; s.lineMatrix = matrix }
        }
        on("T*") { _, info in let s = from(info); s.moveLine(0, -s.state.leading) }
        on("Tj") { scanner, info in from(info).showString(scanner) }
        on("'") { scanner, info in
            let s = from(info)
            s.moveLine(0, -s.state.leading)
            s.showString(scanner)
        }
        on("\"") { scanner, info in
            let s = from(info)
            var string: CGPDFStringRef?
            guard CGPDFScannerPopString(scanner, &string), let string,
                  let v = popNumbers(scanner, 2) else { return }
            s.state.wordSpacing = v[0]
            s.state.charSpacing = v[1]
            s.moveLine(0, -s.state.leading)
            s.show([(string, 0)])
        }
        on("TJ") { scanner, info in from(info).showArray(scanner) }
        return table
    }()

    private static func popNumbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
        var values = [CGFloat](repeating: 0, count: count)
        for index in stride(from: count - 1, through: 0, by: -1) {
            guard CGPDFScannerPopNumber(scanner, &values[index]) else { return nil }
        }
        return values
    }

    private static func popMatrix(_ scanner: CGPDFScannerRef) -> CGAffineTransform? {
        popNumbers(scanner, 6).map {
            CGAffineTransform(a: $0[0], b: $0[1], c: $0[2], d: $0[3], tx: $0[4], ty: $0[5])
        }
    }

    // MARK: - Pictures and drawings

    private func addImage(_ unit: CGRect) {
        imageFrames.append(unit.applying(state.ctm))
    }

    private func extendPath(_ rect: CGRect) {
        path = path.union(rect.applying(state.ctm))
    }

    private func paintPath() {
        if !path.isNull { pathFrames.append(path) }
        path = .null
    }

    private func drawObject(_ scanner: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &name), let name, let parent = streams.last,
              let object = CGPDFContentStreamGetResource(parent, "XObject", name)
        else { return }
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
              let dictionary = CGPDFStreamGetDictionary(stream)
        else { return }

        var subtype: UnsafePointer<CChar>?
        CGPDFDictionaryGetName(dictionary, "Subtype", &subtype)
        switch subtype.map({ String(cString: $0) }) {
        case "Image":
            addImage(CGRect(x: 0, y: 0, width: 1, height: 1))
        case "Form":
            let saved = state
            let savedStack = stack
            if let matrix = Self.matrix(in: dictionary) {
                state.ctm = matrix.concatenating(state.ctm)
            }
            var resources: CGPDFDictionaryRef?
            CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
            // With no resources of its own, a form uses the page's; the parent stream covers that.
            run(CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, parent))
            state = saved
            stack = savedStack
        default:
            break
        }
    }

    private static func matrix(in dictionary: CGPDFDictionaryRef) -> CGAffineTransform? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Matrix", &array), let array,
              CGPDFArrayGetCount(array) == 6 else { return nil }
        var v = [CGFloat](repeating: 0, count: 6)
        for index in 0..<6 { CGPDFArrayGetNumber(array, index, &v[index]) }
        return CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
    }

    // MARK: - Text

    private func moveLine(_ x: CGFloat, _ y: CGFloat) {
        lineMatrix = CGAffineTransform(translationX: x, y: y).concatenating(lineMatrix)
        textMatrix = lineMatrix
    }

    private func showString(_ scanner: CGPDFScannerRef) {
        var string: CGPDFStringRef?
        guard CGPDFScannerPopString(scanner, &string), let string else { return }
        show([(string, 0)])
    }

    private func showArray(_ scanner: CGPDFScannerRef) {
        var array: CGPDFArrayRef?
        guard CGPDFScannerPopArray(scanner, &array), let array else { return }
        var pieces: [(CGPDFStringRef?, CGFloat)] = []
        for index in 0..<CGPDFArrayGetCount(array) {
            var string: CGPDFStringRef?
            var kern: CGFloat = 0
            if CGPDFArrayGetString(array, index, &string) {
                pieces.append((string, 0))
            } else if CGPDFArrayGetNumber(array, index, &kern) {
                pieces.append((nil, kern))
            }
        }
        show(pieces)
    }

    private func show(_ pieces: [(CGPDFStringRef?, CGFloat)]) {
        let font = state.font
        var advance: CGFloat = 0
        var glyphs = 0
        for (string, kern) in pieces {
            advance -= kern / 1000 * state.fontSize
            guard let string, let bytes = CGPDFStringGetBytePtr(string) else { continue }
            let length = CGPDFStringGetLength(string)
            var index = 0
            while index < length {
                var code = Int(bytes[index])
                if font.isComposite, index + 1 < length {
                    code = code << 8 | Int(bytes[index + 1])
                }
                index += font.isComposite ? 2 : 1
                advance += (font.widths[code] ?? font.defaultWidth) / 1000 * state.fontSize + state.charSpacing
                if !font.isComposite, code == 32 { advance += state.wordSpacing }
                glyphs += 1
            }
        }
        advance *= state.horizontalScale

        if glyphs > 0 {
            let box = CGRect(x: 0, y: -0.2 * state.fontSize, width: advance, height: state.fontSize)
            runs.append(FontRun(
                frame: box.applying(textMatrix.concatenating(state.ctm)).standardized,
                isBold: font.isBold, isItalic: font.isItalic, isMath: font.isMath, glyphCount: glyphs
            ))
        }
        textMatrix = CGAffineTransform(translationX: advance, y: 0).concatenating(textMatrix)
    }

    private func setFont(_ scanner: CGPDFScannerRef) {
        var size: CGFloat = 0
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopNumber(scanner, &size), CGPDFScannerPopName(scanner, &name), let name,
              let parent = streams.last else { return }
        state.fontSize = size
        state.font = Font()

        var dictionary: CGPDFDictionaryRef?
        guard let object = CGPDFContentStreamGetResource(parent, "Font", name),
              CGPDFObjectGetValue(object, .dictionary, &dictionary), let dictionary else { return }
        if let cached = fontCache[dictionary] {
            state.font = cached
        } else {
            state.font = Self.font(from: dictionary)
            fontCache[dictionary] = state.font
        }
    }

    private static func font(from dictionary: CGPDFDictionaryRef) -> Font {
        var font = Font()
        var baseName: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(dictionary, "BaseFont", &baseName), let baseName {
            let style = FontStyle(postScriptName: String(cString: baseName))
            font.isBold = style.isBold
            font.isItalic = style.isItalic
            font.isMath = style.isMath
        }

        var array: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dictionary, "DescendantFonts", &array), let array {
            font.isComposite = true
            font.defaultWidth = 1000
            var descendant: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(array, 0, &descendant), let descendant else { return font }
            CGPDFDictionaryGetNumber(descendant, "DW", &font.defaultWidth)
            var widths: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(descendant, "W", &widths), let widths {
                font.widths = compositeWidths(widths)
            }
        } else if CGPDFDictionaryGetArray(dictionary, "Widths", &array), let array {
            var first: CGPDFInteger = 0
            CGPDFDictionaryGetInteger(dictionary, "FirstChar", &first)
            for index in 0..<CGPDFArrayGetCount(array) {
                var width: CGFloat = 0
                if CGPDFArrayGetNumber(array, index, &width) { font.widths[Int(first) + index] = width }
            }
        }
        return font
    }

    /// `[first [w w w] first last w …]`
    private static func compositeWidths(_ array: CGPDFArrayRef) -> [Int: CGFloat] {
        var widths: [Int: CGFloat] = [:]
        let count = CGPDFArrayGetCount(array)
        var index = 0
        while index + 1 < count {
            var first: CGPDFInteger = 0
            guard CGPDFArrayGetInteger(array, index, &first) else { break }
            var list: CGPDFArrayRef?
            if CGPDFArrayGetArray(array, index + 1, &list), let list {
                for offset in 0..<CGPDFArrayGetCount(list) {
                    var width: CGFloat = 0
                    if CGPDFArrayGetNumber(list, offset, &width) { widths[Int(first) + offset] = width }
                }
                index += 2
            } else {
                var last: CGPDFInteger = 0
                var width: CGFloat = 0
                guard index + 2 < count, CGPDFArrayGetInteger(array, index + 1, &last),
                      CGPDFArrayGetNumber(array, index + 2, &width),
                      last >= first, last - first <= 0xFFFF else { break }
                for code in Int(first)...Int(last) { widths[code] = width }
                index += 3
            }
        }
        return widths
    }
}

/// Reads bold, italic and maths out of a font's PostScript name, e.g. `ABCDEF+Garamond-BoldItalic`.
nonisolated struct FontStyle: Equatable {
    var isBold: Bool
    var isItalic: Bool
    var isMath: Bool

    init(postScriptName: String) {
        let name = (postScriptName.split(separator: "+").last.map(String.init) ?? postScriptName).lowercased()
        // TeX's fonts abbreviate: CMBX is bold, CMTI and CMSL are italic, CMMI/CMSY/CMEX are maths.
        isMath = ["cmmi", "cmsy", "cmex", "msam", "msbm", "math", "mtextra", "mtsy", "symbolmt"].contains { name.contains($0) }
            || name == "symbol"
        isBold = ["bold", "black", "heavy", "demi", "cmbx", "-medi"].contains { name.contains($0) }
        isItalic = !isMath && ["italic", "oblique", "cmti", "cmsl", "slanted", "-ital", "-it"].contains { name.contains($0) }
    }
}
