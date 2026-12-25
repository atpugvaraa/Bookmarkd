//
//  ShelfFeature.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 10/06/26.
//

import ComposableArchitecture
import Foundation

@Reducer
struct ShelfFeature {
    @ObservableState
    struct State: Equatable {
        @Shared(.shelf) var shelf
        var selectedFilter: ShelfStatus?
        var path = StackState<BookRoute.State>()
        var isImporting = false
        @Presents var alert: AlertState<Never>?

        var filteredEntries: [ShelfEntry] {
            let sorted = shelf.sorted { $0.dateUpdated > $1.dateUpdated }
            guard let filter = selectedFilter else { return sorted }
            return sorted.filter { $0.status == filter }
        }
    }

    enum Action: ViewAction {
        enum View {
            case filterChanged(ShelfStatus?)
            case bookTapped(Book)
            case filePicked(URL)
        }
        case view(View)
        case path(StackActionOf<BookRoute>)
        case importResponse(Result<ImportedBook, any Error>)
        case alert(PresentationAction<Never>)
    }

    @Dependency(\.date) var date
    @Dependency(\.bookFileClient) var bookFiles

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case let .view(.filterChanged(filter)):
                state.selectedFilter = filter
                return .none

            case let .view(.bookTapped(book)):
                state.path.append(.bookDetail(BookDetailFeature.State(book: book)))
                return .none

            case let .view(.filePicked(url)):
                state.isImporting = true
                return .run { send in
                    await send(.importResponse(Result { try await bookFiles.importFile(url) }))
                }

            case let .importResponse(.success(imported)):
                state.isImporting = false
                let now = date.now
                let entry = state.$shelf.withLock { $0.add(imported, now: now) }
                state.path.removeAll()
                state.path.append(.bookDetail(BookDetailFeature.State(book: entry.book)))
                return .none

            case let .importResponse(.failure(error)):
                state.isImporting = false
                state.alert = .importFailed(error)
                return .none

            case .path, .alert:
                return .none
            }
        }
        .forEach(\.path, action: \.path)
        .ifLet(\.$alert, action: \.alert)
    }
}
