//
//  HomeFeature.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 10/06/26.
//

import ComposableArchitecture
import Foundation

@Reducer
struct HomeFeature {
    @ObservableState
    struct State: Equatable {
        @Shared(.shelf) var shelf
        @Shared(.usesSampleLibrary) var usesSampleLibrary
        @Shared(.sessions) var sessions
        @Shared(.activeSession) var activeSession
        var path = StackState<BookRoute.State>()
        @Presents var reader: ReaderFeature.State?

        /// What the screen shows. During design exploration this can be the sample library
        /// instead of the real shelf — reading a different array, never writing to disk, so
        /// a real library is never at risk.
        var entries: [ShelfEntry] {
            usesSampleLibrary ? SampleLibrary.entries : Array(shelf)
        }

        var currentlyReading: [ShelfEntry] {
            entries.filter { $0.status == .reading }
        }

        var recentlyAdded: [ShelfEntry] {
            Array(entries.sorted { $0.dateAdded > $1.dateAdded }.prefix(10))
        }

        /// The book Home opens on: the one last read, or the newest when nothing is started.
        var leadEntry: ShelfEntry? { activeEntry ?? recentlyAdded.first }

        var alsoReading: [ShelfEntry] {
            currentlyReading
                .filter { $0.id != leadEntry?.id }
                .sorted { $0.dateUpdated > $1.dateUpdated }
        }

        /// Recent arrivals not already shown further up the screen.
        var otherRecent: [ShelfEntry] {
            recentlyAdded.filter { $0.id != leadEntry?.id && $0.status != .reading }
        }

        /// The book the habit-oriented designs foreground.
        var activeEntry: ShelfEntry? {
            currentlyReading.max { $0.dateUpdated < $1.dateUpdated }
        }

        var isEmpty: Bool {
            currentlyReading.isEmpty && recentlyAdded.isEmpty
        }
    }

    enum Action: ViewAction {
        enum View {
            case bookTapped(Book)
            case readTapped(Book)
            case sessionTapped(Book)
            /// Handled by `AppFeature`, which owns the tabs.
            case filePicked(URL)
            case findBooksTapped
        }
        case view(View)
        case reader(PresentationAction<ReaderFeature.Action>)
        case path(StackActionOf<BookRoute>)
    }

    @Dependency(\.date) var date

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case let .view(.bookTapped(book)):
                state.path.append(.bookDetail(BookDetailFeature.State(book: book)))
                return .none

            case let .view(.readTapped(book)):
                guard state.shelf[id: book.id]?.file != nil else { return .none }
                state.reader = ReaderFeature.State(book: book)
                return .none

            case let .view(.sessionTapped(book)):
                guard state.shelf[id: book.id] != nil else { return .none }
                let now = date.now
                state.$activeSession.withLock { $0 = ActiveSession(bookID: book.id, startedAt: now) }
                return .none

            case .path, .reader, .view(.filePicked), .view(.findBooksTapped):
                return .none
            }
        }
        .forEach(\.path, action: \.path)
        .ifLet(\.$reader, action: \.reader) { ReaderFeature() }
    }
}
