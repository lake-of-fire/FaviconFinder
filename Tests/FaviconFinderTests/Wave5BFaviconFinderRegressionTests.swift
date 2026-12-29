import Foundation
import Testing
@testable import FaviconFinder

@Suite("Wave 5B FaviconFinder Regressions")
struct Wave5BFaviconFinderRegressionTests {
    @Test("urlWithoutSubdomains scans trailing TLDs right-to-left")
    func urlWithoutSubdomainsMatchesTrailingTLD() throws {
        #expect(try #require(URL(string: "https://net.example.com/page")).urlWithoutSubdomains == URL(string: "https://example.com"))
        #expect(try #require(URL(string: "https://sub.net.example.com/page")).urlWithoutSubdomains == URL(string: "https://example.com"))
        #expect(try #require(URL(string: "https://org.site.com.au/page")).urlWithoutSubdomains == URL(string: "https://site.com.au"))
        #expect(try #require(URL(string: "https://com/page")).urlWithoutSubdomains == nil)
        #expect(try #require(URL(string: "https://com.au/page")).urlWithoutSubdomains == nil)
        #expect(try #require(URL(string: "https://sub.example.com.com/page")).urlWithoutSubdomains == URL(string: "https://example.com.com"))
    }

    @Test("FaviconSize rejects non-positive, non-finite, and overflowing dimensions")
    func faviconSizeValidation() {
        #expect(FaviconSize(widthStr: "-100", heightStr: "-100") == nil)
        #expect(FaviconSize(widthStr: "0", heightStr: "64") == nil)
        #expect(FaviconSize(widthStr: "nan", heightStr: "64") == nil)
        #expect(FaviconSize(widthStr: "inf", heightStr: "64") == nil)
        #expect(FaviconSize(widthStr: "1e200", heightStr: "1e200") == nil)
        #expect(FaviconSize(widthStr: "64", heightStr: "64") == FaviconSize(width: 64, height: 64))
    }

    @Test("FaviconURL largest and smallest maintain strict weak ordering with nil sizes")
    func faviconURLSizeOrderingWithNil() async throws {
        let first = FaviconURL(source: try #require(URL(string: "https://example.com/a.png")), format: .icon, sourceType: .html)
        let second = FaviconURL(source: try #require(URL(string: "https://example.com/b.png")), format: .icon, sourceType: .html)
        #expect(try await [first, second].largest() == first)
        #expect(try await [first, second].smallest() == first)

        let small = FaviconURL(source: try #require(URL(string: "https://example.com/16.png")), format: .icon, sourceType: .html, htmlSizeTag: "16x16")
        let large = FaviconURL(source: try #require(URL(string: "https://example.com/180.png")), format: .icon, sourceType: .html, htmlSizeTag: "180x180")
        #expect(try await [first, small, second, large].largest() == large)
        #expect(try await [first, large, second, small].smallest() == small)
    }

    @Test("Regex uses UTF-16 length for astral-plane characters")
    func regexHandlesUTF16Length() {
        let regex = Regex("🔥+end$")
        #expect(regex.test(input: "🔥end"))
        #expect(!regex.test(input: "🔥nope"))
    }

    @Test("removeEverythingAfter leaves string unchanged when substring is absent")
    func removeEverythingAfterAbsentSubstring() {
        var plain = "https://example.com/icon.png"
        plain.removeEverythingAfter(str: "?")
        #expect(plain == "https://example.com/icon.png")

        var empty = ""
        empty.removeEverythingAfter(str: "x")
        #expect(empty == "")

        var unicode = "日本語アイコン🔥"
        unicode.removeEverythingAfter(str: "#")
        #expect(unicode == "日本語アイコン🔥")
    }
}
