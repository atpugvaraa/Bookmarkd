//
//  SessionTests.swift
//  BookmarkdTests
//

import ComposableArchitecture
import Foundation
import Testing

@testable import Bookmarkd

@MainActor
@Suite("Reading sessions")
struct SessionTests {
    /// Moves only when told to.
    private let clock = LockIsolated(testNow)

    private func makeStore(_ entry: ShelfEntry = .stub()) -> TestStoreOf<AppFeature> {
        withShelf([entry]) {
            @Shared(.activeSession) var active
            @Shared(.sessions) var sessions
            $active.withLock { $0 = nil }
            $sessions.withLock { $0 = [] }
            let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
                $0.date = DateGenerator { [clock] in clock.value }
                $0.uuid = .incrementing
            }
            store.exhaustivity = .off
            return store
        }
    }

    private func advance(minutes: Double) {
        clock.withValue { $0 += minutes * 60 }
    }

    @Test("start, stop, answer the page: time and page are saved")
    func fullSession() async {
        let entry = ShelfEntry.stub(status: .planToRead)
        let store = makeStore(entry)

        await store.send(.home(.view(.sessionTapped(entry.book))))
        #expect(store.state.session?.book.id == entry.id)
        // The phone is locked for half an hour. Nothing has to run for the time to be right.
        advance(minutes: 30)
        await store.send(.session(.presented(.view(.stopTapped))))
        #expect(store.state.session?.minutes == "30")
        await store.send(.session(.presented(.view(.pageChanged("42")))))
        await store.send(.session(.presented(.view(.saveTapped))))
        await store.receive(\.session.dismiss)

        #expect(store.state.activeSession == nil)
        #expect(store.state.session == nil)
        #expect(store.state.home.sessions == [
            ReadingSession(id: UUID(0), bookID: entry.id, startedAt: testNow, duration: 1800, endPage: 42)
        ])
        #expect(store.state.entries[id: entry.id]?.currentPage == 42)
        #expect(store.state.entries[id: entry.id]?.status == .reading)
    }

    @Test("the page can be skipped without losing the old one")
    func skippedPage() async {
        var entry = ShelfEntry.stub()
        entry.currentPage = 10
        let store = makeStore(entry)

        await store.send(.home(.view(.sessionTapped(entry.book))))
        advance(minutes: 5)
        await store.send(.session(.presented(.view(.stopTapped))))
        await store.send(.session(.presented(.view(.saveTapped))))
        await store.receive(\.session.dismiss)

        #expect(store.state.home.sessions.first?.endPage == nil)
        #expect(store.state.home.sessions.first?.duration == 300)
        #expect(store.state.entries[id: entry.id]?.currentPage == 10)
    }

    @Test("a session left running comes back when the app opens again")
    func relaunch() async {
        let entry = ShelfEntry.stub()
        let store = makeStore(entry)
        store.state.$activeSession.withLock { $0 = ActiveSession(bookID: entry.id, startedAt: testNow) }

        await store.send(.view(.onAppear))
        #expect(store.state.session?.book.id == entry.id)
    }

    @Test("a running session whose book is gone is dropped")
    func missingBook() async {
        let store = makeStore()
        store.state.$activeSession.withLock { $0 = ActiveSession(bookID: "gone", startedAt: testNow) }

        await store.send(.view(.onAppear))
        #expect(store.state.session == nil)
        #expect(store.state.activeSession == nil)
    }

    @Test("a timer left on by mistake can be corrected, and going on skips the pause")
    func correctionAndResume() async {
        let entry = ShelfEntry.stub()
        let store = makeStore(entry)

        await store.send(.home(.view(.sessionTapped(entry.book))))
        advance(minutes: 10)
        await store.send(.session(.presented(.view(.stopTapped))))
        advance(minutes: 60)
        await store.send(.session(.presented(.view(.keepReadingTapped))))
        advance(minutes: 5)
        await store.send(.session(.presented(.view(.stopTapped))))
        #expect(store.state.session?.minutes == "15")
        await store.send(.session(.presented(.view(.minutesChanged("12")))))
        await store.send(.session(.presented(.view(.saveTapped))))
        await store.receive(\.session.dismiss)
        #expect(store.state.home.sessions.first?.duration == 720)
    }

    @Test("discarding asks first, then leaves everything as it was")
    func discard() async {
        let entry = ShelfEntry.stub(status: .planToRead)
        let store = makeStore(entry)

        await store.send(.home(.view(.sessionTapped(entry.book))))
        await store.send(.session(.presented(.view(.stopTapped))))
        await store.send(.session(.presented(.view(.discardTapped))))
        #expect(store.state.activeSession != nil)
        await store.send(.session(.presented(.alert(.presented(.discardConfirmed)))))
        await store.receive(\.session.dismiss)

        #expect(store.state.home.sessions.isEmpty)
        #expect(store.state.entries[id: entry.id] == entry)
    }

    @Test("a page past the known end, and finishing the book")
    func pageCounts() async {
        var entry = ShelfEntry.stub()
        entry.totalPages = 100
        let store = makeStore(entry)

        await store.send(.home(.view(.sessionTapped(entry.book))))
        await store.send(.session(.presented(.view(.stopTapped))))
        await store.send(.session(.presented(.view(.pageChanged("120")))))
        await store.send(.session(.presented(.view(.finishedBookTapped))))
        await store.receive(\.session.dismiss)

        #expect(store.state.entries[id: entry.id]?.status == .completed)
        #expect(store.state.entries[id: entry.id]?.currentPage == 120)
        #expect(store.state.entries[id: entry.id]?.totalPages == nil)
    }

    @Test("the reader logs one session per visit, without the time it was away")
    func readerLogs() async {
        let entry = ShelfEntry.stub()
        let store = withShelf([entry]) {
            @Shared(.sessions) var sessions
            $sessions.withLock { $0 = [] }
            let store = TestStore(initialState: ReaderFeature.State(book: entry.book)) {
                ReaderFeature()
            } withDependencies: {
                $0.date = DateGenerator { [clock] in clock.value }
                $0.uuid = .incrementing
                $0.dismiss = DismissEffect {}
            }
            store.exhaustivity = .off
            return store
        }

        await store.send(.view(.opened([])))
        advance(minutes: 0.5)
        await store.send(.view(.activeChanged(false)))
        #expect(store.state.sessions.isEmpty)
        advance(minutes: 45)
        await store.send(.view(.activeChanged(true)))
        advance(minutes: 9.5)
        await store.send(.view(.closeTapped(animated: true)))

        #expect(store.state.sessions.count == 1)
        #expect(store.state.sessions.first?.duration == 600)
    }

    @Test("time reads as words, and under a minute says nothing")
    func readingTime() {
        #expect(TimeInterval(59).readingTime == nil)
        #expect(TimeInterval(60).readingTime == "1 minute")
        #expect(TimeInterval(3900).readingTime == "1 hour, 5 minutes")
    }
}
