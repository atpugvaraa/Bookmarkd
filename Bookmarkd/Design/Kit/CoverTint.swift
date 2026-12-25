//
//  CoverTint.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Kingfisher
import SwiftUI

/// The flat colour behind a large book, taken from its own cover.
nonisolated enum CoverTint {
    /// Finds the hue the cover is mostly made of and returns it as a mid-light ground: always
    /// pale enough for dark ink, always strong enough to read as a colour. Nil when the cover
    /// has no real colour in it.
    ///
    /// - Parameter pixels: RGB triples, 0 to 1.
    static func ground(for pixels: [SIMD3<Double>]) -> SIMD3<Double>? {
        // Twelve hue buckets, weighted by how colourful each pixel is.
        var buckets = [(weight: Double, count: Double, x: Double, y: Double)](repeating: (0, 0, 0, 0), count: 12)
        for pixel in pixels {
            let high = pixel.max(), low = pixel.min(), chroma = high - low
            guard chroma > 0.12 else { continue }
            var hue: Double
            if high == pixel.x {
                hue = (pixel.y - pixel.z) / chroma
            } else if high == pixel.y {
                hue = (pixel.z - pixel.x) / chroma + 2
            } else {
                hue = (pixel.x - pixel.y) / chroma + 4
            }
            hue = (hue / 6 + 1).truncatingRemainder(dividingBy: 1)
            let index = Int(hue * 12) % 12
            buckets[index].weight += chroma
            buckets[index].count += 1
            buckets[index].x += cos(hue * 2 * .pi) * chroma
            buckets[index].y += sin(hue * 2 * .pi) * chroma
        }
        guard let best = buckets.max(by: { $0.weight < $1.weight }),
              best.weight / Double(max(pixels.count, 1)) > 0.02
        else { return nil }

        let angle = atan2(best.y, best.x)
        let hue = (angle / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
        let pure = SIMD3(hue + 1, hue + 2.0 / 3, hue + 1.0 / 3).channels {
            min(max(abs($0.truncatingRemainder(dividingBy: 1) * 6 - 3) - 1, 0), 1)
        }
        // Mostly warm paper, so a cold cover still belongs in a warm room. A vivid cover colours
        // the page more than a faded one.
        let strength = 0.16 + 0.26 * min(best.weight / best.count / 0.7, 1)
        let paper = SIMD3(0.93, 0.85, 0.70)
        var mixed = pure * strength + paper * (1 - strength)
        // Even out how bright hues look: yellow is far lighter than blue at the same strength.
        let target = 0.56
        for _ in 0..<12 {
            let luminance = Self.luminance(mixed)
            if luminance < target { mixed += (SIMD3(repeating: 1) - mixed) * 0.12 }
            if luminance > target + 0.08 { mixed *= 0.98 }
        }
        return mixed
    }

    /// WCAG relative luminance.
    static func luminance(_ colour: SIMD3<Double>) -> Double {
        let linear = colour.channels { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return linear.x * 0.2126 + linear.y * 0.7152 + linear.z * 0.0722
    }

    static func pixels(of image: CGImage, side: Int = 24) -> [SIMD3<Double>] {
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
            SIMD3(Double(data[$0]), Double(data[$0 + 1]), Double(data[$0 + 2])) / 255
        }
    }
}

private nonisolated extension SIMD3 where Scalar == Double {
    func channels(_ transform: (Double) -> Double) -> Self {
        SIMD3(transform(x), transform(y), transform(z))
    }
}

/// Resolves a book's tint and hands it to `content`. Covers without colour, and covers not
/// loaded yet, get the app's own surface colour.
struct CoverTinted<Content: View>: View {
    let book: Book
    @ViewBuilder let content: (Color) -> Content

    @State private var loaded: (url: URL, colour: Color)?

    var body: some View {
        let url = book.displayCoverURL
        let known = url.flatMap { url in
            CoverTintCache.colours[url] ?? (loaded?.url == url ? loaded?.colour : nil)
        }
        content(known ?? .surface)
            .animation(.easeOut(duration: 0.25), value: known)
            .task(id: url) {
                guard let url, CoverTintCache.colours[url] == nil,
                      let image = try? await KingfisherManager.shared.retrieveImage(with: url).image.cgImage
                else { return }
                let ground = await Task.detached { CoverTint.ground(for: CoverTint.pixels(of: image)) }.value
                let colour = ground.map { Color(red: $0.x, green: $0.y, blue: $0.z) } ?? .surface
                CoverTintCache.colours[url] = colour
                loaded = (url, colour)
            }
    }
}

private enum CoverTintCache {
    static var colours: [URL: Color] = [:]
}
