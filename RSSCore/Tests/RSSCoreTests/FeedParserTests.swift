import Foundation
import XCTest
@testable import RSSCore

final class FeedParserTests: XCTestCase {
    private let feed = FeedSource(name: "Local Paper", url: URL(string: "https://paper.example/feeds/top.xml")!)

    func testParsesRSSWithDateAndMediaThumbnail() throws {
        let xml = """
        <rss version="2.0" xmlns:m="http://search.yahoo.com/mrss/"><channel><title>Feed title</title>
            <item><title>Local   &amp; useful news</title><link>https://paper.example/a</link>
            <pubDate>Tue, 15 Dec 2026 21:00:00 GMT</pubDate>
            <m:thumbnail url="/images/small.jpg" /></item>
        </channel></rss>
        """
        let items = try FeedParser.parse(Data(xml.utf8), source: feed)
        XCTAssertEqual(items.map(\.title), ["Local & useful news"])
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.source, "Local Paper")
        XCTAssertEqual(item.url.absoluteString, "https://paper.example/a")
        XCTAssertEqual(item.thumbnailURL?.absoluteString, "https://paper.example/images/small.jpg")
        XCTAssertEqual(item.published, ISO8601DateFormatter().date(from: "2026-12-15T21:00:00Z"))
    }

    func testParsesAtomAlternateLinkAndKeepsFallbackThumbnailNil() throws {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom"><entry><title>A short post</title>
            <link rel="self" href="https://paper.example/entry.xml"/>
            <link href="../actual-post"/><updated>2026-12-15T21:07:05.123Z</updated>
        </entry></feed>
        """
        let item = try XCTUnwrap(FeedParser.parse(Data(xml.utf8), source: feed).first)
        XCTAssertEqual(item.url.absoluteString, "https://paper.example/actual-post")
        XCTAssertNotNil(item.published)
        XCTAssertNil(item.thumbnailURL)
    }

    func testRequiresRSSChannelButAllowsAnEmptyChannel() throws {
        XCTAssertThrowsError(try FeedParser.parse(Data("<rss/>".utf8), source: feed))
        XCTAssertTrue(try FeedParser.parse(Data("<rss><channel/></rss>".utf8), source: feed).isEmpty)
    }

    func testAtomResolvesInheritedAndOverriddenXMLBase() throws {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom" xml:base="https://journal.example/articles/">
          <entry xml:base="local/"><title>A short post</title><link xml:base="2026/" href="latest"/></entry>
          <entry><title>Another post</title><link href="another"/></entry>
        </feed>
        """
        let items = try FeedParser.parse(Data(xml.utf8), source: feed)
        XCTAssertEqual(Set(items.map(\.url.absoluteString)), [
            "https://journal.example/articles/local/2026/latest", "https://journal.example/articles/another",
        ])
    }

    func testAtomIgnoresForeignFieldsWithAtomNames() throws {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:extra="urn:extensions">
          <entry><title>Original</title><extra:title>Unrelated</extra:title>
            <extra:link href="https://other.example/extra"/><link href="https://paper.example/real"/>
          </entry>
        </feed>
        """
        let items = try FeedParser.parse(Data(xml.utf8), source: feed)
        XCTAssertEqual(items.map(\.title), ["Original"])
        XCTAssertEqual(items.map(\.url.absoluteString), ["https://paper.example/real"])
    }

    func testRSSPermalinkGUIDOnlyUsedWhenThereIsNoArticleLink() throws {
        let xml = """
        <rss><channel>
          <item><title>From GUID</title><guid>https://paper.example/guid</guid></item>
          <item><title>From link</title><guid isPermaLink="true">https://paper.example/unused</guid><link>https://paper.example/link</link></item>
          <item><title>Opaque ID</title><guid isPermaLink="false">https://paper.example/id</guid></item>
        </channel></rss>
        """
        let items = try FeedParser.parse(Data(xml.utf8), source: feed)
        XCTAssertEqual(Set(items.map(\.url.absoluteString)), ["https://paper.example/guid", "https://paper.example/link"])
    }

    func testDuplicatesDoNotExhaustThePerFeedLimit() throws {
        let repeats = String(repeating: "<item><title>Repeated</title><link>https://paper.example/one</link></item>", count: 24)
        let extra = (2...4).map { "<item><title>Extra</title><link>https://paper.example/\($0)</link></item>" }.joined()
        let xml = "<rss><channel>\(repeats)\(extra)</channel></rss>"
        let items = try FeedParser.parse(Data(xml.utf8), source: feed)
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(Set(items.map(\.url)).count, 4)
    }

    func testRejectsUnsafeLinksAndNonFeedXML() throws {
        let xml = """
        <rss><channel><item><title>Untrusted</title><link>file:///tmp/a</link></item></channel></rss>
        """
        XCTAssertTrue(try FeedParser.parse(Data(xml.utf8), source: feed).isEmpty)
        XCTAssertThrowsError(try FeedParser.parse(Data("<html/>".utf8), source: feed))
        XCTAssertThrowsError(try FeedParser.parse(Data("<rss><channel>".utf8), source: feed))
    }
}
