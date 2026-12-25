//
//  SessionView.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
import SwiftUI

/// A dark room with one book in it. Nothing ticks: the time moves once a minute.
@ViewAction(for: SessionFeature.self)
struct SessionView: View {
    @Bindable var store: StoreOf<SessionFeature>

    private enum Field { case page, minutes }
    @FocusState private var focus: Field?

    var body: some View {
        ScrollView {
            Group {
                if store.isFinishing { finishing } else { reading }
            }
            .padding(24)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical) { height, _ in height }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .foregroundStyle(Color.lamplight)
        .background(Color.darkRoom, ignoresSafeAreaEdges: .all)
        .alert($store.scope(state: \.alert, action: \.alert))
        .animation(.easeOut(duration: 0.25), value: store.isFinishing)
        .interactiveDismissDisabled()
        .preferredColorScheme(.dark)
    }

    private var reading: some View {
        VStack(spacing: 0) {
            Spacer()
            BookCard(book: store.book, width: 150)
                .overlay { Color.darkRoom.opacity(0.35).allowsHitTesting(false) }
            if let active = store.active {
                TimelineView(.periodic(from: active.startedAt, by: 60)) { context in
                    Text(active.elapsed(at: context.date).readingTime ?? "Just started")
                        .font(BookmarkdFont.display(34, relativeTo: .largeTitle))
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                }
                .padding(.top, 48)
            }
            Text("Lock your phone and read. This keeps time.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .opacity(0.7)
                .padding(.top, 10)
            Spacer()
            Button("Stop") { send(.stopTapped) }
                .buttonStyle(LamplightButtonStyle())
        }
    }

    private var finishing: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Text("What page are you on?")
                .font(BookmarkdFont.display(34, relativeTo: .largeTitle))
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                TextField(
                    "Page",
                    text: Binding(get: { store.page }, set: { send(.pageChanged($0)) }),
                    prompt: Text("Page").foregroundStyle(Color.lamplight.opacity(0.4))
                )
                .font(BookmarkdFont.display(52, relativeTo: .largeTitle))
                .fixedSize()
                .focused($focus, equals: .page)
                .accessibilityLabel("Page")
                if let pageCount = store.pageCount {
                    Text("of \(pageCount)").opacity(0.7)
                }
            }
            .padding(.top, 20)

            HStack(spacing: 6) {
                Text("Read for")
                TextField("0", text: Binding(get: { store.minutes }, set: { send(.minutesChanged($0)) }))
                    .fixedSize()
                    .fontWeight(.semibold)
                    .underline()
                    .focused($focus, equals: .minutes)
                    .frame(minWidth: 24, minHeight: 44)
                    .accessibilityLabel("Minutes read")
                Text(store.minutes == "1" ? "minute" : "minutes")
            }
            .font(.subheadline)
            .padding(.top, 8)

            Spacer()
            VStack(spacing: 4) {
                Button(store.page.isEmpty ? "Save without a page" : "Save") { send(.saveTapped) }
                    .buttonStyle(LamplightButtonStyle())
                Button("I finished the book") { send(.finishedBookTapped) }
                    .buttonStyle(QuietButtonStyle())
                HStack {
                    Button("Keep reading") { send(.keepReadingTapped) }
                    Spacer()
                    Button("Discard") { send(.discardTapped) }
                }
                .buttonStyle(QuietButtonStyle())
                .opacity(0.75)
            }
        }
        .keyboardType(.numberPad)
        .tint(.lamplight)
        .onAppear { focus = .page }
    }
}

private extension Color {
    static let darkRoom = Color(hex: 0x1D130B)
    static let lamplight = Color(hex: 0xEFDDBB)
}

private struct LamplightButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(Color.darkRoom)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.lamplight, in: .rect(cornerRadius: 12))
            .pressable(configuration.isPressed)
    }
}

private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .pressable(configuration.isPressed)
    }
}

#Preview {
    SessionView(
        store: Store(initialState: SessionFeature.State(book: Book(id: "1", title: "Normal People", authors: ["Sally Rooney"], pageCount: 304))) {
            SessionFeature()
        }
    )
}
