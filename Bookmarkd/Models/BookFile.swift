//
//  BookFile.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Foundation

/// A book the user imported, and where they are in it.
///
/// Names rather than URLs: the app's container moves on every update, so a stored absolute path
/// would break.
nonisolated struct BookFile: Equatable, Codable, Sendable {
    nonisolated enum Format: String, Codable, Sendable {
        case epub, pdf
    }

    /// Where a PDF's text version has got to. Always `nil` for an EPUB.
    nonisolated enum Conversion: String, Codable, Sendable {
        case pending, done, stopped, failed
        /// Mostly pictures, so the original is the better way to read it.
        case unsuitable
        /// The PDF's owner has switched off copying its text.
        case notAllowed
    }

    var format: Format
    var fileName: String
    /// SHA-256 of the file, so importing it twice opens the book already there.
    var contentHash: String

    var conversion: Conversion?
    /// Counted before each attempt, so a PDF that crashes the converter is not retried forever.
    var conversionAttempts: Int?
    /// The EPUB made from the PDF. Set only once it is complete and has been opened.
    var textFileName: String?
    /// Reading the text version rather than the original pages.
    var prefersText: Bool?

    /// Readium locators, as JSON. One per version, because the two number things differently.
    var location: String?
    var textLocation: String?
    /// 0 to 1.
    var progress: Double?

    var showsText: Bool { textFileName != nil && prefersText == true }
}

/// What importing a file produced.
nonisolated struct ImportedBook: Equatable, Sendable {
    var title: String
    var authors: [String]
    var coverURL: URL?
    var pageCount: Int?
    var file: BookFile
}

nonisolated extension Book {
    private static let importedPrefix = "file:"

    /// True for a book that exists only as the user's own file, with no Open Library record.
    var isImported: Bool { id.hasPrefix(Self.importedPrefix) }

    init(imported: ImportedBook) {
        self.init(
            id: Self.importedPrefix + imported.file.contentHash,
            title: imported.title,
            authors: imported.authors,
            coverURL: imported.coverURL,
            pageCount: imported.pageCount
        )
    }

    /// `coverURL`, resolved to a file for covers taken from imported books.
    var displayCoverURL: URL? {
        guard let coverURL, coverURL.scheme == BookStorage.coverScheme else { return coverURL }
        return BookStorage.url(for: coverURL.lastPathComponent)
    }
}
