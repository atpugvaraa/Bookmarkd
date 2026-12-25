//
//  HomeScreenTests.swift
//  BookmarkdTests
//

import ComposableArchitecture
import Foundation
import Testing

@testable import Bookmarkd

@MainActor
@Suite("Home screen")
struct HomeScreenTests {
    @Test("Home opens on the book last read, and shows no book twice")
    func leadAndRows() {
        let older = ShelfEntry.stub(book: .stub(id: "a"), addedOffset: 10)
        let latest = ShelfEntry.stub(book: .stub(id: "b"), addedOffset: 20)
        let planned = ShelfEntry.stub(book: .stub(id: "c"), status: .planToRead, addedOffset: 30)

        withShelf([older, latest, planned]) {
            let state = HomeFeature.State()
            #expect(state.leadEntry?.id == "b")
            #expect(state.alsoReading.map(\.id) == ["a"])
            #expect(state.otherRecent.map(\.id) == ["c"])
        }
    }

    @Test("With nothing started, Home opens on the newest book")
    func leadWithoutReading() {
        let old = ShelfEntry.stub(book: .stub(id: "a"), status: .planToRead, addedOffset: 10)
        let new = ShelfEntry.stub(book: .stub(id: "b"), status: .planToRead, addedOffset: 20)

        withShelf([old, new]) {
            #expect(HomeFeature.State().leadEntry?.id == "b")
        }
    }

    @Test("Reading needs a file")
    func readWithoutFile() async {
        let entry = ShelfEntry.stub()
        let store = withShelf([entry]) {
            TestStore(initialState: HomeFeature.State()) { HomeFeature() }
        }
        await store.send(.view(.readTapped(entry.book)))
    }

    @Test("Find books opens Search")
    func findBooks() async {
        let store = withShelf {
            TestStore(initialState: AppFeature.State()) { AppFeature() }
        }
        await store.send(.home(.view(.findBooksTapped))) { $0.selectedTab = .search }
    }

    @Test("Progress reads the way a person would say it")
    func progressLine() {
        var entry = ShelfEntry.stub()
        #expect(entry.progressLine == nil)
        entry.currentPage = 39
        #expect(entry.progressLine == "Page 39")
        entry.totalPages = 277
        #expect(entry.progressLine == "Page 39 of 277")
        entry.status = .completed
        #expect(entry.progressLine == "Finished")
    }
}

@Suite("Cover tint")
struct CoverTintTests {
    @Test("Any cover's tint keeps dark ink readable on it", arguments: [
        SIMD3(1.0, 0, 0), SIMD3(0, 1.0, 0), SIMD3(0, 0, 1.0), SIMD3(1.0, 0.85, 0),
        SIMD3(0.5, 0, 0.5), SIMD3(0.1, 0.25, 0.3), SIMD3(0.35, 0.3, 0.05)
    ])
    func contrast(cover: SIMD3<Double>) throws {
        let ground = try #require(CoverTint.ground(for: Array(repeating: cover, count: 100)))
        let ink = CoverTint.luminance(SIMD3(0x2F, 0x20, 0x15) / 255)
        #expect((CoverTint.luminance(ground) + 0.05) / (ink + 0.05) >= 7)
    }

    @Test("A grey cover has no tint")
    func grey() {
        #expect(CoverTint.ground(for: Array(repeating: SIMD3(0.5, 0.5, 0.52), count: 100)) == nil)
        #expect(CoverTint.ground(for: []) == nil)
    }
}
