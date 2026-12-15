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

        // Iterate over each component
        for componentIndex in 0 ..< components.count {
            let component = components[componentIndex]

            // If this is the TLD, we can stop iterating
            if self.tlds.contains(component.lowercased()) {

                // We found the TLD, so the part before the TLD must be the root domain
                guard componentIndex > 0 else {
                    return nil
                }

                var rootComponents = URLComponents()
                rootComponents.scheme = scheme
                rootComponents.host = components[(componentIndex - 1) ..< components.count].joined(separator: ".")
                return rootComponents.url
            }
        }

        return nil
    }

}
