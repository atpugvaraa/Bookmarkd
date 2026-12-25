//
//  BookStorage.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Foundation

/// Where imported books live: Application Support, so they are backed up and never purged.
nonisolated enum BookStorage {
    static let coverScheme = "bookmarkd-cover"

    static var directory: URL {
        URL.applicationSupportDirectory.appending(component: "Books", directoryHint: .isDirectory)
    }

    static func url(for fileName: String) -> URL {
        directory.appending(component: fileName)
    }

    static func coverURL(for fileName: String) -> URL? {
        URL(string: "\(coverScheme):///\(fileName)")
    }
}
