//
//  BookFileClient.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
import CryptoKit
import DependenciesMacros
import Foundation
import PDFKit
import ReadiumShared
import UIKit

/// Brings EPUB and PDF files into the app, converts them, and deletes them.
@DependencyClient
nonisolated struct BookFileClient: Sendable {
    var importFile: @Sendable (_ url: URL) async throws -> ImportedBook
    /// Makes a PDF's text version and returns its file name.
    var convert: @Sendable (
        _ file: BookFile, _ book: Book, _ progress: @escaping @Sendable (Double) async -> Void
    ) async throws -> String
    var delete: @Sendable (_ file: BookFile) async -> Void
}

nonisolated enum BookImportFailure: Error, Equatable {
    case copyProtected
    case passwordProtected
    case unreadable

    var message: String {
        switch self {
        case .copyProtected:
            "This book is copy-protected, so only the app it came from can open it."
        case .passwordProtected:
            "This PDF needs a password. Save a copy without one, then add that."
        case .unreadable:
            "This file could not be opened as an EPUB or a PDF. It may be damaged."
        }
    }
}

nonisolated extension AlertState {
    static func importFailed(_ error: any Error) -> Self {
        AlertState {
            TextState("Couldn’t add that book")
        } message: {
            TextState((error as? BookImportFailure)?.message ?? error.localizedDescription)
        }
    }
}

nonisolated extension BookFileClient: DependencyKey {
    static let liveValue = BookFileClient(
        importFile: { try await BookImporter.importFile(at: $0) },
        convert: { file, book, progress in
            let name = "\(file.contentHash)-text.epub"
            let destination = BookStorage.url(for: name)
            let candidate = FileManager.default.temporaryDirectory.appending(component: "\(UUID().uuidString).epub")
            defer { try? FileManager.default.removeItem(at: candidate) }

            try await PDFConverter.convert(
                BookStorage.url(for: file.fileName), title: book.title, authors: book.authors,
                to: candidate, progress: progress
            )
            // Nothing is offered to the reader until the reader itself has opened it.
            let publication = try await BookOpener.open(candidate)
            let positions = try await publication.positions().get()
            publication.close()
            guard !positions.isEmpty else { throw PDFConverter.Failure.unreadable }

            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: candidate, to: destination)
            return name
        },
        delete: { file in
            let names = [
                file.fileName, file.textFileName, "\(file.contentHash)-text.epub", BookImporter.coverName(file.contentHash),
            ]
            for name in names.compactMap(\.self) {
                try? FileManager.default.removeItem(at: BookStorage.url(for: name))
            }
        }
    )
}

nonisolated extension BookFileClient: TestDependencyKey {
    /// Unimplemented by default, so a test must stub exactly what it exercises.
    static let testValue = BookFileClient()
    static let previewValue = BookFileClient(
        importFile: { _ in throw BookImportFailure.unreadable },
        convert: { _, _, _ in throw PDFConverter.Failure.unreadable },
        delete: { _ in }
    )
}

nonisolated extension DependencyValues {
    var bookFileClient: BookFileClient {
        get { self[BookFileClient.self] }
        set { self[BookFileClient.self] = newValue }
    }
}

