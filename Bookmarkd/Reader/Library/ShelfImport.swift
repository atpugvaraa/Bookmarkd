//
//  ShelfImport.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
import Foundation

nonisolated extension IdentifiedArray where Element == ShelfEntry, ID == Book.ID {
    /// Puts an imported book on the shelf and returns its entry.
    ///
    /// The same file twice is the same book. A book already on the shelf gains the file only
    /// when both its title and author agree; otherwise the import stands on its own.
    mutating func add(_ imported: ImportedBook, now: Date) -> ShelfEntry {
        if let existing = first(where: { $0.file?.contentHash == imported.file.contentHash }) {
            return existing
        }
        let match = first { $0.file == nil && Self.isSameBook(imported, $0.book) }
        return attach(imported.file, to: match?.book ?? Book(imported: imported), now: now)
    }

    @discardableResult
    mutating func attach(_ file: BookFile, to book: Book, now: Date) -> ShelfEntry {
        var entry = self[id: book.id] ?? ShelfEntry(book: book, status: .planToRead, now: now)
        entry.file = file
        entry.dateUpdated = now
        self[id: book.id] = entry
        return entry
    }

    /// Stricter than `BookMatcher` alone, which accepts "Dune Messiah" for "Dune".
    private static func isSameBook(_ imported: ImportedBook, _ book: Book) -> Bool {
        !imported.authors.isEmpty && !book.authors.isEmpty
            && BookMatcher.matches(title: imported.title, authors: imported.authors, against: book)
            && BookMatcher.normalizedTitleTokens(imported.title) == BookMatcher.normalizedTitleTokens(book.title)
    }
}
