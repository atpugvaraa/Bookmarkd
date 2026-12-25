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
    @Namespace private var books
    @Shared(.homeDesign) private var homeDesign

    private var design: HomeDesign {
        HomeDesign(rawValue: homeDesign) ?? .current
    }

    /// A thin shell during design exploration: it owns the navigation stack (the path lives
    /// here) and hands the whole screen to whichever design is selected. Each design decides
    /// its own presentation, including whether it uses the Aesthetics nav bar at all.
    var body: some View {
        NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
            selectedDesign
        } destination: { store in
            switch store.case {
            case let .bookDetail(store):
                BookDetailView(store: store)
            }
        }
        .bookImporter(isPresented: $isPickingFile) { send(.filePicked($0)) }
        .fullScreenCover(item: $store.scope(state: \.reader, action: \.reader)) { reader in
            ReaderView(store: reader)
                .navigationTransition(.zoom(sourceID: reader.book.id, in: books))
                // Pulling down to scroll must never close the book.
                .interactiveDismissDisabled()
        }
    }

    @ViewBuilder
    private var selectedDesign: some View {
        // The store stops here. Designs take a plain `HomeSnapshot` and a callback, so they own
        // no TCA, can be previewed, and can be deleted without touching the feature — which is
        // the whole point after throwing ten of them away.
        let snapshot = HomeSnapshot(entries: store.entries)
        let openBook: (Book) -> Void = { send(.bookTapped($0)) }

        Group {
            switch design {
            case .current: baseline
            case .nightcap: HomeDesignNightcap(snapshot: snapshot, onSelect: openBook)
            case .epigraph: HomeDesignEpigraph(snapshot: snapshot, onSelect: openBook)
            case .marginalia: HomeDesignMarginalia(snapshot: snapshot, onSelect: openBook)
            case .chapters: HomeDesignChapters(snapshot: snapshot, onSelect: openBook)
            case .subjects: HomeDesignSubjects(snapshot: snapshot, onSelect: openBook)
            case .twoUp: HomeDesignTwoUp(snapshot: snapshot, onSelect: openBook)
            case .tally: HomeDesignTally(snapshot: snapshot, onSelect: openBook)
            case .plan: HomeDesignPlan(snapshot: snapshot, onSelect: openBook)
            case .hour: HomeDesignHour(snapshot: snapshot, onSelect: openBook)
            case .bands: HomeDesignBands(snapshot: snapshot, onSelect: openBook)
            case .wall: HomeDesignWall(snapshot: snapshot, onSelect: openBook)
            case .overleaf: HomeDesignOverleaf(snapshot: snapshot, onSelect: openBook)
            case .lean: HomeDesignLean(snapshot: snapshot, onSelect: openBook)
            case .halves: HomeDesignHalves(snapshot: snapshot, onSelect: openBook)
            case .lamp: HomeDesignLamp(snapshot: snapshot, onSelect: openBook)
            }
        }
        // Each design carries its own palette. Colour was held constant across all fifteen
        // rejected designs, which is the main reason the last five were indistinguishable.
        .environment(\.theme, design.theme)
    }

    /// The shipped screen: pick up the book you are in.
    private var baseline: some View {
        ScrollView {
            if let lead = store.leadEntry {
                VStack(spacing: 0) {
                    BookHero(book: lead.book) {
                        Button {
                            send(.bookTapped(lead.book))
                        } label: {
                            BookCard(book: lead.book, width: 196)
                        }
                        .buttonStyle(.book)
                        .bookTransitionSource(id: lead.book.id, in: books)
                    }
                    leadDetails(lead)
                    row("Also reading", entries: store.alsoReading)
                    row("Recently added", entries: store.otherRecent)
                }
                .padding(.bottom, 32)
            } else {
                emptyState
            }
        }
        .clearsTabBar()
        .scrollIndicators(.hidden)
        .background(.accent, ignoresSafeAreaEdges: .all)
        .overlay(alignment: .top) {
            if let lead = store.leadEntry { StatusBarBacking(book: lead.book) }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func leadDetails(_ entry: ShelfEntry) -> some View {
        VStack(spacing: 6) {
            Text(entry.book.title)
                .displayTitle(entry.book.title.count > 40 ? 26 : 34, relativeTo: .largeTitle)
                .lineLimit(4)
            if !entry.book.authors.isEmpty {
                Text(entry.book.authorDisplay).lineLimit(2)
            }
            if let progress = entry.progressLine {
                Text(progress).monospacedDigit()
            }
            Group {
                if entry.file != nil {
                    Button(entry.progressLine == nil ? "Start reading" : "Continue reading") {
                        send(.readTapped(entry.book))
                    }
                    .buttonStyle(PrimaryButtonStyle())
                } else {
                    VStack(spacing: 12) {
                        Button("Start a session") { send(.sessionTapped(entry.book)) }
                            .buttonStyle(PrimaryButtonStyle())
                        Button("Find a copy") { send(.bookTapped(entry.book)) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
            .padding(.top, 18)
            // Only ever good news. A day without reading says nothing.
            if let time = store.sessions.timeRead(on: .now).readingTime {
                Text("\(time) read today").padding(.top, 10)
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color.mutedInk)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.top, 32)
    }

    @ViewBuilder
    private func row(_ title: String, entries: [ShelfEntry]) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .displayTitle(22, relativeTo: .title2)
                    .padding(.horizontal, 24)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    // Books keep their own heights and stand on one line.
                    HStack(alignment: .bottom, spacing: 20) {
                        ForEach(entries) { entry in
                            Button {
                                send(.bookTapped(entry.book))
                            } label: {
                                BookCard(book: entry.book, width: 92)
                            }
                            .buttonStyle(.book)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
                }
            }
            .padding(.top, 40)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bring a book you’ve been meaning to read")
                .displayTitle(38, relativeTo: .largeTitle)
            Text("Add an EPUB or PDF you own, or look one up and see where to get it.")
                .foregroundStyle(Color.mutedInk)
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

#Preview {
    HomeView(
        store: Store(initialState: HomeFeature.State()) {
            HomeFeature()
        }
    )
}
