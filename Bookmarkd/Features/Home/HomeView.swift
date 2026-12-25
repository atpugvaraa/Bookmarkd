//
//  HomeView.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 10/06/26.
//

import Aesthetics
import ComposableArchitecture
import SwiftUI

@ViewAction(for: HomeFeature.self)
struct HomeView: View {
    @Bindable var store: StoreOf<HomeFeature>
    @State private var isPickingFile = false
    @State private var openedID: Book.ID?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var books
    var body: some View {
        NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
            home
        } destination: { store in
            switch store.case {
            case let .bookDetail(store):
                BookDetailView(store: store)
            }
        }
        .onChange(of: store.reader == nil) { _, isClosed in if isClosed { openedID = nil } }
        .bookImporter(isPresented: $isPickingFile) { send(.filePicked($0)) }
        .fullScreenCover(item: $store.scope(state: \.reader, action: \.reader)) { reader in
            ReaderView(store: reader)
                .navigationTransition(.zoom(sourceID: reader.book.id, in: books))
                // Pulling down to scroll must never close the book.
                .interactiveDismissDisabled()
        }
    }

    /// One book to a screen, each on its own colours. Swipe up for the next.
    private var home: some View {
        GeometryReader { geo in
            let height = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            // Too little room for a book and its words, so they scroll like any page.
            let flows = typeSize.isAccessibilitySize || height < 560
            if store.pages.isEmpty {
                ScrollView { emptyState }
                    .background(.accent, ignoresSafeAreaEdges: .all)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.pages) { entry in
                            page(entry, insets: geo.safeAreaInsets, screen: CGSize(width: geo.size.width, height: height))
                                .frame(minHeight: height, maxHeight: flows ? nil : height)
                        }
                    }
                    .scrollTargetLayout()
                }
                .modifier(OnePageAtATime(isOn: !flows))
                .scrollPosition(id: Binding(get: { store.visiblePage?.id }, set: { send(.pageShown($0)) }))
                .scrollIndicators(.hidden)
                .ignoresSafeArea()
                .background { ground }
                .overlay(alignment: .leading) {
                    if store.pages.count > 1, !flows { rail }
                }
                .sensoryFeedback(.selection, trigger: store.visibleID)
            }
        }
        .clearsTabBar()
        .toolbar(.hidden, for: .navigationBar)
    }

    /// Seen past the first and last page when pulling.
    @ViewBuilder
    private var ground: some View {
        if let book = store.visiblePage?.book {
            Color(BookPalettes.shared[book].ground).ignoresSafeArea()
        }
    }

    private var rail: some View {
        BookRail(
            books: store.pages.map { ($0.id, BookHistory.progress(of: $0) ?? 0) },
            palette: store.visiblePage.map { BookPalettes.shared[$0.book] } ?? .app,
            selection: Binding(get: { store.visiblePage?.id }, set: { send(.pageShown($0)) })
        )
    }

    private func page(_ entry: ShelfEntry, insets: EdgeInsets, screen: CGSize) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 8)
            TurningBook(
                book: entry.book,
                entry: entry,
                timeRead: store.sessions.timeRead(in: entry.id),
                width: min(screen.width * 0.54, screen.height * 0.27, 340),
                isOpen: openedID == entry.id,
                followsPhone: entry.id == store.visiblePage?.id && store.path.isEmpty && store.activeSession == nil,
                onTap: { send(.bookTapped(entry.book)) }
            )
            .bookTransitionSource(id: entry.id, in: books)
            Spacer(minLength: 16)
            BookHeading(book: entry.book, lines: [entry.progressLine, readToday(entry)])
            actions(entry).padding(.top, 20)
        }
        .padding(.leading, 48)
        .padding(.trailing, 28)
        .padding(.top, insets.top)
        .padding(.bottom, insets.bottom + 20)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .background { PageGround() }
        .palette(of: entry.book)
    }

    /// Only ever good news. A day without reading says nothing.
    private func readToday(_ entry: ShelfEntry) -> String? {
        guard entry.id == store.leadEntry?.id else { return nil }
        return store.sessions.timeRead(on: .now).readingTime.map { "\($0) read today" }
    }

    private func actions(_ entry: ShelfEntry) -> some View {
        VStack(spacing: 10) {
            if entry.file != nil {
                Button(entry.progressLine == nil ? "Start reading" : "Continue reading") {
                    openBook(isOpen: Binding(
                        get: { openedID == entry.id },
                        set: { openedID = $0 ? entry.id : nil }
                    )) { send(.readTapped(entry.book)) }
                }
                .buttonStyle(PrimaryButtonStyle())
            } else {
                Button("Start a session") { send(.sessionTapped(entry.book)) }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Find a copy") { send(.bookTapped(entry.book)) }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bring a book you’ve been meaning to read")
                .displayTitle(38, relativeTo: .largeTitle)
            Text("Add an EPUB or PDF you own, or look one up and see where to get it.")
                .mutedInk()
            VStack(spacing: 12) {
                Button("Add an EPUB or PDF") { isPickingFile = true }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Search for a book") { send(.findBooksTapped) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 14)
        }
        .padding(.horizontal, 24)
        .containerRelativeFrame(.vertical)
    }
}

private struct PageGround: View {
    @Environment(\.palette) private var palette
    var body: some View { Color(palette.ground) }
}

private struct OnePageAtATime: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn { content.scrollTargetBehavior(.paging) } else { content }
    }
}

#Preview {
    HomeView(
        store: Store(initialState: HomeFeature.State()) {
            HomeFeature()
        }
    )
}
