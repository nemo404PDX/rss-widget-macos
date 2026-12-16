import Foundation
import XCTest
@testable import RSSCore

final class LiveFeedTests: XCTestCase {
    func testStarterFeedsOverHTTPS() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RSS_LIVE_TESTS"] == "1", "Run with RSS_LIVE_TESTS=1")
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let feeds = try JSONDecoder().decode([FeedSource].self, from: Data(contentsOf: root.appendingPathComponent("Shared/Feeds.json")))
        for feed in feeds {
            let service = HeadlineService(cacheURL: nil)
            let batch = await service.refresh(sources: [feed])
            XCTAssertFalse(batch.items.isEmpty, feed.name)
            XCTAssertTrue(batch.items.allSatisfy { $0.headline.source == feed.name })
            XCTAssertFalse(batch.usingCache)
            XCTAssertTrue(batch.items.allSatisfy { $0.badge != nil }, "No usable publisher icon for \(feed.name)")
            print("\(feed.name): \(batch.items.count) headlines, \(batch.items.filter { $0.thumbnail != nil }.count) photos, publisher badge \(batch.items.first?.badge?.logo.count ?? 0) bytes")
        }
    }
}
