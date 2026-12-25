//
//  EPUBWriter.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Foundation
import ReadiumZIPFoundation

/// Writes an EPUB 3 file, with an EPUB 2 table of contents for older readers.
nonisolated struct EPUBWriter {
    var identifier: String
    var title: String
    var authors: [String]
    /// BCP 47, e.g. `en`.
    var language: String
    var chapters: [Chapter]
    /// The folder holding every picture the chapters refer to.
    var imageDirectory: URL
    var coverImageName: String?
    var modified: Date

    func write(to url: URL) async throws {
        let archive = try await Archive(url: url, accessMode: .create)

        // The spec requires this entry first and uncompressed; it is how a reader recognises
        // the file.
        try await add("application/epub+zip", at: "mimetype", to: archive, compressed: false)
        try await add(Self.container, at: "META-INF/container.xml", to: archive)
        try await add(Self.stylesheet, at: "OEBPS/style.css", to: archive)
        try await add(package, at: "OEBPS/package.opf", to: archive)
        try await add(navigation, at: "OEBPS/nav.xhtml", to: archive)
        try await add(ncx, at: "OEBPS/toc.ncx", to: archive)
        for index in chapters.indices {
            try Task.checkCancellation()
            try await add(document(for: index), at: "OEBPS/\(Self.fileName(index))", to: archive)
        }
        for name in imageNames {
            try Task.checkCancellation()
            try await archive.addEntry(
                with: "OEBPS/images/\(name)", fileURL: imageDirectory.appending(component: name)
            )
        }
    }

    private func add(_ text: String, at path: String, to archive: Archive, compressed: Bool = true) async throws {
        let data = Data(text.utf8)
        try await archive.addEntry(
            with: path, type: .file, uncompressedSize: Int64(data.count), modificationDate: modified,
            compressionMethod: compressed ? .deflate : .none
        ) { position, size in
            data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
        }
    }

    static func fileName(_ index: Int) -> String { "chapter\(index + 1).xhtml" }

    /// Every picture used, once, in reading order.
    private var imageNames: [String] {
        var seen: Set<String> = []
        let used = chapters.flatMap(\.blocks).compactMap { block -> String? in
            if case let .figure(name, _) = block { name } else { nil }
        }
        return ([coverImageName].compactMap(\.self) + used).filter { seen.insert($0).inserted }
    }

    // MARK: - Chapters

    func document(for index: Int) -> String {
        let chapter = chapters[index]
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(Self.escape(language))" xml:lang="\(Self.escape(language))">
        <head><title>\(Self.escape(chapter.title ?? title))</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
        <body>
        \(chapter.blocks.map(Self.html).joined(separator: "\n"))
        </body>
        </html>
        """
    }

    private static func html(_ block: Block) -> String {
        switch block {
        case let .heading(level, inlines):
            "<h\(level)>\(html(inlines, inHeading: true))</h\(level)>"
        case let .paragraph(inlines):
            "<p>\(html(inlines, inHeading: false))</p>"
        case let .figure(name, altText):
            "<figure><img src=\"images/\(escape(name))\" alt=\"\(escape(altText))\"/></figure>"
        case let .page(index):
            "<div>\(pageBreak(index))</div>"
        }
    }

    private static func html(_ inlines: [Inline], inHeading: Bool) -> String {
        var result = ""
        for inline in inlines {
            switch inline {
            case let .page(index):
                result += pageBreak(index)
            case let .text(span):
                var text = escape(span.text)
                if span.isItalic { text = "<em>\(text)</em>" }
                // Headings are already bold.
                if span.isBold, !inHeading { text = "<strong>\(text)</strong>" }
                result += text
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func pageBreak(_ index: Int) -> String {
        "<span id=\"page\(index + 1)\" epub:type=\"pagebreak\" role=\"doc-pagebreak\" aria-label=\"\(index + 1)\"></span>"
    }

    static func escape(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default:
                // XML forbids most control characters outright, even escaped, and one of them
                // makes the whole chapter unreadable.
                let value = scalar.value
                if value >= 0x20 && value != 0xFFFE && value != 0xFFFF || value == 0x9 || value == 0xA {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    // MARK: - Package

    private var package: String {
        let date = modified.formatted(.iso8601.year().month().day().dateSeparator(.dash).timeZone(separator: .omitted).time(includingFractionalSeconds: false))
        let creators = authors.map { "<dc:creator>\(Self.escape($0))</dc:creator>" }.joined(separator: "\n")
        let isRightToLeft = Locale.Language(identifier: language).characterDirection == .rightToLeft
        let images = imageNames.enumerated().map { index, name in
            let properties = name == coverImageName ? " properties=\"cover-image\"" : ""
            let type = name.hasSuffix(".png") ? "image/png" : "image/jpeg"
            return "<item id=\"image\(index + 1)\" href=\"images/\(Self.escape(name))\" media-type=\"\(type)\"\(properties)/>"
        }
        let documents = chapters.indices.map {
            "<item id=\"chapter\($0 + 1)\" href=\"\(Self.fileName($0))\" media-type=\"application/xhtml+xml\"/>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="id">\(Self.escape(identifier))</dc:identifier>
        <dc:title>\(Self.escape(title))</dc:title>
        \(creators)
        <dc:language>\(Self.escape(language))</dc:language>
        <meta property="dcterms:modified">\(date)</meta>
        </metadata>
        <manifest>
        <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
        <item id="css" href="style.css" media-type="text/css"/>
        \((documents + images).joined(separator: "\n"))
        </manifest>
        <spine toc="ncx"\(isRightToLeft ? " page-progression-direction=\"rtl\"" : "")>
        \(chapters.indices.map { "<itemref idref=\"chapter\($0 + 1)\"/>" }.joined(separator: "\n"))
        </spine>
        </package>
        """
    }

    private var contents: [(title: String, href: String)] {
        let titled = chapters.enumerated().compactMap { index, chapter in
            chapter.title.map { (title: $0, href: Self.fileName(index)) }
        }
        return titled.isEmpty ? [(title, Self.fileName(0))] : titled
    }

    private var navigation: String {
        let pages = chapters.enumerated().flatMap { index, chapter in
            chapter.blocks.flatMap(\.pages).map {
                "<li><a href=\"\(Self.fileName(index))#page\($0 + 1)\">\($0 + 1)</a></li>"
            }
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>Contents</title></head>
        <body>
        <nav epub:type="toc"><h1>Contents</h1><ol>
        \(contents.map { "<li><a href=\"\($0.href)\">\(Self.escape($0.title))</a></li>" }.joined(separator: "\n"))
        </ol></nav>
        <nav epub:type="page-list" hidden="hidden"><ol>
        \(pages.joined(separator: "\n"))
        </ol></nav>
        </body>
        </html>
        """
    }

    private var ncx: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
        <head><meta name="dtb:uid" content="\(Self.escape(identifier))"/></head>
        <docTitle><text>\(Self.escape(title))</text></docTitle>
        <navMap>
        \(contents.enumerated().map { index, entry in
            "<navPoint id=\"n\(index + 1)\" playOrder=\"\(index + 1)\"><navLabel><text>\(Self.escape(entry.title))</text></navLabel><content src=\"\(entry.href)\"/></navPoint>"
        }.joined(separator: "\n"))
        </navMap>
        </ncx>
        """
    }

    private static let container = """
    <?xml version="1.0" encoding="UTF-8"?>
    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
    <rootfiles><rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles>
    </container>
    """

    private static let stylesheet = """
    p { margin: 0; text-indent: 1.3em; }
    h1 + p, h2 + p, h3 + p, figure + p, div + p { text-indent: 0; }
    h1, h2, h3 { line-height: 1.25; text-align: start; break-after: avoid; }
    h1 { font-size: 1.6em; margin: 1.6em 0 1em; }
    h2 { font-size: 1.3em; margin: 1.4em 0 0.7em; }
    h3 { font-size: 1.1em; margin: 1.2em 0 0.5em; }
    figure { margin: 1em 0; text-align: center; break-inside: avoid; }
    img { max-width: 100%; max-height: 95vh; }
    """
}
