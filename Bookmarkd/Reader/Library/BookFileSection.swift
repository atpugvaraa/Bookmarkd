//
//  BookFileSection.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import SwiftUI
import UniformTypeIdentifiers

/// The part of a book's page about the user's own copy: read it, or add one.
struct BookFileSection: View {
    let file: BookFile?
    let isAdding: Bool
    let conversionProgress: Double?
    let onRead: () -> Void
    let onAdd: () -> Void
    let onStop: () -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let file {
                Button(action: onRead) {
                    label(readTitle(file), systemImage: "book.pages")
                        .background(.highlight, in: .rect(cornerRadius: 10))
                        .foregroundStyle(.accent)
                }
                conversionStatus(file)
            } else {
                Button(action: onAdd) {
                    label(isAdding ? "Adding your book…" : "Add EPUB or PDF", systemImage: "doc.badge.plus")
                        .background(.highlight.opacity(0.12), in: .rect(cornerRadius: 10))
                        .foregroundStyle(.highlight)
                }
                .disabled(isAdding)
            }
        }
        .padding(.horizontal)
    }

    private func label(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
    }

    private func readTitle(_ file: BookFile) -> String {
        guard let progress = file.progress, progress > 0 else { return "Read" }
        return "Continue · \(progress.formatted(.percent.precision(.fractionLength(0))))"
    }

    @ViewBuilder
    private func conversionStatus(_ file: BookFile) -> some View {
        switch file.conversion {
        case .pending:
            VStack(spacing: 6) {
                ProgressView(value: conversionProgress ?? 0).tint(.highlight)
                HStack {
                    Text(conversionProgress == nil ? "Text version is waiting its turn" : "Making a text version")
                    Spacer()
                    Button("Stop", action: onStop).fontWeight(.semibold)
                }
            }
            .statusStyle()
        case .stopped:
            retryRow("No text version was made.", button: "Make one")
        case .failed:
            retryRow("The text version didn’t work out. The original is fine.", button: "Try again")
        case .unsuitable:
            Text("This PDF is mostly pictures, so it reads best as it is.").statusStyle()
        case .notAllowed:
            Text("This PDF’s owner has turned off copying its text, so it opens as it is.").statusStyle()
        case .done, nil:
            EmptyView()
        }
    }

    private func retryRow(_ text: String, button: String) -> some View {
        HStack {
            Text(text)
            Spacer()
            Button(button, action: onRetry).fontWeight(.semibold)
        }
        .statusStyle()
    }
}

private extension View {
    func statusStyle() -> some View {
        font(.caption)
            .foregroundStyle(.highlight)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// The system file picker, limited to books. A cancelled pick does nothing.
    func bookImporter(isPresented: Binding<Bool>, onPick: @escaping (URL) -> Void) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: [.epub, .pdf]) { result in
            if case let .success(url) = result { onPick(url) }
        }
    }
}
