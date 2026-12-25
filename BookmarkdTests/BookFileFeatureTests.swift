//
//  BookFileFeatureTests.swift
//  BookmarkdTests
//

import ComposableArchitecture
import Foundation
import Testing

@testable import Bookmarkd

private extension BookFile {
    static func stub(_ hash: String = "abc", conversion: Conversion? = .pending) -> BookFile {
        BookFile(format: .pdf, fileName: "\(hash).pdf", contentHash: hash, conversion: conversion)
    }
}

private extension ImportedBook {
    static func stub(title: String = "A Book", authors: [String] = ["An Author"], hash: String = "abc") -> ImportedBook {
        ImportedBook(title: title, authors: authors, pageCount: 10, file: .stub(hash))
    }
}

private extension ShelfEntry {
    static func stub(book: Book = .stub(), status: ShelfStatus = .reading, file: BookFile) -> ShelfEntry {
        var entry = ShelfEntry.stub(book: book, status: status)
        entry.file = file
        return entry
    }
}

@Suite("Adding books")
@MainActor
struct BookImportTests {
    private let url = URL(filePath: "/book.pdf")

    @Test("a new file becomes its own book and opens its page")
    func importCreatesBook() async {
        let store = withShelf {
            TestStore(initialState: ShelfFeature.State()) { ShelfFeature() } withDependencies: {
                $0.bookFileClient.importFile = { _ in .stub() }
            }
        }
        let book = Book(imported: .stub())

        await store.send(.view(.filePicked(url))) { $0.isImporting = true }
        await store.receive(\.importResponse.success) {
            $0.isImporting = false
            $0.$shelf.withLock {
                var entry = ShelfEntry(book: book, status: .planToRead, now: testNow)
                entry.file = .stub()
                $0.append(entry)
            }
            $0.path[id: 0] = .bookDetail(BookDetailFeature.State(book: book))
        }
        await store.send(.path(.popFrom(id: 0))) { $0.path[id: 0] = nil }
    }

    @Test("a file that cannot be opened says why and adds nothing")
    func importFailureAlerts() async {
        let store = withShelf {
            TestStore(initialState: ShelfFeature.State()) { ShelfFeature() } withDependencies: {
                $0.bookFileClient.importFile = { _ in throw BookImportFailure.copyProtected }
            }
        }
        await store.send(.view(.filePicked(url))) { $0.isImporting = true }
        await store.receive(\.importResponse.failure) {
            $0.isImporting = false
            $0.alert = .importFailed(BookImportFailure.copyProtected)
        }
        #expect(store.state.shelf.isEmpty)
    }

    @Test("the file joins a book already on the shelf only when title and author both agree")
    func importMatching() {
        func add(_ imported: ImportedBook, to book: Book) -> IdentifiedArrayOf<ShelfEntry> {
            var shelf: IdentifiedArrayOf<ShelfEntry> = [.stub(book: book)]
            _ = shelf.add(imported, now: testNow)
            return shelf
        }
        let dune = Book.stub(title: "Dune", authors: ["Frank Herbert"])

        let joined = add(.stub(title: "Dune", authors: ["Herbert, Frank"]), to: dune)
        #expect(joined.count == 1)
        #expect(joined.first?.file == .stub())
        #expect(joined.first?.status == .reading)

        #expect(add(.stub(title: "Dune Messiah", authors: ["Frank Herbert"]), to: dune).count == 2)
        #expect(add(.stub(title: "Dune", authors: ["Someone Else"]), to: dune).count == 2)
        #expect(add(.stub(title: "Dune", authors: []), to: dune).count == 2)
    }

    @Test("adding the same file twice returns the book already there")
    func duplicateImport() {
        var shelf: IdentifiedArrayOf<ShelfEntry> = []
        let first = shelf.add(.stub(), now: testNow)
        let second = shelf.add(.stub(title: "Renamed"), now: testNow)
        #expect(first == second)
        #expect(shelf.count == 1)
    }

    @Test("adding a file from a book's page puts that book on the shelf with it")
    func importOnDetail() async {
        let book = Book.stub()
        let store = withShelf {
            TestStore(initialState: BookDetailFeature.State(book: book)) { BookDetailFeature() } withDependencies: {
                $0.bookFileClient.importFile = { _ in .stub(title: "Some other title") }
            }
        }
        await store.send(.view(.filePicked(url))) { $0.isAddingFile = true }
        await store.receive(\.importResponse.success) {
            $0.isAddingFile = false
            $0.$shelf.withLock { $0.append(.stub(book: book, status: .planToRead, file: .stub())) }
        }
    }

    @Test("removing a book with a file asks first, then deletes the file")
    func removalConfirms() async {
        let deleted = LockIsolated<[String]>([])
        let entry = ShelfEntry.stub(file: .stub())
        let store = withShelf([entry]) {
            TestStore(initialState: BookDetailFeature.State(book: entry.book)) { BookDetailFeature() } withDependencies: {
                $0.bookFileClient.delete = { file in deleted.withValue { $0.append(file.fileName) } }
            }
        }
        store.exhaustivity = .off

        await store.send(.view(.removeTapped))
        #expect(store.state.alert != nil)
        #expect(store.state.shelf.count == 1)

        await store.send(.alert(.presented(.removeConfirmed)))
        await store.finish()
        #expect(store.state.shelf.isEmpty)
        #expect(deleted.value == ["abc.pdf"])
    }

    @Test("a file saved without the new fields, and an entry without a file, both decode")
    func oldEntriesDecode() throws {
        let entry = ShelfEntry.stub()
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        #expect(json["file"] == nil)
        json["file"] = ["format": "epub", "fileName": "a.epub", "contentHash": "a"]
        let decoded = try JSONDecoder().decode(ShelfEntry.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.file == BookFile(format: .epub, fileName: "a.epub", contentHash: "a"))
    }
}

