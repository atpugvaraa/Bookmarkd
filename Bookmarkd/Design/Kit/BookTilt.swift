//
//  BookTilt.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import CoreMotion
import SwiftUI

/// How far the phone has been tilted lately, for the book on screen to answer.
///
/// Built from the gyroscope's turning speed rather than the phone's position, so however you
/// hold the phone is level, and the book eases back once you settle.
@Observable
final class BookTilt {
    static let shared = BookTilt()

    private(set) var angles = Angles()

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var latest = Angles()
    @ObservationIgnored private var lastTime: TimeInterval?
    /// Books on screen that want it. The sensor is off whenever this is zero.
    @ObservationIgnored private var watchers = 0

    nonisolated struct Angles: Equatable, Sendable {
        /// Radians, added to the book's own.
        var yaw = 0.0
        var pitch = 0.0

        static let maximumYaw = 0.34, maximumPitch = 0.24
        /// Seconds for a held tilt to fade to about a third.
        static let settling = 5.0

        /// The book turns with the phone, further than the phone did, as if you held the book itself.
        ///
        /// - Parameters:
        ///   - across: turning speed about the screen's sideways axis, radians a second.
        ///   - up: turning speed about the screen's upright axis.
        mutating func turn(across: Double, up: Double, seconds: Double) {
            let fade = exp(-seconds / Self.settling)
            yaw = min(max(yaw * fade + up * seconds, -Self.maximumYaw), Self.maximumYaw)
            pitch = min(max(pitch * fade - across * seconds, -Self.maximumPitch), Self.maximumPitch)
        }
    }

    func start() {
        watchers += 1
        guard watchers == 1, motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
            guard let sample else { return }
            let rate = sample.rotationRate, time = sample.timestamp
            MainActor.assumeIsolated { self?.receive(x: rate.x, y: rate.y, at: time) }
        }
    }

    func stop() {
        watchers = max(watchers - 1, 0)
        guard watchers == 0 else { return }
        motion.stopDeviceMotionUpdates()
        lastTime = nil
    }

    private func receive(x: Double, y: Double, at time: TimeInterval) {
        defer { lastTime = time }
        // A gap means the app was away. Start again from here.
        guard let lastTime, time - lastTime < 0.25 else { return }

        // The sensor is fixed to the phone; the book is upright on the screen.
        let orientation = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.interfaceOrientation }.first
        let (across, up) = switch orientation {
        case .landscapeRight: (-y, x)
        case .landscapeLeft: (y, -x)
        case .portraitUpsideDown: (-x, -y)
        default: (x, y)
        }
        latest.turn(across: across, up: up, seconds: time - lastTime)
        // Too small to see, and redrawing for it would cost battery.
        if abs(latest.yaw - angles.yaw) + abs(latest.pitch - angles.pitch) > 0.0015 { angles = latest }
    }
}
