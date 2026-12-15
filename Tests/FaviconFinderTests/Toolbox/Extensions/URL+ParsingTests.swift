//
//  FaviconFinderTests.swift
//  FaviconFinderTests
//
//  Created by William Lumley on 16/10/19.
//  Copyright © 2019 William Lumley. All rights reserved.
//

import FaviconFinder
import Foundation
import Testing

struct URLParsingTests {

    let gmailUrl  = URL(string: "https://mail.google.com")!
    let googleUrl = URL(string: "https://google.com")!

    let appleAuUrl = URL(string: "https://apple.com/au")!
    let appleUrl   = URL(string: "https://apple.com")!

    @Test("URL Without Subdomains")
    func urlWithoutSubdomains() {
        guard let strippedGmailUrl = self.gmailUrl.urlWithoutSubdomains else {
            Issue.record("\(self.gmailUrl) without subdomains returned nil.")
            return
        }

        #expect(strippedGmailUrl == self.googleUrl)
    }

    @Test("Test AbsoluteString Without Scheme")
    func absoluteStringWithoutScheme() {
        guard let appleAuUrlWithoutScheme = self.appleAuUrl.absoluteStringWithoutScheme else {
            Issue.record("\(self.appleAuUrl) without subdomains returned nil.")
            return
        }

        #expect(appleAuUrlWithoutScheme == "apple.com/au")
    }

    @Test("Preserves hosts containing scheme substrings")
    func preservesHostsContainingSchemeSubstrings() throws {
        let httpHostURL = try #require(URL(string: "http://sub.httpbin.org/http/get"))
        #expect(httpHostURL.absoluteStringWithoutScheme == "sub.httpbin.org/http/get")
        #expect(httpHostURL.urlWithoutSubdomains == URL(string: "http://httpbin.org"))

        let httpsHostURL = try #require(URL(string: "https://www.https.com/https/path"))
        #expect(httpsHostURL.absoluteStringWithoutScheme == "www.https.com/https/path")
        #expect(httpsHostURL.urlWithoutSubdomains == URL(string: "https://https.com"))
    }

    @Test("Joins multi-part and repeated TLD components cleanly")
    func joinsMultiPartAndRepeatedTLDComponents() throws {
        let auURL = try #require(URL(string: "https://sub.example.com.au/page"))
        #expect(auURL.urlWithoutSubdomains == URL(string: "https://example.com.au"))

        let repeatedTLDURL = try #require(URL(string: "https://sub.example.com.com/page"))
        #expect(repeatedTLDURL.urlWithoutSubdomains == URL(string: "https://example.com.com"))
    }
}
