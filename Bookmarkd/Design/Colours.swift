//
//  Colours.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/07/26.
//

import SwiftUI

// The app's own colours, beside `.accent` (the page) and `.highlight` (ink) in the asset
// catalogue.
extension Color {
    /// One step deeper than the page.
    static let surface = Color(hex: 0xE4CEA4)
    /// Secondary text. Readable on the page, unlike the system's grey.
    static let mutedInk = Color(hex: 0x6B5340)
    static let pageEdge = Color(hex: 0xF9F0DD)
    static let pageEdgeShade = Color(hex: 0xE6D6B8)
    /// The binding of a book with no cover art.
    static let cloth = Color(hex: 0x6A3D2A)

    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
