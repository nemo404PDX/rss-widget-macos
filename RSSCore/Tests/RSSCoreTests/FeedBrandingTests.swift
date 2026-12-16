import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import RSSCore

final class FeedBrandingTests: XCTestCase {
    func testDefaultLogoUsesFeedOriginAndTintAcceptsOnlyRGBHex() throws {
        let url = try XCTUnwrap(URL(string: "https://tech.example:8443/blog/atom.xml?q=1"))
        let feed = FeedSource(name: "Example", url: url, tintHex: "#FFD21E")
        XCTAssertEqual(feed.badgeIconURLs.map(\.absoluteString), ["https://tech.example:8443/favicon.ico"])
        let tint = try XCTUnwrap(feed.badgeTint)
        XCTAssertEqual([tint.red, tint.green, tint.blue], [255, 210, 30])
        XCTAssertNil(FeedBrandTint(hex: "#FFD21E99"))
        XCTAssertNil(FeedBrandTint(hex: "not-a-color"))
    }

    func testOneSourceLogoIsSharedAndSurvivesOfflinePaging() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("RSS-brand-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = dir.appendingPathComponent("cache.json")
        let feedURL = try XCTUnwrap(URL(string: "https://tech.example/rss"))
        let logoURL = try XCTUnwrap(URL(string: "https://images.example/logo.png"))
        let feed = FeedSource(name: "Example", url: feedURL, iconURL: logoURL, tintHex: "#FFD21E")
        let image = try makePNG()
        let body = (0..<8).map { "<item><title>Story \($0)</title><link>https://tech.example/\($0)</link></item>" }.joined()
        let calls = Calls()
        let online = HeadlineService(cacheURL: cache) { url, _ in
            await calls.add(url)
            if url == feedURL { return Download(data: Data("<rss><channel>\(body)</channel></rss>".utf8), url: url) }
            guard url == logoURL else { throw URLError(.resourceUnavailable) }
            return Download(data: image, url: url)
        }
        let batch = await online.refresh(sources: [feed])
        XCTAssertEqual(batch.items.compactMap(\.badge).count, 8)
        let badge = try XCTUnwrap(batch.items.last?.badge)
        XCTAssertEqual(badge.tint?.green, 210)
        XCTAssertNotNil(CGImageSourceCreateWithData(badge.logo as CFData, nil))
        _ = await online.refresh(sources: [feed])
        let offline = HeadlineService(cacheURL: cache) { _, _ in throw URLError(.notConnectedToInternet) }
        let saved = await offline.cached(sources: [feed])
        XCTAssertEqual(saved.page(at: 1).items.compactMap(\.badge).map(\.logo), Array(repeating: badge.logo, count: 4))
        let count = await calls.count(logoURL)
        XCTAssertEqual(count, 1)
    }

    func testBadOverrideTriesSiteFaviconAndUnusableBrandLeavesNoBadge() async throws {
        let feedURL = try XCTUnwrap(URL(string: "https://tech.example/rss"))
        let invalid = try XCTUnwrap(URL(string: "https://tech.example/bad.png"))
        let favicon = try XCTUnwrap(URL(string: "https://tech.example/favicon.ico"))
        let feed = FeedSource(name: "Example", url: feedURL, iconURL: invalid, tintHex: "#FFD21E")
        let image = try makePNG()
        let body = Data("<rss><channel><item><title>Story</title><link>https://tech.example/story</link></item></channel></rss>".utf8)
        let fallback = HeadlineService(cacheURL: nil) { url, _ in
            Download(data: url == feedURL ? body : url == favicon ? image : Data("not an image".utf8), url: url)
        }
        let brand = await fallback.refresh(sources: [feed])
        XCTAssertNotNil(brand.items.first?.badge)
        let unavailable = HeadlineService(cacheURL: nil) { url, _ in
            Download(data: url == feedURL ? body : Data("not an image".utf8), url: url)
        }
        let noBrand = await unavailable.refresh(sources: [feed])
        XCTAssertEqual(noBrand.items.count, 1)
        XCTAssertNil(noBrand.items.first?.badge)
    }

