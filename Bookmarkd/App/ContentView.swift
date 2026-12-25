//
//  ContentView.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 10/06/26.
//

import Aesthetics
import ComposableArchitecture
import SwiftUI

@ViewAction(for: AppFeature.self)
struct ContentView: View {
    @Bindable var store: StoreOf<AppFeature>

    var body: some View {
        let palette = store.bookOnScreen.map { BookPalettes.shared[$0] } ?? .app
        let search = store.scope(state: \.search, action: \.search)
        iOSTabView(
            selection: $store.selectedTab,
            accentColor: Color(palette.ink),
            searchText: Binding(
                get: { search.query },
                set: { search.send(.view(.queryChanged($0))) }
            ),
            searchPrompt: "Title, author or ISBN",
            onSearchSubmit: { search.send(.view(.searchSubmitted)) }
        ) {
            Aesthetics.Tab("Home", systemImage: "house", value: AppFeature.Tab.home) {
                HomeView(store: store.scope(state: \.home, action: \.home))
            }

            Aesthetics.Tab("Shelf", systemImage: "books.vertical.fill", value: AppFeature.Tab.shelf) {
                ShelfView(store: store.scope(state: \.shelf, action: \.shelf))
            }

            Aesthetics.Tab("Search", systemImage: "magnifyingglass", value: AppFeature.Tab.search, role: .search) {
                SearchView(store: search)
            }
        }
        .tint(Color(palette.ink))
        .overlay { BookStageView() }
        .fullScreenCover(item: $store.scope(state: \.session, action: \.session)) { session in
            SessionView(store: session)
        }
        // Follows the page, not the phone. The reader has its own night theme.
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .onAppear { send(.onAppear) }
        // An EPUB or PDF opened or shared into the app from somewhere else.
        .onOpenURL { send(.fileOpened($0)) }
    }
}
	
#Preview {
    ContentView(
        store: Store(initialState: AppFeature.State()) {
            AppFeature()
        }
    )
}
