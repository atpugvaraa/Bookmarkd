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

    var body: some View {
        NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
            NavigationBarView(
                title: "Your Shelf",
                titleColor: .highlight,
                scrollOffset: $scrollOffset,
                backgroundColor: .accent
            ) {
                filterBar
            } content: {
                content
            }
        } destination: { store in
            switch store.case {
            case let .bookDetail(store):
                BookDetailView(store: store)
            }
        }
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

    private var filterBar: some View {
        HStack(spacing: 0) {
            filterChips
            importButton
        }
    }

    private var importButton: some View {
        Button {
            isPickingFile = true
        } label: {
            Group {
                if store.isImporting {
                    ProgressView().tint(.highlight)
                } else {
                    Image(systemName: "plus").fontWeight(.semibold)
                }
            }
            .foregroundStyle(.highlight)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .disabled(store.isImporting)
        .accessibilityLabel(store.isImporting ? "Adding your book" : "Add an EPUB or PDF")
        .padding(.trailing, 8)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(label: "All", isSelected: store.selectedFilter == nil) {
                    send(.filterChanged(nil))
                }
                ForEach(ShelfStatus.allCases, id: \.self) { status in
                    filterChip(label: status.rawValue, isSelected: store.selectedFilter == status) {
                        send(.filterChanged(status))
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func filterChip(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(isSelected ? .accent : .highlight)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(isSelected ? Color.highlight : Color.highlight.opacity(0.12))
                .clipShape(Capsule())
        }
    }

    private var shelfGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 24),
                GridItem(.flexible(), spacing: 24)
            ],
            spacing: 28
        ) {
            ForEach(store.filteredEntries) { entry in
                Button {
                    send(.bookTapped(entry.book))
                } label: {
                    BookCard(book: entry.book)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 48))
                .foregroundStyle(.highlight.opacity(0.4))
            Text(store.selectedFilter == nil ? "Your shelf is empty" : "Nothing here yet")
                .font(.headline)
                .foregroundStyle(.highlight)
            Text("Search for books, or bring in an EPUB or PDF of your own")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if store.selectedFilter == nil {
                Button("Add an EPUB or PDF") { isPickingFile = true }
                    .fontWeight(.semibold)
                    .foregroundStyle(.accent)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.highlight, in: .capsule)
                    .disabled(store.isImporting)
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.top, 60)
    }
}

#Preview {
    ShelfView(
        store: Store(initialState: ShelfFeature.State()) {
            ShelfFeature()
        }
    )
}