    func testMalformedOptionalBrandingDoesNotRejectAnyFeeds() throws {
        let raw = #"[{"name":"Broken icon","url":"https://tech.example/rss","iconURL":{"not":"a URL"},"tintHex":999},{"name":"Other","url":"https://other.example/rss"}]"#
        let feeds = try JSONDecoder().decode([FeedSource].self, from: Data(raw.utf8))
        XCTAssertEqual(feeds.map(\.name), ["Broken icon", "Other"])
        XCTAssertNil(feeds.first?.iconURL)
        XCTAssertNil(feeds.first?.tintHex)
        XCTAssertEqual(feeds.first?.badgeIconURLs.first?.absoluteString, "https://tech.example/favicon.ico")
    }

    func testPreferredLogoIsRetriedAfterFallbackCooldown() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("RSS-brand-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = dir.appendingPathComponent("cache.json")
        let logo = URL(string: "https://image.example/logo.png")!
        let feed = FeedSource(name: "Example", url: URL(string: "https://tech.example/rss")!, iconURL: logo)
        let image = try makePNG()
        let body = singleStory()
        let base = Date(timeIntervalSinceReferenceDate: 100_000)
        let first = HeadlineService(cacheURL: cache, now: { base }) { url, _ in
            if url == logo { throw URLError(.resourceUnavailable) }
            return Download(data: url == feed.url ? body : image, url: url)
        }
        let saved = await first.refresh(sources: [feed])
        XCTAssertNotNil(saved.items.first?.badge)
        let calls = Calls()
        let recover: HeadlineService.Downloader = { url, _ in
            await calls.add(url)
            return Download(data: url == feed.url ? body : image, url: url)
        }
        _ = await HeadlineService(cacheURL: cache, now: { base.addingTimeInterval(60) }, download: recover).refresh(sources: [feed])
        let duringCooldown = await calls.count(logo)
        XCTAssertEqual(duringCooldown, 0)
        _ = await HeadlineService(cacheURL: cache, now: { base.addingTimeInterval(24 * 60 * 60 + 1) }, download: recover).refresh(sources: [feed])
        let afterCooldown = await calls.count(logo)
        XCTAssertEqual(afterCooldown, 1)
    }

    func testBrandingCanRecoverWhileTheFeedIsDownWithoutChangingStoryAge() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("RSS-brand-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = dir.appendingPathComponent("cache.json")
        let url = URL(string: "https://tech.example/rss")!
        let original = FeedSource(name: "Example", url: url)
        let upgraded = FeedSource(name: "Example", url: url, iconURL: URL(string: "https://image.example/logo.png"))
        let body = singleStory()
        let first = HeadlineService(cacheURL: cache) { requested, _ in
            guard requested == url else { throw URLError(.resourceUnavailable) }
            return Download(data: body, url: requested)
        }
        let saved = await first.refresh(sources: [original])
        XCTAssertNotNil(saved.updatedAt)
        XCTAssertNil(saved.items.first?.badge)
        let image = try makePNG()
        let recovering = HeadlineService(cacheURL: cache) { requested, _ in
            guard requested == upgraded.iconURL else { throw URLError(.resourceUnavailable) }
            return Download(data: image, url: requested)
        }
        let batch = await recovering.refresh(sources: [upgraded])
        XCTAssertTrue(batch.usingCache)
        XCTAssertEqual(batch.updatedAt, saved.updatedAt)
        XCTAssertEqual(batch.items.map(\.headline), saved.items.map(\.headline))
        XCTAssertNotNil(batch.items.first?.badge)
        let reopened = await first.cached(sources: [upgraded])
        XCTAssertNotNil(reopened.items.first?.badge)
    }

    private func singleStory() -> Data {
        Data("<rss><channel><item><title>Story</title><link>https://tech.example/story</link></item></channel></rss>".utf8)
    }

    private actor Calls {
        var hits = [URL]()
        func add(_ url: URL) { hits.append(url) }
        func count(_ url: URL) -> Int { hits.filter { $0 == url }.count }
    }

    private func makePNG() throws -> Data {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(red: 1, green: 0.7, blue: 0.2, alpha: 0.6)
        canvas.fill(CGRect(x: 1, y: 1, width: 6, height: 6))
        let image = try XCTUnwrap(canvas.makeImage())
        let bytes = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        return bytes as Data
    }
}
