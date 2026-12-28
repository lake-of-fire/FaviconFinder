import Foundation
import XCTest
@testable import FaviconFinder

final class FaviconRedirectLoopTests: XCTestCase {
    private let source = URL(string: "https://origin.example.com/page")!
    private let headers: [String: String?] = [
        "Authorization": "TEST_ONLY",
        "Cookie": "TEST_ONLY",
        "Proxy-Authorization": "TEST_ONLY",
        "X-Custom-Token": "TEST_ONLY",
        "Accept-Language": "ja",
    ]

    func testHTTPAndMetaRefreshShareHeaderHistoryAndOnlyOneMetaRefreshIsFollowed() async throws {
        var requests: [(URL, [String: String?]?)] = []
        let finalBody = "<head><meta http-equiv='refresh' content='0; URL=https://other.example.com/again'></head>"
        let result = try await FaviconURLSession.documentTask(
            with: source,
            checkForMetaRefreshRedirect: true,
            httpHeaders: headers
        ) { url, sentHeaders in
            requests.append((url, sentHeaders))
            switch requests.count {
            case 1: return self.loaded(url, status: 302, location: "https://other.example.com/folder/landing")
            case 2: return self.loaded(url, body: "<head><meta http-equiv='Refresh' content='0; URL=../next'></head>")
            case 3: return self.loaded(url, status: 307, location: "https://origin.example.com/final")
            default: return self.loaded(url, body: finalBody)
            }
        }

        XCTAssertEqual(requests.map(\.0.absoluteString), [
            source.absoluteString,
            "https://other.example.com/folder/landing",
            "https://other.example.com/next",
            "https://origin.example.com/final",
        ])
        XCTAssertEqual(requests.first?.1, headers)
        for request in requests.dropFirst() {
            XCTAssertEqual(request.1, ["Accept-Language": "ja"])
        }
        XCTAssertEqual(result.url.absoluteString, "https://origin.example.com/final")
        XCTAssertEqual(result.httpHeaders, ["Accept-Language": "ja"])
        XCTAssertEqual(result.response.url?.absoluteString, "https://origin.example.com/final")
        XCTAssertEqual(result.response.requestContext?.httpHeaders, ["Accept-Language": "ja"])
        XCTAssertEqual(String(data: result.data, encoding: .utf8), finalBody)
    }

    func testHTTPFailureBodiesAreRejectedBeforeParsingOrMetaRefresh() async {
        let body = "<head><link rel='icon' href='/error-icon.png'><meta http-equiv='refresh' content='0; URL=/retry'></head>"
        for status in [101, 300, 301, 302, 303, 304, 307, 308, 400, 401, 403, 404, 429, 500, 503] {
            var requests = 0
            do {
                _ = try await FaviconURLSession.documentTask(
                    with: source,
                    checkForMetaRefreshRedirect: true,
                    httpHeaders: headers
                ) { url, _ in
                    requests += 1
                    return self.loaded(url, status: status, body: body)
                }
                XCTFail("HTTP \(status) must not be admitted")
            } catch {
                XCTAssertEqual((error as? FaviconURLSession.HTTPStatusError)?.statusCode, status, "HTTP \(status)")
            }
            XCTAssertEqual(requests, 1, "HTTP \(status) must not trigger meta refresh")
        }
    }

    func testRedirectLoopStopsAtTenHops() async {
        var count = 0
        do {
            _ = try await FaviconURLSession.documentTask(
                with: source,
                checkForMetaRefreshRedirect: false,
                httpHeaders: headers
            ) { url, _ in
                count += 1
                return self.loaded(url, status: 302, location: "/hop-\(count)")
            }
            XCTFail("Expected redirect limit error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .httpTooManyRedirects)
        }
        XCTAssertEqual(count, FaviconRequestPolicy.maximumRedirects + 1)
    }

    func testUnsafeRedirectLocationsAreRejected() async {
        for location in [
            "file:///etc/passwd",
            "data:text/html,hi",
            "javascript:alert(1)",
            "https://user:pass@origin.example.com/x",
            "https://origin.example.com/bad\\path",
            "https://origin.example.com/ctrl\npath",
        ] {
            do {
                _ = try await FaviconURLSession.documentTask(
                    with: source,
                    checkForMetaRefreshRedirect: false,
                    httpHeaders: nil
                ) { url, _ in
                    self.loaded(url, status: 302, location: location)
                }
                XCTFail("Expected unsafe location to be rejected: \(location)")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .unsupportedURL, location)
            }
        }
    }

    func testDocumentTaskPreservesFinalURLWhenTransportOmitsResponseURL() async throws {
        var count = 0
        let result = try await FaviconURLSession.documentTask(
            with: source,
            checkForMetaRefreshRedirect: false,
            httpHeaders: headers
        ) { url, _ in
            count += 1
            if count == 1 {
                return self.loaded(url, status: 302, location: "https://other.example.com/dir/page", omitURL: true)
            }
            return self.loaded(url, omitURL: true)
        }
        XCTAssertEqual(result.url.absoluteString, "https://other.example.com/dir/page")
        XCTAssertEqual(result.response.url?.absoluteString, "https://other.example.com/dir/page")
        XCTAssertEqual(result.httpHeaders, ["Accept-Language": "ja"])
    }

    func testCancellationDuringLoadCannotPublishAResponse() async {
        let source = self.source
        let cancelled = await Task {
            do {
                _ = try await FaviconURLSession.dataTask(
                    with: source,
                    checkForMetaRefreshRedirect: false,
                    httpHeaders: nil
                ) { _, _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw URLError(.cancelled)
                }
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }.value
        XCTAssertTrue(cancelled)
    }

    private func loaded(
        _ url: URL,
        status: Int = 200,
        location: String? = nil,
        body: String = "icon",
        omitURL: Bool = false
    ) -> FaviconURLSession.LoadedResponse {
        let response = Response(
            data: Data(body.utf8),
            url: omitURL ? nil : url,
            textEncoding: .utf8
        )
        return .init(response: response, statusCode: status, location: location)
    }
}
