import Foundation
import XCTest
@testable import RSSCore

final class HeadlineServiceTests: XCTestCase {
    private let a = FeedSource(name: "Alpha", url: URL(string: "https://alpha.example/feed.xml")!)
    private let b = FeedSource(name: "Beta", url: URL(string: "https://beta.example/feed.xml")!)

    func testCachesUpToSixteenDistinctHeadlinesForOfflinePaging() async throws {
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let online = HeadlineService(cacheURL: cache) { url, _ in
            let items = (1...20).map { "<item><title>Headline \($0)</title><link>https://paper.example/\($0)</link></item>" }.joined()
            return Download(data: Data("<rss><channel>\(items)</channel></rss>".utf8), url: url)
        }
        let refreshed = await online.refresh(sources: [a])
        XCTAssertEqual(refreshed.items.count, 16)
        let reopened = HeadlineService(cacheURL: cache) { _, _ in throw URLError(.notConnectedToInternet) }
        let saved = await reopened.cached(sources: [a])
        XCTAssertEqual(saved.items.map(\.headline.url), refreshed.items.map(\.headline.url))
        XCTAssertEqual(saved.items.last?.headline.title, "Headline 16")
    }

    func testKeepsNewestDistinctArticleURLs() async throws {
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let service = HeadlineService(cacheURL: cache) { [a] url, _ in
            Self.download(url: url, entries: url == a.url ? [("one", 1), ("two", 2), ("three", 3)] : [("three", 3), ("four", 4), ("five", 5)])
        }
        let batch = await service.refresh(sources: [a, b])
        XCTAssertEqual(batch.items.map(\.headline.title), ["five", "four", "three", "two", "one"])
        XCTAssertFalse(batch.usingCache)
    }

    func testOfflineRefreshReadsPersistedStoriesWithoutChangingAge() async throws {
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let online = HeadlineService(cacheURL: cache) { url, _ in Self.download(url: url, entries: [("one", 1)]) }
        let first = await online.refresh(sources: [a])
        XCTAssertEqual(first.items.map(\.headline.title), ["one"])
        XCTAssertNotNil(first.updatedAt)

        let offline = HeadlineService(cacheURL: cache) { _, _ in throw URLError(.notConnectedToInternet) }
        let next = await offline.refresh(sources: [a])
        XCTAssertEqual(next.items.map(\.headline.title), ["one"])
        XCTAssertEqual(next.updatedAt, first.updatedAt)
        XCTAssertTrue(next.usingCache)
        let noLongerSubscribed = await offline.refresh(sources: [b])
        XCTAssertTrue(noLongerSubscribed.items.isEmpty)
    }

    func testAWorkingFeedDoesNotDiscardAnotherFeedsCachedArticles() async throws {
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let online = HeadlineService(cacheURL: cache) { [a] url, _ in
            Self.download(url: url, entries: url == a.url ? [("old-a", 1)] : [("keep-b", 2)])
        }
        _ = await online.refresh(sources: [a, b])
        let partial = HeadlineService(cacheURL: cache) { [a] url, _ in
            guard url == a.url else { return Download(data: Data("<html/>".utf8), url: url) }
            return Self.download(url: url, entries: [("new-a", 3)])
        }
        let batch = await partial.refresh(sources: [a, b])
        XCTAssertEqual(batch.items.map(\.headline.title), ["new-a", "keep-b"])
    }

    private func temporaryCache() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("RSSCore-test-\(UUID())/headlines.json")
    }

    private static func download(url: URL, entries: [(String, Int)]) -> Download {
        let items = entries.map { key, minute in
            "<item><title>\(key)</title><link>https://shared.example/\(key)</link><pubDate>Tue, 15 Dec 2026 20:0\(minute):00 GMT</pubDate></item>"
        }.joined()
        return Download(data: Data("<rss><channel>\(items)</channel></rss>".utf8), url: url)
    }
}
