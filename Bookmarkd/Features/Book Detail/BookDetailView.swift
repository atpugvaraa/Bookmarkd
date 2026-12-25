//
//  BookDetailView.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 09/06/26.
//

import Aesthetics
import ComposableArchitecture
import SwiftUI

@ViewAction(for: BookDetailFeature.self)
struct BookDetailView: View {
    @Bindable var store: StoreOf<BookDetailFeature>
    @Namespace private var books
    @State private var isDescriptionExpanded = false
    @State private var openedSource: BookSource?
    @State private var isPickingFile = false

    var body: some View {
        ScrollView { content }
            .clearsTabBar()
            .scrollIndicators(.hidden)
            .background(.accent, ignoresSafeAreaEdges: .all)
            .overlay(alignment: .top) { StatusBarBacking(book: store.book) }
            .overlay(alignment: .topLeading) { backButton }
            // The cover's colour runs to the top of the screen, so there is no bar, only a button.
            .navigationBarBackButtonHidden(true)
            .toolbar(.hidden, for: .navigationBar)
            .startsBelowStatusBar()
        .onAppear { send(.onAppear) }
        .sheet(item: $openedSource) { source in
            SafariView(url: source.linkURL)
                .ignoresSafeArea()
        }
        .bookImporter(isPresented: $isPickingFile) { send(.filePicked($0)) }
        .alert($store.scope(state: \.alert, action: \.alert))
        .fullScreenCover(item: $store.scope(state: \.reader, action: \.reader)) { reader in
            ReaderView(store: reader)
                .navigationTransition(.zoom(sourceID: reader.book.id, in: books))
                .interactiveDismissDisabled()
        }
    }

    private var backButton: some View {
        Button {
            send(.backTapped)
        } label: {
            Image(systemName: "chevron.left")
                .font(.body.weight(.semibold))
                .foregroundStyle(.highlight)
                .frame(width: 44, height: 44)
                .background(.accent, in: .circle)
                // Text scrolls under it on a page of the same colour.
                .shadow(color: .highlight.opacity(0.22), radius: 6, y: 2)
        }
        .accessibilityLabel("Back")
        .padding(.leading, 16)
        .padding(.top, 4)
    }

    private var content: some View {
        VStack(spacing: 0) {
            BookHero(book: store.book) {
                BookCard(book: store.book, width: 184)
                    .bookTransitionSource(id: store.book.id, in: books)
            }

            VStack(spacing: 6) {
                Text(store.book.title)
                    .displayTitle(store.book.title.count > 40 ? 26 : 32, relativeTo: .largeTitle)
                    .accessibilityAddTraits(.isHeader)
                if !store.book.authors.isEmpty {
                    Text(store.book.authorDisplay)
                }
                if let line = store.shelf[id: store.book.id]?.progressLine ?? store.metadataLine {
                    Text(line).monospacedDigit()
                }
                if let time = store.sessions.timeRead(in: store.book.id).readingTime {
                    Text("\(time) read so far")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.mutedInk)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, 32)

            VStack(spacing: 12) {
                if store.shelfStatus == nil {
                    statusMenu { Text("Add to shelf").primaryButtonLabel() }
                }
                if store.shelfStatus != nil, store.file == nil {
                    Button("Start a session") { send(.sessionTapped) }
                        .buttonStyle(PrimaryButtonStyle())
                }
                BookFileSection(
                    file: store.file,
                    isAdding: store.isAddingFile,
                    conversionProgress: store.conversionProgress[store.book.id],
                    onRead: { send(.readTapped) },
                    onAdd: { isPickingFile = true },
                    onStop: { send(.stopConversionTapped) },
                    onRetry: { send(.retryConversionTapped) }
                )
                if let status = store.shelfStatus {
                    statusMenu {
                        HStack(spacing: 6) {
                            Text(status.rawValue)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.highlight)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Shelf status, \(status.rawValue)")
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)

            VStack(spacing: 32) {
                if !store.book.isImported {
                    SourcesSection(
                        groups: store.sourcesByKind,
                        isLoading: store.isLoadingSources,
                        onSelect: { openedSource = $0 }
                    )
                }

                if let description = store.detail?.description, !description.isEmpty {
                    descriptionSection(description)
                } else if store.isLoadingDetail {
                    ProgressView().tint(.highlight)
                }

                if let subjects = store.detail?.subjects, !subjects.isEmpty {
                    subjectSection(subjects)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .frame(maxWidth: 620)
        }
        .padding(.bottom, 40)
    }

    private func descriptionSection(_ description: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("About").displayTitle(22, relativeTo: .title2)

            Text(description)
                .lineSpacing(3)
                .foregroundStyle(Color.mutedInk)
                .lineLimit(isDescriptionExpanded ? nil : 6)
                .animation(.default, value: isDescriptionExpanded)

            Button(isDescriptionExpanded ? "Show less" : "Show more") {
                isDescriptionExpanded.toggle()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.highlight)
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func subjectSection(_ subjects: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Subjects").displayTitle(22, relativeTo: .title2)

            // Cap it: Open Library lists hundreds of subjects for popular works.
            FlowLayout(spacing: 6) {
                ForEach(subjects.prefix(12), id: \.self) { subject in
                    Text(subject)
                        .font(.caption)
                        .foregroundStyle(.highlight)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.surface)
                        .clipShape(Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            ForEach(ShelfStatus.allCases, id: \.self) { status in
                Button {
                    send(.statusSelected(status))
                } label: {
                    Label(status.rawValue, systemImage: status.systemImage)
                }
            }
            if store.shelfStatus != nil {
                Divider()
                Button(role: .destructive) {
                    send(.removeTapped)
                } label: {
                    Label("Remove from Shelf", systemImage: "trash")
                }
            }
        } label: {
            label()
        }
    }
}

/// Wraps subviews onto as many lines as they need. `LazyVGrid` can't do this because subject
/// chips have wildly different widths.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if origin.x + size.width > maxWidth, origin.x > 0 {
                origin.x = 0
                origin.y += lineHeight + spacing
                lineHeight = 0
            }
            origin.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth, height: origin.y + lineHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var origin = bounds.origin
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if origin.x + size.width > bounds.maxX, origin.x > bounds.minX {
                origin.x = bounds.minX
                origin.y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: origin, proposal: ProposedViewSize(size))
            origin.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

#Preview {
    NavigationStack {
        BookDetailView(
            store: Store(
                initialState: BookDetailFeature.State(
                    book: Book(
                        id: "/works/OL20150260W",
                        title: "Normal People",
                        authors: ["Sally Rooney"],
                        firstPublishYear: 2018,
                        pageCount: 304,
                        editionCount: 27
                    )
                )
            ) {
                BookDetailFeature()
            }
        )
    }
}
