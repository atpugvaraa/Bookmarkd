//
//  BookmarkdFont.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/07/26.
//

import CoreText
import SwiftUI

/// Titles are set in Basteleur, everything else in the system face.
enum BookmarkdFont {
    static let displayName = "Basteleur-Moonlight"

    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        .custom(displayName, size: size, relativeTo: style)
    }

    /// The app has no `Info.plist` to list fonts in, so the face is registered at launch.
    static func register() {
        guard let url = Bundle.main.url(forResource: displayName, withExtension: "otf"),
              CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        else {
            assertionFailure("Basteleur is missing, so titles would silently use the system face.")
            return
        }
    }
}
