//
//  FaviconURLSession.swift
//  FaviconFinder
//
//  Created by William Lumley on 5/3/2022.
//

#if os(Linux)
import AsyncHTTPClient
import FoundationNetworking
import NIOCore
import NIOFoundationCompat
import NIOHTTP1
#endif

import Foundation
import SwiftSoup

/// The `FaviconURLSession` class wraps `URLSession` to provide consistent behavior for downloading favicons,
/// with support for handling meta-refresh redirects and bridging async functionality
/// for both Apple and Linux platforms.
///
/// - Why a wrapper around `URLSession`?
///   1. **Meta-refresh redirects**: `URLSession` does not handle meta-refresh redirects. This wrapper ensures
///      such redirects are handled appropriately, allowing the caller to ignore such details.
///   2. **Cross-platform support**: On Linux, `FoundationNetworking` doesn't support async/await functionality.
///      This wrapper handles the differences between Apple and Linux platforms, abstracting away the complexity
///      for the caller.
///
/// The `dataTask` function supports HTTP headers and optional checking for meta-refresh redirects.
///
/// - Parameters:
///   - url: The URL to send the request to.
///   - checkForMetaRefreshRedirect: A Boolean indicating whether to check for meta-refresh redirects in the HTML.
///     Defaults to `false`.
///   - httpHeaders: Optional HTTP headers to include in the request.
///
final class FaviconURLSession {

    /// Keep response bodies bounded consistently on Apple and Linux.
    static let maximumResponseBytes = FaviconRequestPolicy.maximumResponseBytes

    private static let redirectStatusCodes: Set<Int> = [301, 302, 303, 307, 308]

    struct HTTPStatusError: Error, Sendable {
        let statusCode: Int
    }

    struct LoadedResponse {
        let response: Response
        /// `nil` indicates a non-HTTP `URLResponse` (preserved on Apple platforms).
        let statusCode: Int?
        let location: String?
    }

    /// Relative resources and their headers belong to the final document, not
    /// to the original URL/configuration from before its redirects.
    struct DocumentResponse {
        let response: Response
        let url: URL
        let httpHeaders: [String: String?]?
        var data: Data { response.data }
        var textEncoding: String.Encoding { response.textEncoding }
    }

    typealias Load = (URL, [String: String?]?) async throws -> LoadedResponse

    /// Downloads data from the provided URL, optionally checking for meta-refresh redirects
    /// and handling cross-platform differences between Apple and Linux.
    ///
    /// - Parameters:
    ///   - url: The URL from which to download the data.
    ///   - checkForMetaRefreshRedirect: A Boolean indicating whether to check for
    ///   meta-refresh redirects in the response.
    ///     Defaults to `false`.
    ///   - httpHeaders: Optional dictionary of HTTP headers to include in the request.
    ///     The keys represent header field names, and the values are their respective values.
    ///
    /// - Returns: A `Response` object containing the data and headers of the response.
    ///
    /// - Throws: Throws if the network request fails or if meta-refresh redirect processing fails.
    ///
    static func dataTask(
        with url: URL,
        checkForMetaRefreshRedirect: Bool = false,
        httpHeaders: [String: String?]? = nil
    ) async throws -> Response {
        try await documentTask(
            with: url,
            checkForMetaRefreshRedirect: checkForMetaRefreshRedirect,
            httpHeaders: httpHeaders
        ).response
    }

    static func documentTask(
        with url: URL,
        checkForMetaRefreshRedirect: Bool = false,
        httpHeaders: [String: String?]? = nil
    ) async throws -> DocumentResponse {
#if os(Linux)
        // One owned client for the entire chain, retaining connection reuse.
        let client = HTTPClient(
            eventLoopGroupProvider: .singleton,
            configuration: .init(redirectConfiguration: .disallow)
        )
        do {
            let result = try await documentTask(
                with: url,
                checkForMetaRefreshRedirect: checkForMetaRefreshRedirect,
                httpHeaders: httpHeaders
            ) { url, headers in
                try await linuxLoad(url, headers, client: client)
            }
            try? await client.shutdown()
            return result
        } catch {
            try? await client.shutdown()
            throw error
        }
#else
        return try await documentTask(
            with: url,
            checkForMetaRefreshRedirect: checkForMetaRefreshRedirect,
            httpHeaders: httpHeaders,
            load: appleLoad
        )
#endif
    }

