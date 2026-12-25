//
//  ReaderController.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Foundation
import Observation
import ReadiumNavigator
import ReadiumShared
import UIKit

/// Owns the open book and the UIKit screen that draws it.
///
/// Kept out of the store: neither is a value, and the store only needs to know where the
/// reader is.
@MainActor
@Observable
final class ReaderController {
    enum Start {
        case saved(String?)
        /// A page of the original PDF, counted from 1.
        case page(Int)
    }

    private(set) var screen: UIViewController?

    @ObservationIgnored var onMove: (ReaderPosition) -> Void = { _ in }
    @ObservationIgnored var onTap: () -> Void = {}

    @ObservationIgnored private var publication: Publication?
    @ObservationIgnored private var navigator: (any VisualNavigator)?
    @ObservationIgnored private var pageTurner: DirectionalNavigationAdapter?
    @ObservationIgnored private var contents: [Link] = []
    @ObservationIgnored private var positionCount = 0
    /// In a book converted from a PDF, which resource and which original page each marker is.
    @ObservationIgnored private var pageMarkers: [(href: String, page: Int, link: Link)] = []
    @ObservationIgnored private var isText = false
    /// The page asked for when changing version, and where that turned out to be. Exact until
    /// the reader moves on, where counting markers is only an estimate.
    @ObservationIgnored private var landing: (page: Int, progression: Double?)?

    func open(_ fileName: String, isText: Bool, at start: Start, appearance: ReaderAppearance) async throws -> [ReaderContentsItem] {
        close()
        let publication = try await BookOpener.open(BookStorage.url(for: fileName))
        guard !Task.isCancelled else {
            publication.close()
            throw CancellationError()
        }
        self.publication = publication
        self.isText = isText
        positionCount = (try? await publication.positions().get().count) ?? 0
        pageMarkers = !isText ? [] : publication.pageList.compactMap { link in
            guard let page = link.title.flatMap(Int.init) else { return nil }
            return (Self.resource(link.href), page, link)
        }

        landing = if case let .page(page) = start { (page, nil) } else { nil }
        let location = await locator(for: start, in: publication)
        let navigator: any VisualNavigator & UIViewController
        if publication.conforms(to: .pdf) {
            let pdf = try PDFNavigatorViewController(
                publication: publication, initialLocation: location,
                config: .init(preferences: Self.pdfPreferences(appearance))
            )
            pdf.delegate = self
            navigator = pdf
        } else {
            let epub = try EPUBNavigatorViewController(
                publication: publication, initialLocation: location,
                config: .init(preferences: Self.epubPreferences(appearance))
            )
            epub.delegate = self
            navigator = epub
        }

        // Page-turning taps at the edges come first; whatever they leave toggles the controls.
        let pageTurner = DirectionalNavigationAdapter(animatedTransition: !UIAccessibility.isReduceMotionEnabled)
        pageTurner.bind(to: navigator)
        navigator.addObserver(.tap { [weak self] _ in
            self?.onTap()
            return true
        })
        self.pageTurner = pageTurner
        self.navigator = navigator
        screen = navigator

        let toc = (try? await publication.tableOfContents().get()) ?? []
        var items: [ReaderContentsItem] = []
        func add(_ links: [Link], depth: Int) {
            for link in links {
                items.append(ReaderContentsItem(id: contents.count, title: link.title ?? "Untitled", depth: depth))
                contents.append(link)
                add(link.children, depth: depth + 1)
            }
        }
        add(toc, depth: 0)
        return items
    }

    func close() {
        screen = nil
        navigator = nil
        pageTurner = nil
        contents = []
        pageMarkers = []
        publication?.close()
        publication = nil
    }

    func apply(_ appearance: ReaderAppearance) {
        (navigator as? EPUBNavigatorViewController)?.submitPreferences(Self.epubPreferences(appearance))
        (navigator as? PDFNavigatorViewController)?.submitPreferences(Self.pdfPreferences(appearance))
    }

    func go(toContentsItem id: Int) async {
        guard contents.indices.contains(id) else { return }
        _ = await navigator?.go(to: contents[id])
    }

    func go(toProgress progress: Double) async {
        guard let locator = await publication?.locate(progression: progress) else { return }
        _ = await navigator?.go(to: locator)
    }

    // MARK: - Positions

    private func locator(for start: Start, in publication: Publication) async -> Locator? {
        switch start {
        case let .saved(json):
            return json.flatMap { try? Locator(jsonString: $0) }
        case let .page(page):
            if isText {
                guard let marker = pageMarkers.last(where: { $0.page <= page }) ?? pageMarkers.first else { return nil }
                return await publication.locate(marker.link)
            }
            let positions = (try? await publication.positions().get()) ?? []
            return positions.indices.contains(page - 1) ? positions[page - 1] : nil
        }
    }

    private func report(_ locator: Locator) {
        guard let location = try? locator.jsonString() else { return }
        var page = locator.locations.position ?? 1
        var pageCount = max(positionCount, 1)
        if isText, let last = pageMarkers.last?.page {
            // Count in the original's pages, so both versions agree on how far along this is.
            let here = pageMarkers.filter { $0.href == Self.resource(locator.href.string) }
            let index = Int((locator.locations.progression ?? 0) * Double(here.count))
            if !here.isEmpty { page = here[min(index, here.count - 1)].page }
            pageCount = last
            if let landing {
                let progression = locator.locations.totalProgression
                if landing.progression == nil || landing.progression == progression {
                    self.landing = (landing.page, progression)
                    page = landing.page
                } else {
                    self.landing = nil
                }
            }
        }
        let progress = locator.locations.totalProgression ?? Double(page) / Double(pageCount)
        onMove(ReaderPosition(
            isText: isText, location: location, progress: min(max(progress, 0), 1), page: page, pageCount: pageCount
        ))
    }

    private static func resource(_ href: String) -> String {
        String(href.prefix { $0 != "#" })
    }

    // MARK: - Appearance

    private static func color(_ hex: UInt32) -> ReadiumNavigator.Color? {
        ReadiumNavigator.Color(hex: String(format: "#%06X", hex))
    }

    private static func epubPreferences(_ appearance: ReaderAppearance) -> EPUBPreferences {
        let fontFamily: FontFamily? = switch appearance.typeface {
        case .original: nil
        case .iowan: .iowanOldStyle
        case .palatino: .palatino
        case .georgia: .georgia
        case .seravek: .seravek
        case .openDyslexic: .openDyslexic
        }
        let lineHeight: Double? = switch appearance.spacing {
        case .original: nil
        case .tight: 1.3
        case .relaxed: 1.8
        }
        return EPUBPreferences(
            backgroundColor: color(appearance.theme.background),
            fontFamily: fontFamily,
            fontSize: appearance.textSize,
            lineHeight: lineHeight,
            // Line height only applies once the book's own styles stand aside.
            publisherStyles: lineHeight == nil,
            scroll: appearance.scrolls,
            textColor: color(appearance.theme.text),
            theme: appearance.theme == .night ? .dark : .light
        )
    }

    private static func pdfPreferences(_ appearance: ReaderAppearance) -> PDFPreferences {
        PDFPreferences(backgroundColor: color(appearance.theme.background), scroll: appearance.scrolls)
    }
}

extension ReaderController: EPUBNavigatorDelegate, PDFNavigatorDelegate {
    func navigator(_ navigator: any Navigator, locationDidChange locator: Locator) {
        guard navigator === self.navigator else { return }
        report(locator)
    }

    func navigator(_ navigator: any Navigator, presentError error: NavigatorError) {}
}
