//
//  SearchView.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 09/06/26.
//

import Aesthetics
import ComposableArchitecture
import SwiftUI

@ViewAction(for: SearchFeature.self)
struct SearchView: View {
    @Bindable var store: StoreOf<SearchFeature>
    @State private var scrollOffset: CGFloat = 0
    @Namespace private var books

    var body: some View {
        NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
            NavigationBarView(
                scrollOffset: $scrollOffset,
                backgroundColor: .accent
            ) {
                Text("Search")
                    .displayTitle(34, relativeTo: .largeTitle)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    // As tall as the Shelf's title and filters, so the titles line up.
                    .padding(.bottom, 52)
            } content: {
                content.frame(maxHeight: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.immediately)
            .alert($store.scope(state: \.alert, action: \.alert))
        } destination: { store in
            switch store.case {
            case let .bookDetail(store):
                BookDetailView(store: store)
            }
        }
        .environment(\.bookshelf, books)
    }

    private var content: some View {
        VStack(spacing: 0) {
            if !store.hasSearched && store.results.isEmpty && !store.isLoading {
                message(nil, "Look up any book to see where to read it free, borrow it or buy it.")
            } else if store.isLoading {
                ProgressView("Searching…")
                    .foregroundStyle(Color.mutedInk)
                    .padding(.top, 80)
            } else if store.results.isEmpty && store.hasSearched {
                message("No books found", "Try the title on its own, or the author’s last name.")
            } else {
                resultsList
            }
        }
    }

    private func message(_ title: String?, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).displayTitle(28, relativeTo: .title) }
            Text(detail).foregroundStyle(Color.mutedInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 8)
    }

    private var resultsList: some View {
        LazyVStack(spacing: 0) {
            ForEach(store.results) { book in
                Button {
                    send(.bookTapped(book))
                } label: {
                    resultRow(book)
                }
                .buttonStyle(.book)
                // Reaching the last row loads the next page.
                .onAppear { send(.resultAppeared(book.id)) }
            }

            if store.isLoadingPage {
                ProgressView()
                    .tint(.highlight)
                    .padding(.vertical, 16)
            }
        }
        .padding(.bottom, 32)
    }

    private func resultRow(_ book: Book) -> some View {
        HStack(spacing: 18) {
            BookCard(book: book, width: 56)
                .frame(width: 60)

            VStack(alignment: .leading, spacing: 3) {
                Text(book.title)
                    .displayTitle(19, relativeTo: .headline)
                    .lineLimit(2)
                if !book.authors.isEmpty {
                    Text(book.authorDisplay).lineLimit(1)
                }
                if let year = book.firstPublishYear {
                    Text(book.isFreeToRead ? "\(String(year)), free to read" : String(year))
                } else if book.isFreeToRead {
                    Text("Free to read")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.mutedInk)
            .multilineTextAlignment(.leading)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    SearchView(
        store: Store(initialState: SearchFeature.State()) {
            SearchFeature()
        }
    )
}
