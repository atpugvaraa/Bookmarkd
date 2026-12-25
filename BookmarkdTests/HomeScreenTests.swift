//
//  HomeScreenTests.swift
//  BookmarkdTests
//

import ComposableArchitecture
import Foundation
import SwiftUI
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

@MainActor
@Suite("Home pages")
struct HomePageTests {
    @Test("Every book gets one page, the one in hand first, and the page stays put when the order changes")
    func pages() async {
        let older = ShelfEntry.stub(book: .stub(id: "a"), addedOffset: 10)
        let latest = ShelfEntry.stub(book: .stub(id: "b"), addedOffset: 20)
        let planned = ShelfEntry.stub(book: .stub(id: "c"), status: .planToRead, addedOffset: 30)

        await withShelf([older, latest, planned]) {
            let store = TestStore(initialState: HomeFeature.State()) { HomeFeature() }
            #expect(store.state.pages.map(\.id) == ["b", "a", "c"])
            #expect(store.state.visiblePage?.id == "b")

            await store.send(.view(.pageShown("a"))) { $0.visibleID = "a" }
            store.state.$shelf.withLock { $0[id: "a"]?.dateUpdated = testNow.addingTimeInterval(99) }
            #expect(store.state.pages.map(\.id) == ["a", "b", "c"])
            #expect(store.state.visiblePage?.id == "a")
        }
    }

    @Test("A book that is gone gives way to the first page")
    func removed() {
        withShelf([.stub(book: .stub(id: "a"))]) {
            var state = HomeFeature.State()
            state.visibleID = "gone"
            #expect(state.visiblePage?.id == "a")
        }
    }

    @Test("The status bar and tab bar take their colours from the book on screen")
    func bookOnScreen() {
        withShelf([.stub(book: .stub(id: "a"))]) {
            var state = AppFeature.State()
            #expect(state.bookOnScreen?.id == "a")
            state.selectedTab = .shelf
            #expect(state.bookOnScreen == nil)
            state.shelf.path.append(.bookDetail(BookDetailFeature.State(book: .stub(id: "z"))))
            #expect(state.bookOnScreen?.id == "z")
        }
    }

    @Test("The bookmark is as long as the part read, and gone once finished")
    func bookmark() {
        var entry = ShelfEntry.stub()
        entry.totalPages = 200
        #expect(BookHistory.progress(of: entry) == nil)
        entry.currentPage = 50
        #expect(BookHistory.progress(of: entry) == 0.25)
        entry.currentPage = 900
        #expect(BookHistory.progress(of: entry) == 1)
        entry.status = .completed
        #expect(BookHistory.progress(of: entry) == nil)
        #expect(BookHistory.progress(of: nil) == nil)
    }
}

@Suite("Book palette")
struct BookPaletteTests {
    @Test("Words stay readable on any cover's page", arguments: [
        SIMD3(1.0, 0, 0), SIMD3(0, 1.0, 0), SIMD3(0, 0, 1.0), SIMD3(1.0, 0.85, 0), SIMD3(0.5, 0, 0.5),
        SIMD3(0.1, 0.25, 0.3), SIMD3(0.35, 0.3, 0.05), SIMD3(0.7, 0.63, 0.55), SIMD3(0.05, 0.05, 0.3),
        SIMD3(0.02, 0.02, 0.02), SIMD3(0.5, 0.5, 0.52), SIMD3(1, 1, 1)
    ])
    func contrast(cover: SIMD3<Double>) {
        let palette = BookPalette(pixels: Array(repeating: cover, count: 100))
        #expect(BookPalette.contrast(palette.ink, palette.ground) >= 7)
        #expect(BookPalette.contrast(palette.muted, palette.ground) >= 4.5)
        #expect(BookPalette.contrast(palette.ink, palette.panel) >= 4.5)
        #expect(BookPalette.contrast(palette.onBinding, palette.binding) >= 3)
        #expect(BookPalette.contrast(palette.binding, palette.ground) >= 1.3)
    }

    @Test("A cover that has not loaded still has colours")
    func empty() {
        #expect(BookPalette(pixels: []).ground != .zero)
    }
}

@Suite("Turning book")
struct BookSolidTests {
    private func solid(yaw: Double) -> BookSolid {
        BookSolid(
            size: CGSize(width: 200, height: 300), depth: 30, yaw: yaw,
            pitch: BookSolid.restingPitch, roll: BookSolid.restingRoll, centre: CGPoint(x: 150, y: 200)
        )
    }