    /// Per-call seams for deterministic tests, without mutable global hooks.
    static func dataTask(
        with url: URL,
        checkForMetaRefreshRedirect: Bool,
        httpHeaders: [String: String?]?,
        load: Load
    ) async throws -> Response {
        try await documentTask(
            with: url,
            checkForMetaRefreshRedirect: checkForMetaRefreshRedirect,
            httpHeaders: httpHeaders,
            load: load
        ).response
    }

    static func documentTask(
        with url: URL,
        checkForMetaRefreshRedirect: Bool,
        httpHeaders: [String: String?]?,
        load: Load
    ) async throws -> DocumentResponse {
        var state = try FaviconRedirectState(url: url, httpHeaders: httpHeaders)
        var mayFollowMetaRefresh = checkForMetaRefreshRedirect
        while true {
            try Task.checkCancellation()
            let loaded: LoadedResponse
            do {
                loaded = try await load(state.url, state.httpHeaders)
            } catch {
                try Task.checkCancellation()
                throw error
            }
            try Task.checkCancellation()
            if let statusCode = loaded.statusCode {
                if Self.redirectStatusCodes.contains(statusCode), let location = loaded.location {
                    guard let destination = FaviconRequestPolicy.redirectURL(location, relativeTo: state.url) else {
                        throw URLError(.unsupportedURL)
                    }
                    try state.follow(destination)
                    continue
                }
                // Error pages can contain valid icon links, manifest JSON, or even
                // image bytes. They must not become successful favicon discoveries.
                try Self.requireSuccessfulHTTPStatus(statusCode)
            }
            if mayFollowMetaRefresh,
               let text = String(data: loaded.response.data, encoding: loaded.response.textEncoding),
               let html = try? SwiftSoup.parse(text),
               let destination = try metaRefreshURL(in: html, relativeTo: state.url) {
                mayFollowMetaRefresh = false
                try state.follow(destination)
                continue
            }
            let finalURL = loaded.response.url ?? state.url
            let finalResponse = Response(
                data: loaded.response.data,
                url: finalURL,
                textEncoding: loaded.response.textEncoding,
                requestContext: .init(httpHeaders: state.httpHeaders)
            )
            return DocumentResponse(
                response: finalResponse,
                url: finalURL,
                httpHeaders: state.httpHeaders
            )
        }
    }

}

// MARK: - Private

private extension FaviconURLSession {

    static func requireSuccessfulHTTPStatus(_ statusCode: Int?) throws {
        try Task.checkCancellation()
        if let statusCode, !(200..<300).contains(statusCode) {
            throw HTTPStatusError(statusCode: statusCode)
        }
    }

#if os(Linux)

    static func linuxLoad(
        _ url: URL,
        _ httpHeaders: [String: String?]?,
        client: HTTPClient
    ) async throws -> LoadedResponse {
        // Convert headers to HTTPHeaders
        var headers = HTTPHeaders()
        if let httpHeaders = httpHeaders {
            for (key, value) in httpHeaders {
                if let value {
                    headers.add(name: key, value: value)
                }
            }
        }

        // Create the request
        var request = HTTPClientRequest(url: url.absoluteString)
        request.method = .GET
        request.headers = headers

        try Task.checkCancellation()
        let response = try await client.execute(request, timeout: .seconds(15))
        let statusCode = Int(response.status.code)
        let location = response.headers.first(name: "location")
        if Self.redirectStatusCodes.contains(statusCode) {
            try Task.checkCancellation()
            return LoadedResponse(
                response: Response(data: Data(), url: url),
                statusCode: statusCode,
                location: location
            )
        }
        // Validate final response headers before accepting its body.
        try Self.requireSuccessfulHTTPStatus(statusCode)
        let byteBuffer = try await response.body.collect(upTo: FaviconURLSession.maximumResponseBytes)
        try Task.checkCancellation()
        let parsed = Response((Data(buffer: byteBuffer), response.headers))
        return LoadedResponse(
            response: Response(data: parsed.data, url: url, textEncoding: parsed.textEncoding),
            statusCode: statusCode,
            location: location
        )
    }

#else

