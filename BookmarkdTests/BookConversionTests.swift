//
//  BookConversionTests.swift
//  BookmarkdTests
//

import Foundation
import PDFKit
import ReadiumShared
import Testing
import UIKit

@testable import Bookmarkd

/// Real files through the real importer and converter, checked by opening the result with the
/// same engine the reader uses.
@Suite("Book files", .serialized)
struct BookConversionTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(component: "tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private static let sentences = [
        "The harbour was quiet that morning, and the boats sat low in the water as though they had been loaded in the night.",
        "Nobody came to ask about them, and by noon the fog had taken the far end of the pier.",
        "She counted the bells and wrote the number down, because someone would want to know it later.",
    ]

    private enum PageStyle { case text, scan, picture }

    /// A three-page PDF: one chapter per page.
    private func makePDF(_ style: PageStyle, options: [String: Any] = [:]) throws -> URL {
        let size = CGSize(width: 420, height: 595)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Harbour Bells", kCGPDFContextAuthor as String: "Ida Marsh"]
            .merging(options) { $1 }

        func draw(_ index: Int) {
            if style == .picture {
                for step in 0..<12 {
                    UIColor(hue: CGFloat(step) / 12, saturation: 0.7, brightness: 0.8, alpha: 1).setFill()
                    UIBezierPath(ovalIn: CGRect(x: 20 + step * 25, y: 40 + step * 35, width: 110, height: 110)).fill()
                }
                return
            }
            ("Chapter \(index + 1)" as NSString).draw(
                at: CGPoint(x: 50, y: 60), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 24)]
            )
            (Self.sentences[index] as NSString).draw(
                in: CGRect(x: 50, y: 120, width: 320, height: 300),
                withAttributes: [.font: UIFont(name: "Georgia", size: 14)!]
            )
        }

        let url = folder.appending(component: "\(UUID().uuidString).pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size), format: format).writePDF(to: url) { context in
            for index in Self.sentences.indices {
                context.beginPage()
                guard style != .text else { draw(index); continue }
                let image = UIGraphicsImageRenderer(size: size).image { image in
                    UIColor.white.setFill()
                    image.fill(CGRect(origin: .zero, size: size))
                    draw(index)
                }
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        return url
    }

    private func text(of chapter: Int, in epub: URL) async throws -> String {
        let publication = try await BookOpener.open(epub)
        defer { publication.close() }
        let resource = try #require(publication.get(publication.readingOrder[chapter]))
        let html = try await resource.readAsString().get()
        return html.replacing(/<[^>]+>/, with: "")
    }

    @Test("a PDF becomes an EPUB with its chapters, text, title and page numbers")
    func convertsText() async throws {
        let destination = folder.appending(component: "book.epub")
        try await PDFConverter.convert(
            makePDF(.text), title: "Harbour & Bells", authors: ["Ida Marsh"], to: destination, progress: { _ in }
        )

        let publication = try await BookOpener.open(destination)
        defer { publication.close() }
        #expect(publication.metadata.title == "Harbour & Bells")
        #expect(publication.metadata.authors.map(\.name) == ["Ida Marsh"])
        #expect(try await publication.tableOfContents().get().map(\.title) == ["Chapter 1", "Chapter 2", "Chapter 3"])
        #expect(publication.pageList.map(\.title) == ["1", "2", "3"])
        for index in Self.sentences.indices {
            #expect(try await text(of: index, in: destination).contains(Self.sentences[index]))
        }
    }

    @Test("a scanned PDF, which has no text at all, is read from its pictures")
    func convertsScan() async throws {
        let destination = folder.appending(component: "scan.epub")
        try await PDFConverter.convert(
            makePDF(.scan), title: "Scan", authors: [], to: destination, progress: { _ in }
        )

        let publication = try await BookOpener.open(destination)
        publication.close()
        var everything = ""
        for index in publication.readingOrder.indices { everything += try await text(of: index, in: destination) }
        for sentence in Self.sentences { #expect(everything.contains(sentence)) }
    }

    @Test("a PDF of pictures is refused and leaves nothing behind")
    func refusesPictures() async throws {
        let destination = folder.appending(component: "pictures.epub")
        await #expect(throws: PDFConverter.Failure.mostlyPictures) {
            try await PDFConverter.convert(
                makePDF(.picture), title: "Pictures", authors: [], to: destination, progress: { _ in }
            )
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("importing keeps a copy, reads the details, and deleting removes every trace")
    func importsAndDeletes() async throws {
        let imported = try await BookImporter.importFile(at: makePDF(.text))
        #expect(imported.title == "Harbour Bells")
        #expect(imported.authors == ["Ida Marsh"])
        #expect(imported.pageCount == 3)
        #expect(imported.file.conversion == .pending)

        let book = Book(imported: imported)
        let cover = try #require(book.displayCoverURL)
        #expect(FileManager.default.fileExists(atPath: BookStorage.url(for: imported.file.fileName).path))
        #expect(FileManager.default.fileExists(atPath: cover.path))

        await BookFileClient.liveValue.delete(file: imported.file)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: BookStorage.directory.path)
            .filter { $0.hasPrefix(imported.file.contentHash) }
        #expect(leftovers.isEmpty)
    }

    @Test("a converted book can itself be imported as an EPUB")
    func importsEPUB() async throws {
        let epub = folder.appending(component: "book.epub")
        try await PDFConverter.convert(
            makePDF(.text), title: "Harbour Bells", authors: ["Ida Marsh"], to: epub, progress: { _ in }
        )
        let imported = try await BookImporter.importFile(at: epub)
        #expect(imported.title == "Harbour Bells")
        #expect(imported.file.format == .epub)
        #expect(imported.file.conversion == nil)
        #expect(imported.coverURL != nil)
        await BookFileClient.liveValue.delete(file: imported.file)
    }

    @Test("a locked PDF and a file that is not a book are refused with the reason")
    func refusesBadFiles() async throws {
        let locked = try makePDF(.text, options: [
            kCGPDFContextUserPassword as String: "secret", kCGPDFContextOwnerPassword as String: "owner",
        ])
        await #expect(throws: BookImportFailure.passwordProtected) { try await BookImporter.importFile(at: locked) }

        let junk = folder.appending(component: "junk.pdf")
        try Data("not a book".utf8).write(to: junk)
        await #expect(throws: BookImportFailure.unreadable) { try await BookImporter.importFile(at: junk) }

        let fakeZip = folder.appending(component: "junk.epub")
        try Data("PK not really".utf8).write(to: fakeZip)
        await #expect(throws: BookImportFailure.unreadable) { try await BookImporter.importFile(at: fakeZip) }
    }

    @Test("a title left behind by the exporting program is not used", arguments: [
        ("Microsoft Word - final_v3.docx", nil), ("untitled", nil), ("thesis.dvi", nil), ("  ", nil),
        ("Emma", "Emma"), ("Untitled: A Life", "Untitled: A Life"),
    ] as [(String, String?)])
    func leftoverTitles(metadata: String, expected: String?) {
        #expect(BookImporter.pdfTitle(metadata) == expected)
    }
}
