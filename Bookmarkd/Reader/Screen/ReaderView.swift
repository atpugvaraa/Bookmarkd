//
//  ReaderView.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import ComposableArchitecture
import SwiftUI

@ViewAction(for: ReaderFeature.self)
struct ReaderView: View {
    @Bindable var store: StoreOf<ReaderFeature>
    @State private var controller = ReaderController()
    @State private var isMenuOpen = false
    /// Where the slider is while it is being dragged; `nil` when it follows the page.
    @State private var draggedProgress: Double?
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private var theme: ReaderAppearance.Theme { store.appearance.theme }
    private var ink: Color { Color(hex: theme.text) }
    private var paper: Color { Color(hex: theme.background) }

    /// VoiceOver cannot tap the empty middle of a page to bring the controls back.
    private var showsControls: Bool { store.showsControls || isVoiceOverOn }

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            paper.ignoresSafeArea()
            page
            if showsControls {
                controls.transition(.opacity)
            }
        }
        .animation(reducesMotion ? nil : .easeOut(duration: 0.2), value: showsControls)
        .statusBarHidden(!showsControls)
        .persistentSystemOverlays(showsControls ? .automatic : .hidden)
        .preferredColorScheme(theme == .night ? .dark : .light)
        .onAppear {
            controller.onMove = { send(.moved($0)) }
            controller.onTap = {
                if isMenuOpen { setMenu(open: false) } else { send(.pageTapped) }
            }
            send(.onAppear)
        }
        .onChange(of: scenePhase) { _, phase in
            // Not `.inactive`: a glance at a notification is not the end of reading.
            if phase != .inactive { send(.activeChanged(phase == .active)) }
        }
        .onDisappear { controller.close() }
        .task(id: store.isText) { await open() }
        .onChange(of: store.appearance) { controller.apply(store.appearance) }
        .sheet(item: Binding(get: { store.panel }, set: { send(.panelChanged($0)) })) { panel in
            switch panel {
            case .contents:
                ReaderContentsView(items: store.contents) { id in
                    send(.panelChanged(nil))
                    Task { await controller.go(toContentsItem: id) }
                }
            case .appearance:
                ReaderAppearanceView(
                    appearance: Binding(get: { store.appearance }, set: { send(.appearanceChanged($0)) }),
                    reflows: store.reflows
                )
            }
        }
    }

    private func open() async {
        guard let file = store.file, let name = store.isText ? file.textFileName : file.fileName else {
            send(.openFailed)
            return
        }
        let saved = store.isText ? file.textLocation : file.location
        do {
            let contents = try await controller.open(
                name, isText: store.isText,
                at: store.startPage.map(ReaderController.Start.page) ?? .saved(saved),
                appearance: store.appearance
            )
            send(.opened(contents))
        } catch is CancellationError {
            // The screen closed or changed version while the book was opening.
        } catch {
            send(.openFailed)
        }
    }

    // MARK: - Page

    @ViewBuilder
    private var page: some View {
        if store.phase == .failed {
            ContentUnavailableView {
                Label("Couldn’t open this book", systemImage: "book.closed")
            } description: {
                Text("The file may be damaged. Removing the book and adding it again can fix it.")
            }
            .foregroundStyle(ink)
        } else if let screen = controller.screen {
            ReaderPage(screen: screen)
                .id(ObjectIdentifier(screen))
                .ignoresSafeArea()
        } else {
            ProgressView().tint(ink)
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            bottomBar
        }
        .foregroundStyle(ink)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            circleButton("xmark", label: "Close book") {
                let isKept = BookStage.shared.keepPage(in: controller.screen?.viewIfLoaded?.window)
                send(.closeTapped(animated: !isKept))
            }
            Text(store.book.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
            // Balances the close button so the title sits in the middle.
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background { paper.ignoresSafeArea() }
    }

    private var bottomBar: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if isMenuOpen { menu }

            HStack(spacing: 14) {
                if let position = store.position {
                    VStack(spacing: 2) {
                        Slider(value: progressBinding(position), in: 0...1) { isDragging in
                            guard !isDragging, let target = draggedProgress else { return }
                            Task {
                                await controller.go(toProgress: target)
                                draggedProgress = nil
                            }
                        }
                        .tint(ink)
                        .accessibilityLabel("Place in book")
                        .accessibilityValue("Page \(position.page) of \(position.pageCount)")
                        Text(progressLabel(position))
                            .font(.caption.monospacedDigit())
                            .opacity(0.75)
                    }
                } else {
                    Spacer()
                }
                if store.phase == .reading {
                    circleButton(isMenuOpen ? "xmark" : "list.bullet", label: isMenuOpen ? "Close menu" : "Reading menu") {
                        setMenu(open: !isMenuOpen)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .background { paper.ignoresSafeArea() }
        }
    }

    private var menu: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if !store.contents.isEmpty {
                pill("Contents", systemImage: "list.bullet") { send(.panelChanged(.contents)) }
            }
            if store.canChangeVersion {
                pill(
                    store.isText ? "Original pages" : "Text version",
                    systemImage: store.isText ? "doc.richtext" : "text.alignleft"
                ) { send(.versionToggled) }
            }
            pill("Themes & Settings", systemImage: "textformat.size") { send(.panelChanged(.appearance)) }
        }
        .padding(.horizontal, 16)
        .transition(
            reducesMotion ? .opacity : .scale(scale: 0.85, anchor: .bottomTrailing).combined(with: .opacity)
        )
    }

    private func pill(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            setMenu(open: false)
            action()
        } label: {
            HStack(spacing: 12) {
                Text(title)
                Image(systemName: systemImage)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 18)
            .frame(minHeight: 46)
            .background(paper, in: .capsule)
            .overlay { Capsule().strokeBorder(ink.opacity(0.15)) }
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        }
    }

    private func circleButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(ink.opacity(0.09), in: .circle)
        }
        .accessibilityLabel(label)
    }

    private func setMenu(open: Bool) {
        withAnimation(reducesMotion ? nil : .spring(duration: 0.28, bounce: 0.15)) { isMenuOpen = open }
    }

    private func progressBinding(_ position: ReaderPosition) -> Binding<Double> {
        Binding(get: { draggedProgress ?? position.progress }, set: { draggedProgress = $0 })
    }

    private func progressLabel(_ position: ReaderPosition) -> String {
        guard let draggedProgress else { return "Page \(position.page) of \(position.pageCount)" }
        return draggedProgress.formatted(.percent.precision(.fractionLength(0)))
    }
}

