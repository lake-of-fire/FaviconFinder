import Foundation
import SwiftSoup
import XCTest
@testable import FaviconFinder

final class Wave14FaviconFinderRegressionTests: XCTestCase {
    private let tinyPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg=="
    )!

    func testF1DownloadPropagatesCancellationError() async {
        let iconURL = FaviconURL(
            source: URL(string: "https://example.invalid/favicon.ico")!,
            format: .ico,
            sourceType: .ico
        )

        let singleTask = Task { () throws -> Favicon in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await iconURL.download()
        }
        do {
            _ = try await singleTask.value
            XCTFail("Expected CancellationError for single download")
        } catch is CancellationError {
            // Expected
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }

        let batchTask = Task { () throws -> [Favicon] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await [iconURL, iconURL].download()
        }
        do {
            _ = try await batchTask.value
            XCTFail("Expected CancellationError for batch download")
        } catch is CancellationError {
            // Expected
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    func testF2ICOFinderPreservesRedirectFinalURLAndHeadersAndAvoidsDuplicateRootFetch() async throws {
        let source = URL(string: "https://origin.example.com/page")!
        let redirected = URL(string: "https://cdn.other.example/real-icon.png")!
        let headers: [String: String?] = [
            "Authorization": "Bearer secret",
            "Cookie": "sid=1",
            "Accept-Language": "ja",
        ]
        var requestedURLs = [URL]()
        let finder = ICOFaviconFinder(
            url: source,
            transport: { destination, _, outgoingHeaders in
                requestedURLs.append(destination)
                return Response(
                    data: self.tinyPNG,
                    url: redirected,
                    requestContext: .init(httpHeaders: outgoingHeaders)
                )
            },
            configuration: .init(checkForMetaRefreshRedirect: true, httpHeaders: headers)
        )
        let found = try await finder.find()
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].source, redirected)
        XCTAssertEqual(found[0].source.baseURL, nil)
        XCTAssertEqual(found[0].httpHeaders, ["Accept-Language": "ja"])
        XCTAssertEqual(requestedURLs, [URL(string: "https://origin.example.com/favicon.ico")!])

        // Root domain returning non-image must only be fetched once (no duplicate fallback).
        var rootRequests = 0
        let rootSource = URL(string: "https://example.com/page")!
        let missingFinder = ICOFaviconFinder(
            url: rootSource,
            transport: { destination, _, _ in
                rootRequests += 1
                return Response(data: Data("not an image".utf8), url: destination)
            },
            configuration: .init()
        )
        do {
            _ = try await missingFinder.find()
            XCTFail("Expected failedToFindFavicon")
        } catch FaviconError.failedToFindFavicon {
            XCTAssertEqual(rootRequests, 1)
        }
    }

    func testF3HTMLMetasIgnoresNonMetaFormatsMatchesCaseInsensitivelyAndTrimsSizeParams() async throws {
        let pageURL = URL(string: "https://example.com/article")!
        let html = """
        <html><head>
          <meta name="icon" content="true">
          <meta name="ico" content="none">
          <meta name="apple-touch-icon" content="false">
          <meta name="Thumbnail" content=" https://example.com/thumb.png?width=120&height=90 ">
          <meta property="OG:IMAGE" content="/og.png">
        </head></html>
        """
        let document = try SwiftSoup.parse(html)
        let finder = HTMLFaviconFinder(
            url: pageURL,
            configuration: .init(prefetchedHTML: document, acceptHeaderImage: true)
        )
        let found = try await finder.find()

        XCTAssertEqual(found.count, 2)
        let thumb = try XCTUnwrap(found.first(where: { $0.format == .metaThumbnail }))
        XCTAssertEqual(thumb.source, URL(string: "https://example.com/thumb.png?width=120&height=90")!)
        XCTAssertEqual(thumb.size?.width, 120)
        XCTAssertEqual(thumb.size?.height, 90)

        let og = try XCTUnwrap(found.first(where: { $0.format == .metaOpenGraphImage }))
        XCTAssertEqual(og.source, URL(string: "https://example.com/og.png")!)
    }

    func testF4ResponseContentTypeCharsetParsingHandlesCaseQuotesAndExtraParameters() {
        XCTAssertEqual(Response.textEncoding(forContentType: "text/html; charset=Shift_JIS"), .shiftJIS)
        XCTAssertEqual(Response.textEncoding(forContentType: "text/html; charset=\"ISO-8859-1\""), .isoLatin1)
        XCTAssertEqual(Response.textEncoding(forContentType: "text/html; CHARSET='euc-jp'; boundary=abc"), .japaneseEUC)
        XCTAssertEqual(Response.textEncoding(forContentType: "text/html"), .utf8)
    }
}