@Suite("Conversion queue")
@MainActor
struct ConversionQueueTests {
    private func store(
        _ entries: [ShelfEntry],
        convert: @escaping @Sendable (BookFile) async throws -> String
    ) -> TestStoreOf<AppFeature> {
        let store = withShelf(entries) {
            TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
                $0.bookFileClient.convert = { file, _, _ in try await convert(file) }
            }
        }
        store.exhaustivity = .off
        return store
    }

    @Test("waiting PDFs convert one after another, starting at launch")
    func convertsInTurn() async {
        let one = ShelfEntry.stub(book: .stub(id: "1"), file: .stub("one"))
        let two = ShelfEntry.stub(book: .stub(id: "2"), file: .stub("two"))
        let store = store([one, two]) { "\($0.contentHash)-text.epub" }

        await store.send(.view(.onAppear)) { $0.convertingID = "1" }
        await store.receive(\.conversionFinished) { $0.convertingID = "2" }
        await store.receive(\.conversionFinished) { $0.convertingID = nil }

        #expect(store.state.entries.map(\.file?.conversion) == [.done, .done])
        #expect(store.state.entries.map(\.file?.textFileName) == ["one-text.epub", "two-text.epub"])
        #expect(store.state.entries.allSatisfy { $0.file?.showsText == true })
    }

    @Test("someone already reading the original is not moved to the text version")
    func keepsOriginalWhenReading() async {
        var file = BookFile.stub()
        file.location = "{}"
        let store = store([.stub(file: file)]) { _ in "text.epub" }

        await store.send(.view(.onAppear))
        await store.receive(\.conversionFinished)
        #expect(store.state.entries.first?.file?.textFileName == "text.epub")
        #expect(store.state.entries.first?.file?.showsText == false)
    }

    @Test("a failure is recorded, never left hanging", arguments: [
        (PDFConverter.Failure.mostlyPictures, BookFile.Conversion.unsuitable),
        (PDFConverter.Failure.unreadable, BookFile.Conversion.failed),
    ])
    func recordsFailure(error: PDFConverter.Failure, expected: BookFile.Conversion) async {
        let store = store([.stub(file: .stub())]) { _ in throw error }
        await store.send(.view(.onAppear))
        await store.receive(\.conversionFinished)
        #expect(store.state.entries.first?.file?.conversion == expected)
        #expect(store.state.entries.first?.file?.textFileName == nil)
    }

    @Test("a PDF that never finishes is given up on instead of retried at every launch")
    func givesUp() async {
        var file = BookFile.stub()
        file.conversionAttempts = AppFeature.maximumConversionAttempts
        let store = store([.stub(file: file)]) { _ in
            Issue.record("Should not convert again")
            return ""
        }
        await store.send(.view(.onAppear))
        #expect(store.state.entries.first?.file?.conversion == .failed)
        #expect(store.state.convertingID == nil)
    }

    @Test("removing a book stops its conversion")
    func removalCancels() async {
        let store = store([.stub(file: .stub())]) { _ in
            try await Task.sleep(for: .seconds(600))
            return ""
        }
        await store.send(.view(.onAppear))
        #expect(store.state.convertingID != nil)

        store.state.$entries.withLock { $0.removeAll() }
        await store.send(.binding(.set(\.selectedTab, .shelf)))
        #expect(store.state.convertingID == nil)
        await store.finish()
    }
}

@Suite("Reader")
@MainActor
struct ReaderFeatureTests {
    private func position(isText: Bool, page: Int = 5) -> ReaderPosition {
        ReaderPosition(isText: isText, location: "{\"page\":\(page)}", progress: 0.5, page: page, pageCount: 10)
    }

    private func store(_ file: BookFile, status: ShelfStatus = .reading) -> TestStoreOf<ReaderFeature> {
        let entry = ShelfEntry.stub(status: status, file: file)
        let store = withShelf([entry]) {
            TestStore(initialState: ReaderFeature.State(book: entry.book)) { ReaderFeature() }
        }
        store.exhaustivity = .off
        return store
    }

    @Test("opening a planned book marks it as being read, and leaves other statuses alone")
    func openingStartsBook() async {
        let planned = store(.stub(), status: .planToRead)
        await planned.send(.view(.onAppear))
        #expect(planned.state.shelf.first?.status == .reading)

        let finished = store(.stub(), status: .completed)
        await finished.send(.view(.onAppear))
        #expect(finished.state.shelf.first?.status == .completed)
    }

    @Test("turning a page saves the place and the page number on the shelf")
    func movingSaves() async {
        let store = store(.stub())
        await store.send(.view(.moved(position(isText: false))))
        let entry = store.state.shelf.first
        #expect(entry?.currentPage == 5)
        #expect(entry?.totalPages == 10)
        #expect(entry?.file?.location == "{\"page\":5}")
        #expect(entry?.file?.textLocation == nil)
        #expect(entry?.file?.progress == 0.5)
    }

    @Test("changing version keeps the page, and ignores the old version reporting late")
    func changingVersion() async {
        var file = BookFile.stub(conversion: .done)
        file.textFileName = "text.epub"
        let store = store(file)
        await store.send(.view(.moved(position(isText: false, page: 7))))

        await store.send(.view(.versionToggled))
        #expect(store.state.isText)
        #expect(store.state.startPage == 7)

        await store.send(.view(.moved(position(isText: false, page: 1))))
        #expect(store.state.shelf.first?.currentPage == 7)
        await store.send(.view(.moved(position(isText: true, page: 8))))
        #expect(store.state.shelf.first?.currentPage == 8)
        #expect(store.state.shelf.first?.file?.location == "{\"page\":7}")
    }
}
