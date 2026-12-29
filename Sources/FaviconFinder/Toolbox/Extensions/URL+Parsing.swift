//
//  URL+Parsing.swift
//  FaviconFinder
//
//  Created by William Lumley on 16/10/19.
//  Copyright © 2019 William Lumley. All rights reserved.
//

import Foundation

/// An extension to `URL` that provides utilities for manipulating and parsing URLs,
/// such as removing subdomains, stripping the scheme, and defining recognized TLDs.
///
extension URL {

    /// A list of possible domain components that we recognize as TLDs (top-level domains).
    ///
    /// These are used when attempting to extract the root domain from a URL.
    /// - Returns: An array of TLD strings.
    ///
    public var tlds: [String] {
        return [
            "com",
            "com.au",
            "net",
            "org"
        ]
    }

    /// Removes the URL scheme (e.g., "https") from the URL string, leaving the rest of the URL intact.
    ///
    /// - Returns: A string representing the URL without its scheme, or `nil` if the scheme doesn't exist.
    ///
    /// - Example:
    ///   ```swift
    ///   let url = URL(string: "https://example.com/path")!
    ///   let stripped = url.absoluteStringWithoutScheme
    ///   // stripped is "example.com/path"
    ///   ```
    public var absoluteStringWithoutScheme: String? {
        guard let scheme = self.scheme else {
            return nil
        }

        let urlStr = self.absoluteString
        let schemeDelimiter = "\(scheme)://"
        if let range = urlStr.range(of: schemeDelimiter, options: [.anchored, .caseInsensitive]) {
            return String(urlStr[range.upperBound...])
        }

        let schemeColon = "\(scheme):"
        if let range = urlStr.range(of: schemeColon, options: [.anchored, .caseInsensitive]) {
            return String(urlStr[range.upperBound...])
        }

        return urlStr
    }

    /// Attempts to create a new URL by removing the subdomains from the current URL.
    ///
    /// For example, `https://emailer.netflix.com/foobar` would become `https://netflix.com`.
    ///
    /// - Returns: A new URL without subdomains, or `nil` if it couldn't be generated.
    ///
    /// - Example:
    ///   ```swift
    ///   let url = URL(string: "https://subdomain.example.com")!
    ///   let rootUrl = url.urlWithoutSubdomains
    ///   // rootUrl is "https://example.com"
    ///   ```
    ///   
    public var urlWithoutSubdomains: URL? {
        guard let scheme = self.scheme, !scheme.isEmpty,
              let host = URLComponents(url: self, resolvingAgainstBaseURL: false)?.host ?? self.host,
              !host.isEmpty else {
            return nil
        }

        // Break up our host into components using '.' as the delimiter
        let components = host.components(separatedBy: ".")
        let lowercased = components.map { $0.lowercased() }
        let tldSet = Set(self.tlds.map { $0.lowercased() })
        let maxTLDParts = max(1, self.tlds.map { $0.split(separator: ".").count }.max() ?? 1)

        var cursor = components.count
        var tldStartIndex = components.count
        while cursor > 0 {
            var matchedLength: Int?
            let maxLen = min(maxTLDParts, cursor)
            for len in stride(from: maxLen, through: 1, by: -1) {
                let candidate = lowercased[(cursor - len)..<cursor].joined(separator: ".")
                if tldSet.contains(candidate) {
                    matchedLength = len
                    break
                }
            }
            guard let matchedLength else { break }
            cursor -= matchedLength
            tldStartIndex = cursor
        }

        guard tldStartIndex > 0 && tldStartIndex < components.count else {
            return nil
        }

        var rootComponents = URLComponents()
        rootComponents.scheme = scheme
        rootComponents.host = components[(tldStartIndex - 1)..<components.count].joined(separator: ".")
        return rootComponents.url
    }

}
