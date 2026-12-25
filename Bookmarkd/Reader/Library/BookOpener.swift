//
//  BookOpener.swift
//  Bookmarkd
//
//  Created by Aarav Gupta on 25/12/26.
//

import Foundation
import ReadiumShared
import ReadiumStreamer

/// Opens an EPUB or PDF on disk with Readium.
nonisolated enum BookOpener {
    static func open(_ url: URL) async throws -> Publication {
        guard let file = FileURL(url: url) else { throw BookImportFailure.unreadable }
        let client = DefaultHTTPClient()
        let retriever = AssetRetriever(httpClient: client)
        let opener = PublicationOpener(
            parser: DefaultPublicationParser(
                httpClient: client, assetRetriever: retriever, pdfFactory: DefaultPDFDocumentFactory()
            )
        )
        guard case let .success(asset) = await retriever.retrieve(url: file),
              case let .success(publication) = await opener.open(asset: asset, allowUserInteraction: false)
        else { throw BookImportFailure.unreadable }
        guard !publication.isRestricted else { throw BookImportFailure.copyProtected }
        return publication
    }
}
