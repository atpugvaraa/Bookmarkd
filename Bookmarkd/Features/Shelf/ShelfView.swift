//
//  ShelfView.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 10/06/26.
//

import Aesthetics
import ComposableArchitecture
import SwiftUI

@ViewAction(for: ShelfFeature.self)
struct ShelfView: View {
    @Bindable var store: StoreOf<ShelfFeature>
    @State private var scrollOffset: CGFloat = 0
    @State private var isPickingFile = false
    @Namespace private var books

    var body: some View {
        NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
            NavigationBarView(
                scrollOffset: $scrollOffset,
                backgroundColor: .accent
            ) {
                header
            } drawer: {
                filters
            } content: {
                content.frame(maxHeight: .infinity, alignment: .top)
            }
            // Or iOS puts the tab bar's search field in it, over the shelf.
            .toolbar(.hidden, for: .navigationBar)
        } destination: { store in
            switch store.case {
            case let .bookDetail(store):
                BookDetailView(store: store)
            }
        }
        .environment(\.bookshelf, books)
        .bookImporter(isPresented: $isPickingFile) { send(.filePicked($0)) }
        .alert($store.scope(state: \.alert, action: \.alert))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            if store.filteredEntries.isEmpty {
                emptyState
            } else {
                shelfGrid
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Your shelf")
                .displayTitle(34, relativeTo: .largeTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            importButton
        }
        .padding(.leading, 24)
        .padding(.trailing, 12)
    }

    private var importButton: some View {
        Button {
            isPickingFile = true
        } label: {
            Group {
                if store.isImporting {
                    ProgressView().tint(.highlight)
                } else {
                    Image(systemName: "plus").font(.title3.weight(.semibold))
                }
            }
            .foregroundStyle(.highlight)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .disabled(store.isImporting)
        .accessibilityLabel(store.isImporting ? "Adding your book" : "Add an EPUB or PDF")
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                filter("All", isSelected: store.selectedFilter == nil) { send(.filterChanged(nil)) }
                ForEach(ShelfStatus.allCases, id: \.self) { status in
                    filter(status.rawValue, isSelected: store.selectedFilter == status) {
                        send(.filterChanged(status))
                    }
                }
            }
            .padding(.horizontal, 24)
        }
    }

    private func filter(_ label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                // Both weights are laid out, so choosing one never nudges its neighbours.
                .fontWeight(.semibold)
                .opacity(isSelected ? 1 : 0)
                .overlay { Text(label).opacity(isSelected ? 0 : 1) }
                .font(.subheadline)
                .foregroundStyle(isSelected ? .highlight : Color.mutedInk)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var shelfGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 136, maximum: 200), spacing: 24, alignment: .bottom)],
            spacing: 32
        ) {
            ForEach(store.filteredEntries) { entry in
                Button {
                    send(.bookTapped(entry.book))
                } label: {
                    VStack(alignment: .leading, spacing: 14) {
                        BookCard(book: entry.book, width: 136, progress: BookHistory.progress(of: entry))
                        // Always as tall as a two-line title, so books in a row share a baseline.
                        caption("\n", " ").hidden()
                            .overlay(alignment: .topLeading) {
                                caption(entry.book.title, entry.progressLine ?? entry.status.rawValue)
                            }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.book)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 32)
    }

    private func caption(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .displayTitle(17, relativeTo: .headline)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(detail)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Color.mutedInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let filter = store.selectedFilter {
                Text("Nothing here yet").displayTitle(28, relativeTo: .title)
                Text("Books you mark “\(filter.rawValue)” will show up here.")
                    .foregroundStyle(Color.mutedInk)
            } else {
                Text("Your shelf is empty").displayTitle(28, relativeTo: .title)
                Text("Search for books, or bring in an EPUB or PDF of your own.")
                    .foregroundStyle(Color.mutedInk)
                Button("Add an EPUB or PDF") { isPickingFile = true }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(store.isImporting)
                    .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 48)
    }
}

#Preview {
    ShelfView(
        store: Store(initialState: ShelfFeature.State()) {
            ShelfFeature()
        }
    )
}