    static func appleLoad(
        _ url: URL,
        _ httpHeaders: [String: String?]?
    ) async throws -> LoadedResponse {
        var request = URLRequest(url: url)
        Self.addHeaders(httpHeaders, to: &request)

        let (data, urlResponse) = try await Self.boundedData(for: request, allowRedirectStatus: true)
        let httpResponse = urlResponse as? HTTPURLResponse
        return LoadedResponse(
            response: Response((data, urlResponse)),
            statusCode: httpResponse?.statusCode,
            location: httpResponse?.value(forHTTPHeaderField: "Location")
        )
    }

    static func addHeaders(_ httpHeaders: [String: String?]?, to request: inout URLRequest) {
        guard let httpHeaders else {
            return
        }
        for (key, value) in httpHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
    }

    private final class NoAutomaticRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

#endif

}

extension FaviconURLSession {

#if !os(Linux)
    /// URLSession's `data(for:)` buffers an unbounded response. AsyncBytes lets us stop after the same limit
    /// used by the Linux implementation, while retaining the response metadata needed for text decoding.
    static func boundedData(
        for request: URLRequest,
        session: URLSession = .shared,
        allowRedirectStatus: Bool = false
    ) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request, delegate: NoAutomaticRedirects())
        let task = bytes.task
        return try await withTaskCancellationHandler {
            do {
                let statusCode = (response as? HTTPURLResponse)?.statusCode
                if allowRedirectStatus, let statusCode,
                   Self.redirectStatusCodes.contains(statusCode) {
                    task.cancel()
                    try Task.checkCancellation()
                    return (Data(), response)
                }
                // Refuse non-success HTTP responses before decoding or waiting
                // on their bodies. Non-HTTP responses retain the size limit.
                try Self.requireSuccessfulHTTPStatus(statusCode)
                let data = try await FaviconRequestPolicy.collect(bytes)
                task.cancel()
                try Task.checkCancellation()
                return (data, response)
            } catch {
                task.cancel()
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            task.cancel()
        }
    }
#endif

    /// Retain the headers of this actual request after filtering its visible
    /// response origin. Explicit meta refresh can then carry that evidence to
    /// later manifest/icon requests without resurrecting configuration headers.
    static func preservingRequestHeaders(
        in response: Response,
        sentTo requestURL: URL,
        httpHeaders: [String: String?]?
    ) -> Response {
        let surviving = headersForMetaRefreshRedirect(
            httpHeaders, from: requestURL, to: response.url ?? requestURL
        )
        return Response(
            data: response.data, url: response.url, textEncoding: response.textEncoding,
            requestContext: .init(httpHeaders: surviving)
        )
    }

    static func headersForMetaRefreshRedirect(
        _ headers: [String: String?]?,
        from sourceURL: URL,
        to destinationURL: URL,
        responseURL: URL? = nil
    ) -> [String: String?]? {
        // Credentials stripped by an HTTP redirect must not be restored by meta refresh.
        let surviving = FaviconRequestPolicy.headers(
            headers, from: sourceURL, to: responseURL ?? sourceURL
        )
        return FaviconRequestPolicy.headers(
            surviving, from: responseURL ?? sourceURL, to: destinationURL
        )
    }

    /// Parses and resolves a meta refresh URL using URL's RFC 3986 relative URL rules.
    /// Kept internal so the URL semantics can be tested without making a network request.
    static func metaRefreshURL(in html: Document, relativeTo baseURL: URL) throws -> URL? {
        guard let head = html.head() else { return nil }
        for element in try head.getElementsByAttribute("http-equiv") {
            if try element.attr("http-equiv")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare("refresh") == .orderedSame {
                return FaviconRequestPolicy.metaRefreshURL(
                    content: try element.attr("content"),
                    relativeTo: baseURL
                )
            }
        }
        return nil
    }
}
