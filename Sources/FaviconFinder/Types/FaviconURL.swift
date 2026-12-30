//
//  FaviconURL.swift
//  Pods
//
//  Created by William Lumley on 26/5/21.
//

import Foundation

/// `FaviconURL` represents a URL where a favicon can be found, along with its associated
/// metadata like format, size, and source type.
public struct FaviconURL: Equatable, Sendable {

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source
            && lhs.format == rhs.format
            && lhs.sourceType == rhs.sourceType
            && lhs.size == rhs.size
    }

    // MARK: - Properties

    /// The url of the .ico or HTML page, of where the favicon was found
    public let source: URL

    /// The type of favicon we extracted
    public let format: FaviconFormatType

    /// The source type of the favicon we extracted
    public let sourceType: FaviconSourceType

    /// If the icon metadata tells us the size, we'll store it here
    public let size: FaviconSize?

    /// Headers used to discover this icon are also required when downloading
    /// the final image (for example, an authorization or custom user-agent).
    let httpHeaders: [String: String?]?

    // MARK: - Lifecycle

    /// Initializes a `FaviconURL` with the specified parameters.
    ///
    /// - Parameters:
    ///   - source: The URL where the favicon is located.
    ///   - format: The format of the favicon.
    ///   - sourceType: The type of source where the favicon was found.
    ///   - size: The size of the favicon, if known.
    ///
    public init(
        source: URL,
        format: FaviconFormatType,
        sourceType: FaviconSourceType,
        size: FaviconSize? = nil,
        httpHeaders: [String: String?]? = nil
    ) {
        self.source = source
        self.format = format
        self.sourceType = sourceType
        self.size = size
        self.httpHeaders = httpHeaders
    }

    /// Initializes a `FaviconURL` using an HTML size tag to infer the favicon size.
    ///
    /// - Parameters:
    ///   - source: The URL where the favicon is located.
    ///   - format: The format of the favicon.
    ///   - sourceType: The type of source where the favicon was found.
    ///   - htmlSizeTag: The size tag extracted from HTML metadata, formatted as "120x120" or "16x16 180x180".
    ///
    public init(
        source: URL,
        format: FaviconFormatType,
        sourceType: FaviconSourceType,
        htmlSizeTag: String?,
        httpHeaders: [String: String?]? = nil
    ) {
        self.source = source
        self.format = format
        self.sourceType = sourceType
        self.size = Self.inferredSize(from: htmlSizeTag)
        self.httpHeaders = httpHeaders
    }

}

// MARK: - Public

public extension FaviconURL {

    /// Downloads the favicon at the `source` URL and creates a `Favicon` instance with the downloaded data.
    ///
    /// - Returns: A `Favicon` containing the downloaded image data.
    ///
    /// - Throws: `FaviconError.failedToDownloadFavicon` if the download fails.
    ///
    func download() async throws -> Favicon {
        try Task.checkCancellation()
        do {
            return try await Favicon(url: self)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw FaviconError.failedToDownloadFavicon
        }
    }

}

// MARK: - Private

private extension FaviconURL {

    /// Infers the largest numeric size from an HTML size tag (e.g., "16x16 180x180").
    ///
    /// - Parameter htmlTag: A string representing the size from an HTML tag.
    /// - Returns: A `FaviconSize` instance representing the dimensions, or `nil` if parsing fails.
    ///
    static func inferredSize(from htmlTag: String?) -> FaviconSize? {
        guard let htmlTag else {
            return nil
        }

        // HTML sizes are ASCII-whitespace-separated tokens. Keep the largest
        // usable numeric size; "any" has no numeric dimensions to rank.
        return htmlTag.unicodeScalars.split(whereSeparator: {
            [9, 10, 12, 13, 32].contains($0.value)
        }).compactMap { token -> FaviconSize? in
            let components = token.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "x" || $0 == "X" })
            guard components.count == 2,
                  let width = Double(String(String.UnicodeScalarView(components[0]))),
                  let height = Double(String(String.UnicodeScalarView(components[1]))),
                  width > 0, height > 0, width.isFinite, height.isFinite,
                  (width * height).isFinite else { return nil }
            return FaviconSize(width: width, height: height)
        }.max(by: { $0.dimension < $1.dimension })
    }

}

// MARK: - [FaviconURL]

public extension Array where Element == FaviconURL {

    /// Will iterate over each `FaviconURL` and analyse the `inferredSize`, and returns
    /// the largest one.
    ///
    /// Notably, calling `largest()` on an array of `FaviconURL` instead of on an array of
    /// `Favicon` means you can extrapolate the largest image without having to download all of them.
    /// This comes with the drawbacks of
    ///     1. Only being able to use this function appropriately if the source has set the sizeTags, either in the
    ///       HTML or the WebApplicationManifestFile.
    ///     2. Not being 100% certain, as the size in the sizeTags and the actual true size may be different due
    ///       to the source being configured incorrectly.
    ///
    /// However there are plently of use cases where these drawbacks are worth it to get the largest image without
    /// having to download them all, so here we are.
    ///
    /// - Returns: A `FaviconURL` from the array of `FaviconURL`s that we deem to be the largest.
    ///
    func largest() async throws -> FaviconURL {
        let largestFavicon = self
            // Return true  if `a` is less than `b`
            // Return false if `b` is less than `a`
            .max { faviconA, faviconB in
                switch (faviconA.size?.dimension, faviconB.size?.dimension) {
                case (let dimensionA?, let dimensionB?):
                    return dimensionA < dimensionB
                case (nil, .some):
                    return true
                case (.some, nil), (nil, nil):
                    return false
                }
            }

        guard let largestFavicon else {
            throw FaviconError.failedToFindFavicon
        }
        return largestFavicon
    }

    /// Will iterate over each `FaviconURL` and analyse the `inferredSize`, and returns
    /// the smallest one.
    ///
    /// Notably, calling `smallest()` on an array of `FaviconURL` instead of on an array of
    /// `Favicon` means you can extrapolate the smallest image without having to download all of them.
    /// This comes with the drawbacks of
    ///     1. Only being able to use this function appropriately if the source has set the sizeTags, either in the
    ///       HTML or the WebApplicationManifestFile.
    ///     2. Not being 100% certain, as the size in the sizeTags and the actual true size may be different due
    ///       to the source being configured incorrectly.
    ///
    /// However there are plently of use cases where these drawbacks are worth it to get the smallest image without
    /// having to download them all, so here we are.
    ///
    /// - Returns: A `FaviconURL` from the array of `FaviconURL`s that we deem to be the smallest.
    ///
    func smallest() async throws -> FaviconURL {
        let smallestFavicon = self
            // Return true  if `a` is less than `b`
            // Return false if `b` is less than `a`
            .max { faviconA, faviconB in
                switch (faviconA.size?.dimension, faviconB.size?.dimension) {
                case (let dimensionA?, let dimensionB?):
                    return dimensionA > dimensionB
                case (nil, .some):
                    return true
                case (.some, nil), (nil, nil):
                    return false
                }
            }

        guard let smallestFavicon else {
            throw FaviconError.failedToFindFavicon
        }
        return smallestFavicon

    }

    /// Will iterate over each FaviconURL in our array, and initiate
    /// a `Favicon` instance after downloading the image data
    /// at the source specified by the FaviconURL.
    ///
    /// - Returns: An array of `Favicon`, each containing the downloaded image data.
    ///
    func download() async throws -> [Favicon] {
        var favicons = [Favicon]()
        for url in self {
            try Task.checkCancellation()
            do {
                let favicon = try await Favicon(url: url)
                favicons.append(favicon)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                continue
            }
        }

        return favicons
    }

}
