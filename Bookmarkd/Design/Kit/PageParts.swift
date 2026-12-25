//
//  PageParts.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import SwiftUI

/// Keeps text from scrolling up through the clock on screens with no navigation bar.
struct StatusBarBacking: View {
    @Environment(\.palette) private var palette

    var body: some View {
        Color(palette.ground).frame(height: 0).background(Color(palette.ground), ignoresSafeAreaEdges: .top)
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
        modifier(DisplayTitle(size: size, style: style))
    }

    func mutedInk() -> some View { modifier(MutedInk()) }
}

private struct DisplayTitle: ViewModifier {
    let size: CGFloat
    let style: Font.TextStyle
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .font(BookmarkdFont.display(size, relativeTo: style))
            .foregroundStyle(Color(palette.ink))
    }
}

/// Secondary text, readable on whatever page it is on.
private struct MutedInk: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content.foregroundStyle(Color(palette.muted))
    }
}

extension View {
    /// `matchedTransitionSource` cuts off whatever is drawn outside the view, and a book's
    /// shadow is. This leaves room for it without moving anything.
    func bookTransitionSource(id: Book.ID, in namespace: Namespace.ID) -> some View {
        padding(100).matchedTransitionSource(id: id, in: namespace).padding(-100)
    }
}

/// Swings the cover open, then goes on to the reader while it is still moving.
func openBook(isOpen: Binding<Bool>, then read: @escaping () -> Void) {
    guard !isOpen.wrappedValue else { return }
    guard !UIAccessibility.isReduceMotionEnabled else { return read() }
    isOpen.wrappedValue = true
    Task {
        try? await Task.sleep(for: .milliseconds(240))
        read()
    }
}

/// A book's name and the few facts under it, set like a title page: flush left, one size of
/// quiet text below.
struct BookHeading: View {
    let book: Book
    var lines: [String?] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(book.title)
                .displayTitle(book.title.count > 40 ? 25 : 32, relativeTo: .largeTitle)
                .lineLimit(4)
                // Already large. Any bigger and long words break in the middle.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityAddTraits(.isHeader)
            if !book.authors.isEmpty {
                Text(book.authorDisplay).lineLimit(2)
            }
            ForEach(lines.compactMap(\.self), id: \.self) { line in
                Text(line).monospacedDigit()
            }
        }
        .font(.subheadline)
        .mutedInk()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Buttons

/// The one filled button on a screen.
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
            .modifier(ButtonShape(isFilled: false))
            .pressable(configuration.isPressed)
    }
}

private struct ButtonShape: ViewModifier {
    let isFilled: Bool
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .fontWeight(.semibold)
            .foregroundStyle(Color(isFilled ? palette.ground : palette.ink))
            .frame(maxWidth: 420, minHeight: 50)
            .background(Color(isFilled ? palette.ink : palette.panel), in: .rect(cornerRadius: 12))
    }
}

extension View {
    func primaryButtonLabel() -> some View { modifier(ButtonShape(isFilled: true)) }

    func pressable(_ isPressed: Bool) -> some View {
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
