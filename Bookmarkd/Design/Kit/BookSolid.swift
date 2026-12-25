//
//  BookSolid.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import SwiftUI

/// A book as a box in space: where each face lands on screen, and whether it can be seen.
///
/// Faces share one eye point, which is what makes them meet at the corners. SwiftUI's own
/// `rotation3DEffect` gives every view its own.
nonisolated struct BookSolid {
    enum Face: CaseIterable { case top, bottom, spine, pages, front, back }

    var size: CGSize
    var depth: CGFloat
    /// Radians. At zero the front cover faces the reader; positive swings its left side closer.
    var yaw: Double
    var pitch: Double
    var roll: Double
    /// How far the front cover is lifted, in radians.
    var opening: Double = 0
    /// 1 draws it flat, front on, with its pages slanting off behind: how a shelf shows books.
    /// Between the two it turns from one to the other.
    var flatness: Double = 0
    /// Where the middle of the book sits in the view.
    var centre: CGPoint
    /// How far the first page has grown to fill `screen`. Only true to shape once it faces you.
    var growth: Double = 0
    var screen: CGSize = .zero

    /// Held with the bottom left corner closest, so the spine and the foot of the pages show.
    static let restingYaw = 24 * Double.pi / 180
    static let restingPitch = 13 * Double.pi / 180
    static let restingRoll = -2.5 * Double.pi / 180

    private var eye: CGFloat { size.height * 3.6 }

    private var turn: CATransform3D {
        var result = CATransform3DMakeRotation(yaw, 0, 1, 0)
        result = CATransform3DConcat(result, CATransform3DMakeRotation(pitch, 1, 0, 0))
        return CATransform3DConcat(result, CATransform3DMakeRotation(roll, 0, 0, 1))
    }

    func faceSize(_ face: Face) -> CGSize {
        switch face {
        case .front, .back: size
        case .spine, .pages: CGSize(width: depth, height: size.height)
        case .top, .bottom: CGSize(width: size.width, height: depth)
        }
    }

    /// Carries a face from flat, centred on the origin, to its side of the box.
    private func placement(_ face: Face) -> CATransform3D {
        let (w, h, d) = (size.width / 2, size.height / 2, depth / 2)
        func place(_ angle: Double, _ x: CGFloat, _ y: CGFloat, _ move: CATransform3D) -> CATransform3D {
            CATransform3DConcat(CATransform3DMakeRotation(angle, x, y, 0), move)
        }
        switch face {
        case .front: return CATransform3DMakeTranslation(0, 0, d)
        case .back: return place(.pi, 0, 1, CATransform3DMakeTranslation(0, 0, -d))
        case .pages: return place(.pi / 2, 0, 1, CATransform3DMakeTranslation(w, 0, 0))
        case .spine: return place(-.pi / 2, 0, 1, CATransform3DMakeTranslation(-w, 0, 0))
        case .top: return place(.pi / 2, 1, 0, CATransform3DMakeTranslation(0, -h, 0))
        case .bottom: return place(-.pi / 2, 1, 0, CATransform3DMakeTranslation(0, h, 0))
        }
    }

    /// The direction a face looks once the book is turned. `z` is toward the reader.
    func normal(_ face: Face) -> SIMD3<Double> {
        let m = CATransform3DConcat(placement(face), turn)
        return SIMD3(m.m31, m.m32, m.m33)
    }

    func isVisible(_ face: Face) -> Bool { facesReader(projection(face), faceSize(face)) }

    /// Seen from behind, a face's corners run the other way round.
    private func facesReader(_ projection: ProjectionTransform, _ size: CGSize) -> Bool {
        let origin = CGPoint.zero.applying(projection)
        let across = CGPoint(x: size.width, y: 0).applying(projection)
        let down = CGPoint(x: 0, y: size.height).applying(projection)
        return (across.x - origin.x) * (down.y - origin.y) - (across.y - origin.y) * (down.x - origin.x) > 0
    }

    func projection(_ face: Face) -> ProjectionTransform {
        let flat = faceSize(face)
        return project(CATransform3DConcat(CATransform3DMakeTranslation(-flat.width / 2, -flat.height / 2, 0), placement(face)))
    }

    /// The front cover itself, which swings on the spine. `.front` is the first page under it.
    var coverProjection: ProjectionTransform {
        var hinge = CATransform3DMakeTranslation(0, -size.height / 2, 0)
        hinge = CATransform3DConcat(hinge, CATransform3DMakeRotation(-opening, 0, 1, 0))
        return project(CATransform3DConcat(hinge, CATransform3DMakeTranslation(-size.width / 2, 0, depth / 2)))
    }

    /// How much deeper a book is drawn turned than flat, where its pages are only hinted at.
    static let deepening: CGFloat = 2.6

    /// Share of the depth taken by each cover board.
    static let board: CGFloat = 0.07

    private func project(_ placed: CATransform3D) -> ProjectionTransform {
        var lens = CATransform3DIdentity
        lens.m34 = -(1 - flatness) / eye
        // The further back, the further up and right.
        var slant = CATransform3DIdentity
        let lean = flatness / Self.deepening
        (slant.m31, slant.m41) = (-lean, lean * depth / 2)
        (slant.m32, slant.m42) = (lean, -lean * depth / 2)
        let seen = CATransform3DConcat(CATransform3DConcat(CATransform3DConcat(placed, turn), slant), lens)
        // The page is this much larger than life, being nearer than the middle of the book.
        let nearness = eye / (eye - depth / 2)
        func grown(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * growth }
        let result = CATransform3DConcat(seen, CATransform3DMakeScale(
            grown(1, screen.width / (size.width * nearness)), grown(1, screen.height / (size.height * nearness)), 1
        ))
        return ProjectionTransform(CATransform3DConcat(result, CATransform3DMakeTranslation(
            grown(centre.x, screen.width / 2), grown(centre.y, screen.height / 2), 0
        )))
    }

    /// False once the cover has swung far enough to show its inside.
    var showsCoverArt: Bool { facesReader(coverProjection, size) }

    /// Where the book comes to rest when let go: the front (even) or the back (odd), whichever
    /// is nearer.
    static func restingTurn(near yaw: Double) -> Int {
        Int(((yaw - restingYaw) / .pi).rounded())
    }
}
