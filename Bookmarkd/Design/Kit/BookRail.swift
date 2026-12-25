//
//  BookRail.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import SwiftUI

/// One mark per book down the side of the screen, each as long as the part already read.
/// Slide along it to move between books.
struct BookRail: View {
    let books: [(id: Book.ID, progress: Double)]
    let palette: BookPalette
    @Binding var selection: Book.ID?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let spacing: CGFloat = 15
    private var index: Int { books.firstIndex { $0.id == selection } ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(books, id: \.id) { book in
                let isSelected = book.id == selection
                Capsule()
                    .fill(Color(isSelected ? palette.ink : palette.muted))
                    .frame(width: 7 + 15 * book.progress + (isSelected ? 4 : 0), height: isSelected ? 3 : 1.5)
                    .frame(height: spacing)
            }
        }
        .animation(.easeOut(duration: 0.18), value: selection)
        .padding(.leading, 12)
        .padding(.vertical, 16)
        .frame(width: 44, alignment: .leading)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { touch in
            move(to: Int(((touch.location.y - 16) / spacing).rounded(.down)))
        })
        .accessibilityElement()
        .accessibilityLabel("Books")
        .accessibilityValue("\(index + 1) of \(books.count)")
        .accessibilityAdjustableAction { direction in
            move(to: index + (direction == .increment ? 1 : -1))
        }
    }

    private func move(to target: Int) {
        let id = books[min(max(target, 0), books.count - 1)].id
        guard id != selection else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0)) { selection = id }
    }
}
