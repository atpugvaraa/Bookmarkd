//
//  AppFeature.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 14/06/26.
//

import ComposableArchitecture
import Foundation

@Reducer
struct AppFeature {
    // nonisolated: TabView's selection binding needs a Sendable, non-isolated conformance,
    // and this target defaults to MainActor isolation.
    nonisolated enum Tab: Hashable {
        case home, shelf, search
    }

    @ObservableState
    struct State: Equatable {
        var selectedTab: Tab = .home
        var home = HomeFeature.State()
        var shelf = ShelfFeature.State()
        var search = SearchFeature.State()

        @Shared(.shelf) var entries
        /// The PDF being turned into an EPUB right now. One at a time: each is heavy.
        var convertingID: Book.ID?
        @Shared(.activeSession) var activeSession
        @Presents var session: SessionFeature.State?
        @Shared(.conversionProgress) var conversionProgress

        /// The book whose colours fill the screen, if any. The status bar and tab bar follow it.
        var bookOnScreen: Book? {
            let path = switch selectedTab {
            case .home: home.path
            case .shelf: shelf.path
            case .search: search.path
            }
            if case let .bookDetail(detail) = path.last { return detail.book }
            return selectedTab == .home ? home.visiblePage?.book : nil
        }
    }

    enum Action: BindableAction, ViewAction {
        enum View {
            case onAppear
            case fileOpened(URL)
        }
        case view(View)
        case binding(BindingAction<State>)
        case home(HomeFeature.Action)
        case shelf(ShelfFeature.Action)
        case search(SearchFeature.Action)
        case session(PresentationAction<SessionFeature.Action>)
        case conversionProgressed(Book.ID, Double)
        case conversionFinished(Book.ID, Result<String, any Error>)
    }

    private nonisolated enum CancelID { case conversion }

    /// Enough to survive the app being closed mid-book, few enough that a PDF which crashes the
    /// converter cannot crash every launch.
    static let maximumConversionAttempts = 5

    @Dependency(\.bookFileClient) var bookFiles

    /// The `UserDefaults` key the shelf used before it moved to file storage.
    private static let legacyShelfKey = "bookmarkd.shelf.entries"

    var body: some Reducer<State, Action> {
        BindingReducer()

        Scope(state: \.home, action: \.home) { HomeFeature() }
        Scope(state: \.shelf, action: \.shelf) { ShelfFeature() }
        Scope(state: \.search, action: \.search) { SearchFeature() }

        Reduce { state, action in
            switch action {
            case .view(.onAppear):
                // ponytail: one-shot UserDefaults -> file migration.
                // Delete once it has run on every device that had the old build.
                guard state.entries.isEmpty,
                      let data = UserDefaults.standard.data(forKey: Self.legacyShelfKey),
                      let legacy = try? JSONDecoder().decode([ShelfEntry].self, from: data),
                      !legacy.isEmpty
                else { return .none }
                state.$entries.withLock { $0 = IdentifiedArray(uniqueElements: legacy) }
                return .none

            case let .view(.fileOpened(url)):
                state.selectedTab = .shelf
                return .send(.shelf(.view(.filePicked(url))))

            case let .home(.view(.filePicked(url))):
                return .send(.view(.fileOpened(url)))

            case .home(.view(.findBooksTapped)):
                state.selectedTab = .search
                return .none

            case let .conversionProgressed(id, fraction):
                guard state.convertingID == id else { return .none }
                state.$conversionProgress.withLock { $0[id] = fraction }
                return .none

            case let .conversionFinished(id, result):
                guard state.convertingID == id else { return .none }
                state.convertingID = nil
                state.$conversionProgress.withLock { $0[id] = nil }
                state.$entries.withLock { entries in
                    switch result {
                    case let .success(fileName):
                        entries[id: id]?.file?.conversion = .done
                        entries[id: id]?.file?.textFileName = fileName
                        // Someone already reading the original keeps it until they choose.
                        if entries[id: id]?.file?.location == nil {
                            entries[id: id]?.file?.prefersText = true
                        }
                    case .failure(PDFConverter.Failure.mostlyPictures):
                        entries[id: id]?.file?.conversion = .unsuitable
                    case .failure:
                        entries[id: id]?.file?.conversion = .failed
                    }
                }
                return .none

            case .binding, .home, .shelf, .search, .session:
                return .none
            }
        }

        // Every screen that imports, stops or removes a PDF only edits the shelf. This notices.
        Reduce { state, _ in convertNext(&state) }

        // Likewise for sessions, which also covers one still running from before a relaunch.
        Reduce { state, _ in
            guard state.session == nil, let active = state.activeSession else { return .none }
            guard let book = state.entries[id: active.bookID]?.book else {
                state.$activeSession.withLock { $0 = nil }
                return .none
            }
            state.session = SessionFeature.State(book: book)
            return .none
        }
        .ifLet(\.$session, action: \.session) { SessionFeature() }
    }

    private func convertNext(_ state: inout State) -> Effect<Action> {
        var cancellation = Effect<Action>.none
        if let id = state.convertingID {
            if state.entries[id: id]?.file?.conversion == .pending { return .none }
            state.convertingID = nil
            state.$conversionProgress.withLock { $0[id] = nil }
            cancellation = .cancel(id: CancelID.conversion)
        }

        while let next = state.entries.first(where: { $0.file?.conversion == .pending }), let file = next.file {
            let attempts = file.conversionAttempts ?? 0
            guard attempts < Self.maximumConversionAttempts else {
                state.$entries.withLock { $0[id: next.id]?.file?.conversion = .failed }
                continue
            }
            state.$entries.withLock { $0[id: next.id]?.file?.conversionAttempts = attempts + 1 }
            state.convertingID = next.id
            let id = next.id, book = next.book
            return .concatenate(
                cancellation,
                .run { send in
                    let fileName = try await bookFiles.convert(file, book) { fraction in
                        await send(.conversionProgressed(id, fraction))
                    }
                    await send(.conversionFinished(id, .success(fileName)))
                } catch: { error, send in
                    await send(.conversionFinished(id, .failure(error)))
                }
                .cancellable(id: CancelID.conversion)
            )
        }
        return cancellation
    }
}
