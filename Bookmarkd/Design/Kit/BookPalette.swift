//
//  BookPalette.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Kingfisher
import SwiftUI

/// The colours a book lends its page, all taken from its own cover.
///
/// Channels are sRGB, 0 to 1, so the contrast rules can be tested without a screen.
nonisolated struct BookPalette: Equatable, Sendable {
    typealias RGB = SIMD3<Double>

    /// The whole page.
    var ground: RGB
    /// Titles and filled buttons. At least 7:1 on the ground.
    var ink: RGB
    /// Everything quieter. At least 4.5:1 on the ground.
    var muted: RGB
    /// One step from the ground, behind quiet buttons and rows.
    var panel: RGB
    /// The binding: spine and back cover.
    var binding: RGB
    var bookmark: RGB

    var isDark: Bool { Self.luminance(ground) < 0.18 }
    /// Text on the binding.
    var onBinding: RGB { Self.contrast(binding, Self.cream) > Self.contrast(binding, Self.espresso) ? Self.cream : Self.espresso }

    private static let cream = rgb(0xF9F0DD), espresso = rgb(0x2F2015)

    /// Screens that are not about one book.
    static let app = BookPalette(
        ground: rgb(0xEFDDBB), ink: espresso, muted: rgb(0x6B5340),
        panel: rgb(0xE4CEA4), binding: rgb(0x6A3D2A), bookmark: rgb(0xC4372B)
    )

    /// A book with no art is bound in cloth.
    static let cloth = BookPalette(cover: rgb(0x6A3D2A))

    /// - Parameter pixels: the cover, shrunk to a few hundred pixels.
    init(pixels: [RGB]) {
        guard let cover = Self.mainColour(of: pixels) else {
            // Black, white or grey art. The page goes the other way, in the app's own browns.
            let average = pixels.isEmpty ? Self.cream : pixels.reduce(.zero, +) / Double(pixels.count)
            self = Self.luminance(average) < 0.3 ? .app : BookPalette(cover: Self.rgb(0xD9C2A0))
            binding = average
            return
        }
        self.init(cover: cover)
    }

    /// A pale cover gets a deep page and a deep cover a bright one, so the book never sinks into it.
    private init(cover: RGB) {
        // A faded cover still gets a page with some colour in it.
        var pure = cover / max(cover.max(), 0.01)
        let saturation = 1 - pure.min()
        if saturation > 0, saturation < 0.5 {
            pure = RGB(repeating: 1) - (RGB(repeating: 1) - pure) * (0.5 / saturation)
        }
        let deepens = Self.luminance(cover) > 0.32
        let warmth = deepens ? Self.espresso : Self.cream
        // Dark yellow on its own is swamp green, so the yellower the cover, the browner its page.
        let yellow = max(min(pure.x, pure.y) - pure.z, 0)
        let share = deepens ? 0.14 + 0.5 * yellow : 0.14
        ground = Self.shade(pure * (1 - share) + warmth * share / max(warmth.max(), 0.01), to: deepens ? 0.045 : 0.46)
        ink = Self.shade(pure * 0.5 + warmth * 0.1 + (deepens ? Self.cream : Self.espresso) * 0.4, to: deepens ? 0.72 : 0.017)
        binding = cover

        muted = ink
        for step in 1...20 {
            let next = Self.mix(ink, ground, Double(step) / 20)
            guard Self.contrast(next, ground) >= 4.8 else { break }
            muted = next
        }
        panel = Self.mix(ground, ink, 0.1)

        // Always the same red, except on a red cover.
        let red = Self.rgb(0xC4372B), gap = cover - red
        bookmark = (gap * gap).sum().squareRoot() > 0.3 ? red : Self.cream
    }

    private init(ground: RGB, ink: RGB, muted: RGB, panel: RGB, binding: RGB, bookmark: RGB) {
        self.ground = ground
        self.ink = ink
        self.muted = muted
        self.panel = panel
        self.binding = binding
        self.bookmark = bookmark
    }

    // MARK: Colour

    /// The colour the cover is mostly made of. Nil when it has no real colour in it.
    static func mainColour(of pixels: [RGB]) -> RGB? {
        var buckets = [(weight: Double, count: Double, sum: RGB)](repeating: (0, 0, .zero), count: 12)
        for pixel in pixels {
            let high = pixel.max(), chroma = high - pixel.min()
            guard chroma > 0.12 else { continue }
            let sector: Double = if high == pixel.x {
                (pixel.y - pixel.z) / chroma + 6
            } else if high == pixel.y {
                (pixel.z - pixel.x) / chroma + 2
            } else {
                (pixel.x - pixel.y) / chroma + 4
            }
            // Offset by half a bucket, so reds either side of zero count together.
            let index = Int(sector * 2 + 0.5) % 12
            buckets[index].weight += chroma
            buckets[index].count += 1
            buckets[index].sum += pixel * chroma
        }
        guard let best = buckets.max(by: { $0.weight < $1.weight }),
              best.weight / Double(max(pixels.count, 1)) > 0.02
        else { return nil }
        return best.sum / best.weight
    }

    /// The same hue at a given luminance.
    static func shade(_ colour: RGB, to target: Double) -> RGB {
        let goal: RGB = luminance(colour) > target ? .zero : RGB(repeating: 1)
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            let reached = luminance(mix(colour, goal, middle))
            if (goal == .zero) == (reached > target) { low = middle } else { high = middle }
        }
        return mix(colour, goal, (low + high) / 2)
    }

    static func mix(_ a: RGB, _ b: RGB, _ amount: Double) -> RGB { a + (b - a) * amount }

    /// WCAG relative luminance.
    static func luminance(_ colour: RGB) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return linear(colour.x) * 0.2126 + linear(colour.y) * 0.7152 + linear(colour.z) * 0.0722
    }

    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func rgb(_ hex: UInt32) -> RGB {
        RGB(Double((hex >> 16) & 0xFF), Double((hex >> 8) & 0xFF), Double(hex & 0xFF)) / 255
    }

    static func pixels(of image: CGImage, side: Int = 24) -> [RGB] {
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return [] }
        return stride(from: 0, to: data.count, by: 4).map {
            RGB(Double(data[$0]), Double(data[$0 + 1]), Double(data[$0 + 2])) / 255
        }
    }
}

extension Color {
    init(_ rgb: BookPalette.RGB) {
        self.init(red: rgb.x, green: rgb.y, blue: rgb.z)
    }
}

extension EnvironmentValues {
    @Entry var palette = BookPalette.app
}

/// Palettes already worked out. Observable, so the status bar and tab bar can follow the page.
@Observable
final class BookPalettes {
    static let shared = BookPalettes()
    private var known: [URL: BookPalette] = [:]

    /// The app's own colours until the cover has loaded.
    subscript(book: Book) -> BookPalette {
        guard let url = book.displayCoverURL else { return .cloth }
        return known[url] ?? .app
    }

    func load(_ book: Book) async {
        guard let url = book.displayCoverURL, known[url] == nil,
              let image = try? await KingfisherManager.shared.retrieveImage(with: url).image.cgImage
        else { return }
        let palette = await Task.detached { BookPalette(pixels: BookPalette.pixels(of: image)) }.value
        withAnimation(.easeOut(duration: 0.25)) { known[url] = palette }
    }
}

extension View {
    /// Dresses everything inside in the book's colours.
    func palette(of book: Book) -> some View {
        environment(\.palette, BookPalettes.shared[book])
            .task(id: book.displayCoverURL) { await BookPalettes.shared.load(book) }
    }
}
