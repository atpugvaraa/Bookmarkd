//
//  SessionFeature.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
import Foundation

/// Times reading that happens away from the app: on paper, or another device.
///
/// `AppFeature` shows this whenever there is an active session, so a screen starts one by
/// setting `activeSession`, and one left running comes back on relaunch.
@Reducer
struct SessionFeature {
    @ObservableState
    struct State: Equatable {
        let book: Book
        @Shared(.activeSession) var active
        @Shared(.sessions) var sessions
        @Shared(.shelf) var shelf
        /// What is typed in the finishing questions.
        var page = ""
        var minutes = ""
        @Presents var alert: AlertState<Action.Alert>?

        var isFinishing: Bool { active?.stoppedAt != nil }
        var pageCount: Int? { shelf[id: book.id]?.totalPages ?? book.pageCount }

        init(book: Book) {
            self.book = book
            if let active, let stoppedAt = active.stoppedAt {
                minutes = Self.minutes(active.elapsed(at: stoppedAt))
            }
        }

        static func minutes(_ elapsed: TimeInterval) -> String {
            String(max(1, Int((elapsed / 60).rounded())))
        }
    }

    enum Action: ViewAction {
        enum View {
            case stopTapped
            case pageChanged(String)
            case minutesChanged(String)
            case saveTapped
            case finishedBookTapped
            case keepReadingTapped
            case discardTapped
        }
        enum Alert: Equatable {
            case discardConfirmed
        }
        case view(View)
        case alert(PresentationAction<Alert>)
    }

    @Dependency(\.date) var date
    @Dependency(\.uuid) var uuid
    @Dependency(\.dismiss) var dismiss

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .view(.stopTapped):
                let now = date.now
                state.$active.withLock { $0?.stoppedAt = now }
                state.minutes = State.minutes(state.active?.elapsed(at: now) ?? 0)
                return .none

            case let .view(.pageChanged(text)):
                state.page = String(text.filter(\.isWholeNumber).prefix(5))
                return .none

            case let .view(.minutesChanged(text)):
                state.minutes = String(text.filter(\.isWholeNumber).prefix(4))
                return .none

            case .view(.saveTapped):
                return save(&state, finishedBook: false)

            case .view(.finishedBookTapped):
                return save(&state, finishedBook: true)

            case .view(.keepReadingTapped):
                let now = date.now
                state.$active.withLock { $0?.resume(at: now) }
                return .none

            case .view(.discardTapped):
                state.alert = AlertState {
                    TextState("Discard this session?")
                } actions: {
                    ButtonState(role: .destructive, action: .discardConfirmed) {
                        TextState("Discard")
                    }
                    ButtonState(role: .cancel) {
                        TextState("Cancel")
                    }
                } message: {
                    TextState("Its time won’t be saved.")
                }
                return .none

            case .alert(.presented(.discardConfirmed)):
                return end(&state)

            case .alert:
                return .none
            }
        }
        .ifLet(\.$alert, action: \.alert)
    }

    private func save(_ state: inout State, finishedBook: Bool) -> Effect<Action> {
        guard let active = state.active else { return end(&state) }
        let now = date.now, id = uuid(), book = state.book
        let typedPage = Int(state.page).flatMap { $0 > 0 ? $0 : nil }
        let pageCount = state.pageCount
        let page = typedPage ?? (finishedBook ? pageCount : nil)
        let duration = Int(state.minutes).map { TimeInterval($0 * 60) } ?? active.elapsed(at: now)

        state.$sessions.withLock {
            $0.append(ReadingSession(
                id: id, bookID: book.id, startedAt: active.startedAt, duration: duration, endPage: page
            ))
        }
        state.$shelf.withLock { shelf in
            guard var entry = shelf[id: book.id] else { return }
            entry.status = finishedBook ? .completed : .reading
            if let page {
                entry.currentPage = page
                // Editions differ. Past the known end, the known end is wrong.
                entry.totalPages = pageCount.flatMap { page <= $0 ? $0 : nil }
            }
            entry.dateUpdated = now
            shelf[id: book.id] = entry
        }
        return end(&state)
    }

    private func end(_ state: inout State) -> Effect<Action> {
        state.$active.withLock { $0 = nil }
        return .run { _ in await dismiss() }
    }
}