    @Test("The front meets the pages and the spine at its corners", arguments: [-1.2, -0.4, 0.3, 1.0])
    func cornersMeet(yaw: Double) {
        let book = solid(yaw: yaw)
        func corner(_ x: CGFloat, _ y: CGFloat, on face: BookSolid.Face) -> CGPoint {
            CGPoint(x: x, y: y).applying(book.projection(face))
        }
        for y in [0.0, 300.0] {
            let front = corner(200, y, on: .front), pages = corner(0, y, on: .pages)
            #expect(hypot(front.x - pages.x, front.y - pages.y) < 0.01)
            let left = corner(0, y, on: .front), spine = corner(30, y, on: .spine)
            #expect(hypot(left.x - spine.x, left.y - spine.y) < 0.01)
        }
    }

    @Test("At rest you see the front, the spine and the foot, and turned over, the back and the pages")
    func visibleFaces() {
        let front = solid(yaw: BookSolid.restingYaw), back = solid(yaw: BookSolid.restingYaw + .pi)
        #expect(BookSolid.Face.allCases.filter(front.isVisible) == [.bottom, .spine, .front])
        #expect(BookSolid.Face.allCases.filter(back.isVisible) == [.bottom, .pages, .back])
    }

    @Test("At rest the bottom left corner is the closest")
    func closestCorner() {
        // Edges look longer the closer they are.
        let book = solid(yaw: BookSolid.restingYaw)
        func corner(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(book.projection(.front)) }
        func length(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        #expect(length(corner(0, 0), corner(0, 300)) > length(corner(200, 0), corner(200, 300)))
        #expect(length(corner(0, 300), corner(200, 300)) > length(corner(0, 0), corner(200, 0)))
    }

    @Test("The book turns against the phone, within limits, and eases back")
    func tilt() {
        var tilt = BookTilt.Angles()
        tilt.turn(across: 0.5, up: 0.5, seconds: 0.1)
        #expect(tilt.yaw < 0 && tilt.pitch > 0)

        let before = tilt
        for _ in 0..<600 { tilt.turn(across: 0, up: 0, seconds: 1.0 / 60) }
        #expect(abs(tilt.yaw) < abs(before.yaw) / 5 && abs(tilt.pitch) < abs(before.pitch) / 5)

        for _ in 0..<600 { tilt.turn(across: 9, up: 9, seconds: 1.0 / 60) }
        #expect(tilt.yaw == -BookTilt.Angles.maximumYaw && tilt.pitch == BookTilt.Angles.maximumPitch)
    }

    @Test("Fully open, the page is exactly the screen, wherever the book was")
    func grows() {
        let opened = BookOpening(progress: 1)
        #expect(opened.facing == 1 && opened.growth == 1)

        var book = solid(yaw: 0)
        book.pitch = 0
        book.roll = 0
        book.centre = CGPoint(x: 150, y: 290)
        book.growth = 1
        book.screen = CGSize(width: 393, height: 852)
        let page = book.projection(.front)
        let first = CGPoint.zero.applying(page), last = CGPoint(x: 200, y: 300).applying(page)
        #expect(abs(first.x) < 0.01 && abs(first.y) < 0.01)
        #expect(abs(last.x - 393) < 0.01 && abs(last.y - 852) < 0.01)
    }

    @Test("Flat, the front is square on and the pages show above and to the right")
    func flat() {
        var book = solid(yaw: 0)
        book.pitch = 0
        book.roll = 0
        book.flatness = 1
        let front = book.projection(.front)
        let first = CGPoint.zero.applying(front), last = CGPoint(x: 200, y: 300).applying(front)
        #expect(first == CGPoint(x: 50, y: 50) && last == CGPoint(x: 250, y: 350))
        #expect(BookSolid.Face.allCases.filter(book.isVisible) == [.top, .pages, .front])
    }

    @Test("At rest a book has not begun to open")
    func atRest() {
        let shut = BookOpening(progress: 0)
        #expect(shut.coverAngle == 0 && shut.facing == 0 && shut.growth == 0)
    }

    @Test("Let go, it settles on the nearer side")
    func settles() {
        #expect(BookSolid.restingTurn(near: BookSolid.restingYaw + 1) == 0)
        #expect(BookSolid.restingTurn(near: BookSolid.restingYaw + 2) == 1)
        #expect(BookSolid.restingTurn(near: BookSolid.restingYaw - 2) == -1)
    }
}