nonisolated enum BookImporter {
    static func coverName(_ hash: String) -> String { "\(hash)-cover.jpg" }

    @concurrent
    static func importFile(at url: URL) async throws -> ImportedBook {
        let manager = FileManager.default
        try manager.createDirectory(at: BookStorage.directory, withIntermediateDirectories: true)
        let copy = manager.temporaryDirectory.appending(component: "import-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: copy) }
        try copyFile(from: url, to: copy)

        let hash = try contentHash(of: copy)
        let fallbackTitle = readableTitle(url.deletingPathExtension().lastPathComponent)
        if try isZip(copy) {
            let epub = copy.appendingPathExtension("epub")
            try manager.moveItem(at: copy, to: epub)
            defer { try? manager.removeItem(at: epub) }
            return try await importEPUB(epub, hash: hash, fallbackTitle: fallbackTitle)
        }
        return try importPDF(copy, hash: hash, fallbackTitle: fallbackTitle)
    }

    private static func importEPUB(_ url: URL, hash: String, fallbackTitle: String) async throws -> ImportedBook {
        let publication = try await BookOpener.open(url)
        defer { publication.close() }
        guard publication.conforms(to: .epub), !publication.readingOrder.isEmpty else {
            throw BookImportFailure.unreadable
        }
        let title = publication.metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cover = try? await publication.coverFitting(maxSize: CGSize(width: 800, height: 1200)).get()
        let file = BookFile(format: .epub, fileName: "\(hash).epub", contentHash: hash)
        try store(url, as: file.fileName)
        return ImportedBook(
            title: title.isEmpty ? fallbackTitle : title,
            authors: publication.metadata.authors.map(\.name),
            coverURL: saveCover(cover, hash: hash),
            pageCount: nil,
            file: file
        )
    }

    private static func importPDF(_ url: URL, hash: String, fallbackTitle: String) throws -> ImportedBook {
        guard let document = PDFDocument(url: url) else { throw BookImportFailure.unreadable }
        guard !document.isLocked else { throw BookImportFailure.passwordProtected }
        guard let first = document.page(at: 0) else { throw BookImportFailure.unreadable }

        let attributes = document.documentAttributes ?? [:]
        let author = (attributes[PDFDocumentAttribute.authorAttribute] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let file = BookFile(
            format: .pdf, fileName: "\(hash).pdf", contentHash: hash,
            conversion: document.allowsCopying ? .pending : .notAllowed
        )
        let cover = first.thumbnail(of: CGSize(width: 800, height: 1200), for: .cropBox)
        try store(url, as: file.fileName)
        return ImportedBook(
            title: pdfTitle(attributes[PDFDocumentAttribute.titleAttribute] as? String) ?? fallbackTitle,
            authors: author.isEmpty ? [] : [author],
            coverURL: saveCover(cover, hash: hash),
            pageCount: document.pageCount,
            file: file
        )
    }

    /// A PDF's own title, unless it is what the exporting program left behind.
    static func pdfTitle(_ metadata: String?) -> String? {
        let title = (metadata ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isLeftover = title.range(
            of: #"^(untitled[ _-]?\d*|microsoft \w+ - .*|document\d*|.*\.(docx?|pdf|indd|tex|dvi|qxd|rtf|pages))$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
        return title.isEmpty || isLeftover ? nil : title
    }

    static func readableTitle(_ fileName: String) -> String {
        let spaced = fileName.contains(" ") ? fileName : fileName.replacing(/[_\-]+/, with: " ")
        return spaced.replacing("_", with: " ").trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Files

    private static func copyFile(from url: URL, to destination: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }

        // Coordinated, so a file still in iCloud is downloaded first.
        var coordinationError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readable in
            do { try FileManager.default.copyItem(at: readable, to: destination) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }

        // iOS leaves files opened from other apps in the Inbox for us to clear.
        if url.deletingLastPathComponent().lastPathComponent == "Inbox" {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func store(_ url: URL, as name: String) throws {
        let destination = BookStorage.url(for: name)
        guard !FileManager.default.fileExists(atPath: destination.path) else { return }
        try FileManager.default.moveItem(at: url, to: destination)
    }

    private static func saveCover(_ image: UIImage?, hash: String) -> URL? {
        let name = coverName(hash)
        guard let data = image?.jpegData(compressionQuality: 0.85),
              (try? data.write(to: BookStorage.url(for: name), options: .atomic)) != nil
        else { return nil }
        return BookStorage.coverURL(for: name)
    }

    private static func isZip(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: 2) == Data("PK".utf8)
    }

    private static func contentHash(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
