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

    // `BookmarkdFont` is a plain enum read from inside view bodies, so it cannot participate in
    // observation on its own. Observing the choice here and keying each tab on it means picking
    // a face in the font lab redraws every screen immediately. Keyed per tab rather than on the
    // `TabView` so the selected tab survives the change.
    @Shared(.displayFontName) private var displayFontName
    @Shared(.bodyFontName) private var bodyFontName

    private var typeKey: String { "\(displayFontName)|\(bodyFontName)" }

    var body: some View {
        let search = store.scope(state: \.search, action: \.search)
        iOSTabView(
            selection: $store.selectedTab,
            accentColor: .highlight,
            searchText: Binding(
                get: { search.query },
                set: { search.send(.view(.queryChanged($0))) }
            ),
            searchPrompt: "Title, author or ISBN",
            onSearchSubmit: { search.send(.view(.searchSubmitted)) }
        ) {
            Aesthetics.Tab("Home", systemImage: "house", value: AppFeature.Tab.home) {
                HomeView(store: store.scope(state: \.home, action: \.home))
                    .id(typeKey)
            }

            Aesthetics.Tab("Shelf", systemImage: "books.vertical.fill", value: AppFeature.Tab.shelf) {
                ShelfView(store: store.scope(state: \.shelf, action: \.shelf))
                    .id(typeKey)
            }

            Aesthetics.Tab("Search", systemImage: "magnifyingglass", value: AppFeature.Tab.search, role: .search) {
                SearchView(store: search)
                    .id(typeKey)
            }
        }
        .tint(.highlight)
        .fullScreenCover(item: $store.scope(state: \.session, action: \.session)) { session in
            SessionView(store: session)
        }
        // One warm, light look. The reader has its own night theme.
        .preferredColorScheme(.light)
        .onAppear { send(.onAppear) }
        // An EPUB or PDF opened or shared into the app from somewhere else.
        .onOpenURL { send(.fileOpened($0)) }
        #if DEBUG
        // Development-only chrome for comparing screen designs on device.
        .overlay(alignment: .bottomTrailing) { DesignLabOverlay() }
        #endif
    }
}
	
#Preview {
    ContentView(
        store: Store(initialState: AppFeature.State()) {
            AppFeature()
        }
    )
}
