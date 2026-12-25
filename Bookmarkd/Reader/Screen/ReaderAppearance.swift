//
//  ReaderAppearance.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Foundation

/// How books look while reading. One setting for every book.
nonisolated struct ReaderAppearance: Equatable, Codable, Sendable {
    nonisolated enum Theme: String, CaseIterable, Codable, Sendable {
        case paper, parchment, night

        var name: String { rawValue.capitalized }

        /// Hex, because both SwiftUI and the page renderer need the same value.
        var background: UInt32 {
            switch self {
            case .paper: 0xFBF6EC
            case .parchment: 0xEEDFC4
            case .night: 0x1B1612
            }
        }

        var text: UInt32 {
            switch self {
            case .paper, .parchment: 0x2F2015
            case .night: 0xD9CBB5
            }
        }
    }

    nonisolated enum Typeface: String, CaseIterable, Codable, Sendable {
        case original, iowan, palatino, georgia, seravek, openDyslexic

        var name: String {
            switch self {
            case .original: "Book’s own"
            case .iowan: "Iowan"
            case .palatino: "Palatino"
            case .georgia: "Georgia"
            case .seravek: "Seravek"
            case .openDyslexic: "OpenDyslexic"
            }
        }
    }

    nonisolated enum Spacing: String, CaseIterable, Codable, Sendable {
        case original, tight, relaxed

        var name: String {
            switch self {
            case .original: "Book’s own"
            case .tight: "Tight"
            case .relaxed: "Relaxed"
            }
        }
    }

    static let textSizes: ClosedRange<Double> = 0.7...2.5

    var theme = Theme.paper
    var typeface = Typeface.original
    var spacing = Spacing.original
    /// 1 is the book's own size.
    var textSize = 1.0
    var scrolls = false
}
