//
//  ReaderFeature.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
import Foundation
import SwiftUI

/// Where the reader is, reported by the page on screen.
nonisolated struct ReaderPosition: Equatable, Sendable {
    /// Which version of the book this describes.
    var isText: Bool
    /// A Readium locator, as JSON.
    var location: String
    /// 0 to 1.
    var progress: Double
    var page: Int
    var pageCount: Int
}

nonisolated struct ReaderContentsItem: Identifiable, Equatable, Sendable {
    let id: Int
    var title: String
    var depth: Int
}

@Reducer
struct ReaderFeature {
    nonisolated enum Phase: Equatable {
        case opening, reading, failed
    }

    nonisolated enum Panel: Equatable, Identifiable {
        case contents, appearance
        var id: Self { self }
    }

    @ObservableState
    struct State: Equatable {
        let book: Book
        @Shared(.shelf) var shelf
        @Shared(.readerAppearance) var appearance
        var phase = Phase.opening
        var showsControls = true
        var panel: Panel?
        var contents: [ReaderContentsItem] = []
        var position: ReaderPosition?
        /// Set when changing version, to land on the page the other one was showing.
        var startPage: Int?

        @Shared(.sessions) var sessions
        /// When the book came on screen, or back to it. Nil while nobody can be reading.
        var readingSince: Date?
        /// This visit's session, saved each time reading pauses.
        var session: ReadingSession?

        var file: BookFile? { shelf[id: book.id]?.file }
        var isText: Bool { file?.showsText == true }
        var canChangeVersion: Bool { file?.textFileName != nil }

        /// Books that reflow can change font and size; the original pages of a PDF cannot.
        var reflows: Bool { file?.format == .epub || isText }

        init(book: Book) {
            self.book = book
        }
    }

    enum Action: ViewAction {
        enum View {
            case onAppear
            case opened([ReaderContentsItem])
            case openFailed
            case moved(ReaderPosition)
            case pageTapped
            case panelChanged(Panel?)
            case versionToggled
            case appearanceChanged(ReaderAppearance)
            case activeChanged(Bool)
            /// Not animated when a book is waiting to take the page back.
            case closeTapped(animated: Bool)
        }
        case view(View)
    }

    @Dependency(\.date) var date
    @Dependency(\.uuid) var uuid
    @Dependency(\.dismiss) var dismiss

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .view(.onAppear):
                let id = state.book.id, now = date.now
                state.$shelf.withLock { shelf in
                    if shelf[id: id]?.status == .planToRead { shelf[id: id]?.status = .reading }
                    shelf[id: id]?.dateUpdated = now
                }
                return .none

            case let .view(.opened(contents)):
                state.phase = .reading
                state.contents = contents
                if state.readingSince == nil { state.readingSince = date.now }
                return .none

            case .view(.openFailed):
                state.phase = .failed
                state.showsControls = true
                return .none

            case let .view(.moved(position)):
                // The version being left can still report in after the switch.
                guard position.isText == state.isText else { return .none }
                state.position = position
                let id = state.book.id, now = date.now
                state.$shelf.withLock { shelf in
                    guard var entry = shelf[id: id] else { return }
                    if position.isText {
                        entry.file?.textLocation = position.location
                    } else {
                        entry.file?.location = position.location
                    }
                    entry.file?.progress = position.progress
                    entry.currentPage = position.page
                    entry.totalPages = position.pageCount
                    entry.dateUpdated = now
                    shelf[id: id] = entry
                }
                return .none

            case .view(.pageTapped):
                state.showsControls.toggle()
                return .none

            case let .view(.panelChanged(panel)):
                state.panel = panel
                return .none

            case .view(.versionToggled):
                guard state.canChangeVersion else { return .none }
                let id = state.book.id, showsText = !state.isText
                state.startPage = state.position?.page
                state.position = nil
                state.contents = []
                state.phase = .opening
                state.$shelf.withLock { $0[id: id]?.file?.prefersText = showsText }
                return .none

            case let .view(.appearanceChanged(appearance)):
                state.$appearance.withLock { $0 = appearance }
                return .none

            case let .view(.activeChanged(isActive)):
                if !isActive {
                    logReading(&state)
                } else if state.phase == .reading, state.readingSince == nil {
                    state.readingSince = date.now
                }
                return .none

            case let .view(.closeTapped(animated)):
                logReading(&state)
                return .run { _ in
                    var transaction = Transaction()
                    transaction.disablesAnimations = !animated
                    await dismiss(transaction: transaction)
                }
            }
        }
    }

    /// Adds the time since the book came on screen to this visit's session. A visit under a
    /// minute is a glance, not a session.
    private func logReading(_ state: inout State) {
        guard let since = state.readingSince else { return }
        state.readingSince = nil
        var session = state.session
            ?? ReadingSession(id: uuid(), bookID: state.book.id, startedAt: since, duration: 0)
        session.duration += date.now.timeIntervalSince(since)
        session.endPage = state.position?.page ?? session.endPage
        state.session = session
        guard session.duration >= 60 else { return }
        state.$sessions.withLock { _ = $0.updateOrAppend(session) }
    }
}