private struct ReaderPage: UIViewControllerRepresentable {
    let screen: UIViewController

    func makeUIViewController(context: Context) -> UIViewController { screen }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

private struct ReaderContentsView: View {
    let items: [ReaderContentsItem]
    let onSelect: (Int) -> Void

    var body: some View {
        NavigationStack {
            List(items) { item in
                Button { onSelect(item.id) } label: {
                    Text(item.title)
                        .font(item.depth == 0 ? .body : .subheadline)
                        .padding(.leading, CGFloat(item.depth) * 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ReaderAppearanceView: View {
    @Binding var appearance: ReaderAppearance
    let reflows: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("Theme") {
                    HStack(spacing: 12) {
                        ForEach(ReaderAppearance.Theme.allCases, id: \.self) { theme in
                            themeButton(theme)
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                if reflows {
                    Section("Text") {
                        Stepper(
                            "Size: \(appearance.textSize.formatted(.percent.precision(.fractionLength(0))))",
                            value: $appearance.textSize, in: ReaderAppearance.textSizes, step: 0.1
                        )
                        Picker("Font", selection: $appearance.typeface) {
                            ForEach(ReaderAppearance.Typeface.allCases, id: \.self) { Text($0.name) }
                        }
                        Picker("Line spacing", selection: $appearance.spacing) {
                            ForEach(ReaderAppearance.Spacing.allCases, id: \.self) { Text($0.name) }
                        }
                    }
                }

                Section {
                    Picker("Move by", selection: $appearance.scrolls) {
                        Text("Turning pages").tag(false)
                        Text("Scrolling").tag(true)
                    }
                } footer: {
                    if !reflows {
                        Text("Size and font can be changed in a PDF’s text version, not on its original pages.")
                    }
                }
            }
            .navigationTitle("Themes & Settings")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    private func themeButton(_ theme: ReaderAppearance.Theme) -> some View {
        let isSelected = appearance.theme == theme
        return Button { appearance.theme = theme } label: {
            VStack(spacing: 4) {
                Text("Aa").font(.title2.weight(.medium))
                Text(theme.name).font(.caption)
            }
            .foregroundStyle(Color(hex: theme.text))
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(Color(hex: theme.background), in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isSelected ? Color.primary : .primary.opacity(0.15), lineWidth: isSelected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
