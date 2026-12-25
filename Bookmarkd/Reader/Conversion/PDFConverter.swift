//
//  PDFConverter.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Foundation
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers

/// Turns a PDF into an EPUB whose text can be resized and reflowed.
///
/// All or nothing: work happens in a scratch folder and the result only appears at its
/// destination once it is finished, so a half-converted book can never be opened.
nonisolated enum PDFConverter {
    enum Failure: Error, Equatable {
        case unreadable
        /// Slides, comics, sheet music: there is too little text for a text version to help.
        case mostlyPictures
    }

    @concurrent
    static func convert(
        _ source: URL,
        title: String,
        authors: [String],
        to destination: URL,
        progress: @Sendable (Double) async -> Void
    ) async throws {
        guard let document = PDFDocument(url: source), !document.isLocked, document.pageCount > 0 else {
            throw Failure.unreadable
        }
        let scratch = FileManager.default.temporaryDirectory.appending(component: "convert-\(UUID().uuidString)")
        let images = scratch.appending(component: "images")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let reader = PDFPageReader(imageDirectory: images)
        var pages: [PageContent] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            // Each page can render a large bitmap; without a pool a long scan runs out of memory.
            let page = try autoreleasepool {
                try document.page(at: index).map { try reader.read($0, index: index) }
            }
            guard let page else { throw Failure.unreadable }
            pages.append(page)
            // The last few percent are for writing the file.
            await progress(Double(index + 1) / Double(document.pageCount) * 0.95)
        }

        // The cover is always a picture, so it says nothing about the rest of the book.
        let body = pages.dropFirst(pages.count > 1 ? 1 : 0).filter { !$0.lines.isEmpty || !$0.figures.isEmpty }
        let pictures = body.count(where: \.isWholePagePicture)
        guard !body.isEmpty, pictures * 2 <= body.count else { throw Failure.mostlyPictures }

        let cover = try autoreleasepool { () -> String? in
            guard let first = document.page(at: 0), let image = reader.render(first, longestSide: 1600) else { return nil }
            try reader.write(image, name: "cover.jpg", type: .jpeg)
            return "cover.jpg"
        }
        let writer = EPUBWriter(
            identifier: "urn:uuid:\(UUID().uuidString)",
            title: title,
            authors: authors,
            language: language(of: pages),
            chapters: DocumentLayout.chapters(from: pages, outline: outline(of: document)),
            imageDirectory: images,
            coverImageName: cover,
            modified: .now
        )
        let finished = scratch.appending(component: "book.epub")
        try await writer.write(to: finished)
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: finished, to: destination)
        await progress(1)
    }

    private static func language(of pages: [PageContent]) -> String {
        let recognizer = NLLanguageRecognizer()
        // From the middle of the book: front matter is often in several languages.
        let middle = pages[(pages.count / 3)...].prefix(12)
        recognizer.processString(middle.flatMap(\.lines).map(\.text).joined(separator: " "))
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return "en" }
        return language.rawValue
    }

    static func outline(of document: PDFDocument) -> [OutlineEntry] {
        func entry(_ node: PDFOutline) -> OutlineEntry? {
            let destination = node.destination ?? (node.action as? PDFActionGoTo)?.destination
            let title = (node.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let page = destination?.page, !title.isEmpty else { return nil }
            let index = document.index(for: page)
            return index == NSNotFound ? nil : OutlineEntry(title: title, pageIndex: index)
        }
        func children(_ node: PDFOutline) -> [PDFOutline] {
            (0..<node.numberOfChildren).compactMap { node.child(at: $0) }
        }

        guard var root = document.outlineRoot else { return [] }
        // Many files wrap the whole outline in one entry named after the book.
        while root.numberOfChildren == 1, let only = root.child(at: 0), only.numberOfChildren > 0 { root = only }

        let top = children(root)
        let nested = top.flatMap { [$0] + children($0) }
        // Go one level down for parts that hold chapters, but not for chapters that hold sections.
        let nodes = document.pageCount / max(nested.count, 1) >= 6 ? nested : top
        return nodes.compactMap(entry)
    }
}
