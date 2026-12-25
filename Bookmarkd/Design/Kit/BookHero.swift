//
//  BookHero.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import SwiftUI

/// One large book standing where its cover's colour meets the page.
struct BookHero<Card: View>: View {
    let book: Book
    @ViewBuilder let card: Card

    var body: some View {
        CoverTinted(book: book) { tint in
            card
                .frame(maxWidth: .infinity)
                .padding(.top, 28)
                // Far taller than the screen, so pulling down never uncovers the page above it.
                .background(alignment: .bottom) { tint.frame(height: 1600) }
        }
    }
}

/// Keeps text from scrolling up through the clock on screens with no navigation bar.
struct StatusBarBacking: View {
    let book: Book

    var body: some View {
        CoverTinted(book: book) { tint in
            tint.frame(height: 0).background(tint, ignoresSafeAreaEdges: .top)
        }
    }
}

extension View {
    /// Starts the page right under the clock. A page opened from Search on iOS 26 and later
    /// otherwise keeps room for a navigation bar, even a hidden one.
    func startsBelowStatusBar() -> some View {
        modifier(StartsBelowStatusBar())
    }
}

private struct StartsBelowStatusBar: ViewModifier {
    /// Read so the inset is looked up again when the phone turns.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    func body(content: Content) -> some View {
        let _ = verticalSizeClass
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        content
            .safeAreaPadding(.top, window?.safeAreaInsets.top ?? 0)
            .ignoresSafeArea(.container, edges: .top)
    }
}

extension View {
    /// Titles of screens and books.
    func displayTitle(_ size: CGFloat, relativeTo style: Font.TextStyle) -> some View {
        font(BookmarkdFont.display(size, relativeTo: style)).foregroundStyle(.highlight)
    }
}

extension View {
    /// `matchedTransitionSource` cuts off whatever is drawn outside the view, and a book's
    /// shadow is. This leaves room for it without moving anything.
    func bookTransitionSource(id: Book.ID, in namespace: Namespace.ID) -> some View {
        padding(48).matchedTransitionSource(id: id, in: namespace).padding(-48)
    }
}

// MARK: - Buttons

/// The one dark button on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .primaryButtonLabel()
            .pressable(configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(.highlight)
            .frame(maxWidth: 420, minHeight: 50)
            .background(Color.surface, in: .rect(cornerRadius: 12))
            .pressable(configuration.isPressed)
    }
}

extension View {
    func primaryButtonLabel() -> some View {
        fontWeight(.semibold)
            .foregroundStyle(Color.pageEdge)
            .frame(maxWidth: 420, minHeight: 50)
            .background(.highlight, in: .rect(cornerRadius: 12))
    }

    fileprivate func pressable(_ isPressed: Bool) -> some View {
        modifier(PressScale(isPressed: isPressed))
    }
}

private struct PressScale: ViewModifier {
    let isPressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(isEnabled ? (isPressed ? 0.88 : 1) : 0.5)
            .animation(.easeOut(duration: 0.14), value: isPressed)
    }
}
