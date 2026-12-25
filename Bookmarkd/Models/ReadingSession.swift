//
//  ReadingSession.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Foundation

/// One stretch of reading, timed by hand or by the reader.
nonisolated struct ReadingSession: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let bookID: Book.ID
    var startedAt: Date
    var duration: TimeInterval
    /// Nil when the question was skipped.
    var endPage: Int?
}

/// The session being timed right now. Only instants are kept, so the timer is right after the
/// phone was locked or the app was closed.
nonisolated struct ActiveSession: Equatable, Codable, Sendable {
    let bookID: Book.ID
    var startedAt: Date
    /// Set while the finishing questions are on screen.
    var stoppedAt: Date?

    func elapsed(at now: Date) -> TimeInterval {
        max(0, (stoppedAt ?? now).timeIntervalSince(startedAt))
    }

    /// Goes on from where it stopped, without counting the time in between.
    mutating func resume(at now: Date) {
        guard let stoppedAt else { return }
        startedAt += now.timeIntervalSince(stoppedAt)
        self.stoppedAt = nil
    }
}

extension Sequence<ReadingSession> {
    nonisolated func timeRead(on day: Date, calendar: Calendar = .current) -> TimeInterval {
        filter { calendar.isDate($0.startedAt, inSameDayAs: day) }.reduce(0) { $0 + $1.duration }
    }

    nonisolated func timeRead(in bookID: Book.ID) -> TimeInterval {
        filter { $0.bookID == bookID }.reduce(0) { $0 + $1.duration }
    }
}

extension TimeInterval {
    /// "1 hour, 5 minutes". Nil under a minute.
    nonisolated var readingTime: String? {
        guard self >= 60 else { return nil }
        return Duration.seconds((self / 60).rounded(.down) * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }
}
