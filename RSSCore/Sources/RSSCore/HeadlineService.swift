import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct Download: Sendable {
    public let data: Data
    public let url: URL

    public init(data: Data, url: URL) {
        self.data = data
        self.url = url
    }
}

public struct FeedBrandBadge: Sendable {
    public let logo: Data
    public let tint: FeedBrandTint?
}

public struct CardHeadline: Sendable {
    public let headline: Headline
    public let thumbnail: Data?
    public let badge: FeedBrandBadge?

    public init(headline: Headline, thumbnail: Data? = nil, badge: FeedBrandBadge? = nil) {
        self.headline = headline
        self.thumbnail = thumbnail
        self.badge = badge
    }
}

public struct HeadlineBatch: Sendable {
    public let items: [CardHeadline]
    public let updatedAt: Date?
    public let usingCache: Bool

    public init(items: [CardHeadline], updatedAt: Date?, usingCache: Bool) {
        self.items = items
        self.updatedAt = updatedAt
        self.usingCache = usingCache
    }

    public func page(at requestedIndex: Int) -> HeadlinePage {
        let count = items.isEmpty ? 0 : (items.count - 1) / HeadlinePage.size + 1
        let index = min(max(0, requestedIndex), max(0, count - 1))
        let visible = items.dropFirst(index * HeadlinePage.size).prefix(HeadlinePage.size)
        return HeadlinePage(items: Array(visible), index: index, count: count)
    }
}

public struct HeadlinePage: Sendable {
    public static let size = 4
    public static let maxItems = size * 4

    public let items: [CardHeadline]
    public let index: Int
    public let count: Int
    public var hasPrevious: Bool { index > 0 }
    public var hasNext: Bool { index + 1 < count }
}

public enum HeadlineDirection: Sendable {
    case previous, next
}

public struct HeadlinePagingState: Codable, Sendable {
    public private(set) var position = 0
    public private(set) var nextRefresh = Date.distantPast
    public private(set) var showsSavedHeadlines = false
    private var manualTurnPending = false

    public init() {}

    public mutating func move(_ direction: HeadlineDirection, in batch: HeadlineBatch) {
        let page = batch.page(at: position)
        let offset = direction == .next ? 1 : -1
        position = batch.page(at: page.index + offset).index
        // WidgetKit reloads after any intent, even when a stale arrow couldn't turn a page.
        manualTurnPending = true
    }

    public mutating func takeRefreshRequest(at now: Date) -> Bool {
        if manualTurnPending {
            manualTurnPending = false
            return false
        }
        return nextRefresh <= now
    }

    public mutating func markRefreshDue() { nextRefresh = .distantPast }

    public mutating func recordRefresh(_ batch: HeadlineBatch, at now: Date) {
        position = batch.page(at: position).index
        showsSavedHeadlines = batch.usingCache && !batch.items.isEmpty
        nextRefresh = now.addingTimeInterval(batch.items.isEmpty ? 15 * 60 : 45 * 60)
    }
}

public actor HeadlineService {
    public typealias Downloader = @Sendable (URL, Int) async throws -> Download

    private struct BrandRecord: Codable, Equatable, Sendable {
        let configuredIcon: URL?
        let lastAttempt: Date
        let logo: Data?
        let fetchedFrom: URL?
    }

    private struct Cache: Codable, Sendable {
        var feeds: [URL: [Headline]] = [:]
        var thumbnails: [URL: Data] = [:]
        // Optional so existing offline caches continue to work across the upgrade.
        var brands: [URL: BrandRecord]?
        var updatedAt: Date?
    }

    private struct SourcedHeadline {
        let source: FeedSource
        let headline: Headline
    }

    public static let defaultCacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("RSS Headlines/widget-v1.json")

    private let cacheURL: URL?
    private let now: @Sendable () -> Date
    private let download: Downloader
    private var inFlight: (sources: [FeedSource], task: Task<HeadlineBatch, Never>)?

    public init(cacheURL: URL? = HeadlineService.defaultCacheURL, now: @escaping @Sendable () -> Date = { Date() },
                download: Downloader? = nil) {
        self.cacheURL = cacheURL
        self.now = now
        self.download = download ?? { try await Network.download($0, maxBytes: $1) }
    }

    public func cached(sources: [FeedSource]) -> HeadlineBatch {
        let cache = load()
        return Self.batch(from: cache, sources: Self.active(sources), usingCache: true)
    }

    public func refresh(sources: [FeedSource]) async -> HeadlineBatch {
        let feedList = Self.active(sources)
        if let pending = inFlight {
            if pending.sources == feedList { return await pending.task.value }
            _ = await pending.task.value
            return await refresh(sources: sources)
        }
        let previous = load()
        let download = self.download
        let task = Task {
            let (next, result) = await Self.fetch(sources: feedList, previous: previous, now: now, download: download)
            if let next { store(next) }
            inFlight = nil
            return result
        }
        inFlight = (feedList, task)
        return await task.value
    }

    private static func active(_ sources: [FeedSource]) -> [FeedSource] {
        var unique = Set<URL>()
        return Array(sources.filter { WebURL.allows($0.url, httpsOnly: true) && unique.insert($0.url).inserted }.prefix(8))
    }

    private static func fetch(sources: [FeedSource], previous: Cache, now: @Sendable () -> Date,
                              download: @escaping Downloader) async -> (Cache?, HeadlineBatch) {
        let updates = await withTaskGroup(of: (URL, [Headline])?.self) { group in
            for source in sources {
                group.addTask {
                    do {
                        let response = try await download(source.url, 1_048_576)
                        return (source.url, try FeedParser.parse(response.data, source: source, baseURL: response.url))
                    } catch { return nil }
                }
            }
            var results: [URL: [Headline]] = [:]
            for await entry in group {
                if let (url, headlines) = entry { results[url] = headlines }
            }
            return results
        }
        let brandTime = now()
        let oldBrands = previous.brands ?? [:]
        guard !updates.isEmpty else {
            let visibleSources = sources.filter { previous.feeds[$0.url]?.isEmpty == false }
            let refreshed = await loadBrands(sources: visibleSources, previous: oldBrands, now: brandTime, download: download)
            let merged = oldBrands.merging(refreshed) { _, new in new }
            var cache = previous
            cache.brands = merged
            return (merged != oldBrands ? cache : nil, batch(from: cache, sources: sources, usingCache: true))
        }

        var cache = Cache()
        for source in sources { cache.feeds[source.url] = updates[source.url] ?? previous.feeds[source.url] }
        cache.updatedAt = brandTime
        let urls = Set(selected(from: cache, sources: sources).compactMap(\.headline.thumbnailURL))
        async let brands = loadBrands(sources: sources, previous: oldBrands, now: brandTime, download: download)
        cache.thumbnails = await withTaskGroup(of: (URL, Data)?.self) { group in
            var images = previous.thumbnails.filter { urls.contains($0.key) }
            for url in urls where images[url] == nil {
                group.addTask {
                    guard let response = try? await download(url, 786_432),
                          let image = thumbnail(from: response.data) else { return nil }
                    return (url, image)
                }
            }
            for await entry in group {
                if let (url, bytes) = entry { images[url] = bytes }
            }
            return images
        }
        cache.brands = await brands
        return (cache, batch(from: cache, sources: sources, usingCache: false))
    }

    private static func loadBrands(sources: [FeedSource], previous: [URL: BrandRecord], now: Date,
                                   download: @escaping Downloader) async -> [URL: BrandRecord] {
        await withTaskGroup(of: (URL, BrandRecord).self) { group in
            var brands: [URL: BrandRecord] = [:]
            for source in sources {
                let choices = source.badgeIconURLs
                let prior = previous[source.url].flatMap { $0.configuredIcon == source.iconURL ? $0 : nil }
                if let prior {
                    let preferredIsCached = prior.logo != nil && (choices.count <= 1 || prior.fetchedFrom == choices.first)
                    if preferredIsCached || now.timeIntervalSince(prior.lastAttempt) < 24 * 60 * 60 {
                        brands[source.url] = prior
                        continue
                    }
                }
                group.addTask {
                    for icon in choices {
                        // If the preferred icon failed again, reuse our saved favicon bytes.
                        if let prior, prior.fetchedFrom == icon, let logo = prior.logo {
                            return (source.url, BrandRecord(configuredIcon: source.iconURL, lastAttempt: now,
                                                           logo: logo, fetchedFrom: icon))
                        }
                        guard let response = try? await download(icon, 262_144),
                              let logo = thumbnail(from: response.data, format: .png, size: 64) else { continue }
                        return (source.url, BrandRecord(configuredIcon: source.iconURL, lastAttempt: now,
                                                       logo: logo, fetchedFrom: icon))
                    }
                    return (source.url, BrandRecord(configuredIcon: source.iconURL, lastAttempt: now,
                                                   logo: prior?.logo, fetchedFrom: prior?.fetchedFrom))
                }
            }
            for await (url, brand) in group { brands[url] = brand }
            return brands
        }
    }

    private static func selected(from cache: Cache, sources: [FeedSource]) -> [SourcedHeadline] {
        let available = sources.flatMap { source in
            (cache.feeds[source.url] ?? []).map { SourcedHeadline(source: source, headline: $0) }
        }
        let sorted = available.sorted { ($0.headline.published ?? .distantPast) > ($1.headline.published ?? .distantPast) }
        var seen = Set<URL>()
        return Array(sorted.filter { seen.insert($0.headline.url).inserted }.prefix(HeadlinePage.maxItems))
    }

    private static func batch(from cache: Cache, sources: [FeedSource], usingCache: Bool) -> HeadlineBatch {
        let stories = selected(from: cache, sources: sources).map { item in
            let saved = cache.brands?[item.source.url]
            let badge: FeedBrandBadge? = saved?.configuredIcon == item.source.iconURL
                ? saved?.logo.map { FeedBrandBadge(logo: $0, tint: item.source.badgeTint) } : nil
            return CardHeadline(headline: item.headline,
                thumbnail: item.headline.thumbnailURL.flatMap { cache.thumbnails[$0] }, badge: badge)
        }
        let hasSource = sources.contains { cache.feeds[$0.url] != nil }
        return HeadlineBatch(items: stories, updatedAt: hasSource ? cache.updatedAt : nil, usingCache: usingCache)
    }

    private func load() -> Cache {
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL),
              let value = try? JSONDecoder().decode(Cache.self, from: data) else { return Cache() }
        return value
    }

    private func store(_ cache: Cache) {
        guard let cacheURL, let data = try? JSONEncoder().encode(cache) else { return }
        do {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cacheURL, options: .atomic)
        } catch {
            // The current timeline still works if macOS denies or purges the on-disk cache.
        }
    }

    private static func thumbnail(from bytes: Data, format: UTType = .jpeg, size: Int = 120) -> Data? {
        guard let input = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(input, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output, format.identifier as CFString, 1, nil) else { return nil }
        let properties = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary : nil
        CGImageDestinationAddImage(writer, image, properties)
        return CGImageDestinationFinalize(writer) ? output as Data : nil
    }
}

private enum Network {
    private final class HTTPSRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let allowed = request.url.map { WebURL.allows($0, httpsOnly: true) } ?? false
            completionHandler(allowed ? request : nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 10
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.httpAdditionalHeaders = ["User-Agent": "RSS Headlines/0.1 (macOS RSS reader)"]
        return URLSession(configuration: configuration, delegate: HTTPSRedirects(), delegateQueue: nil)
    }()

    static func download(_ url: URL, maxBytes: Int) async throws -> Download {
        guard WebURL.allows(url, httpsOnly: true) else { throw URLError(.unsupportedURL) }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let final = response.url, WebURL.allows(final, httpsOnly: true) else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        guard response.expectedContentLength <= Int64(maxBytes) else {
            bytes.task.cancel()
            throw URLError(.dataLengthExceedsMaximum)
        }
        var buffer = Data()
        buffer.reserveCapacity(max(0, Int(response.expectedContentLength)))
        for try await byte in bytes {
            guard buffer.count < maxBytes else {
                bytes.task.cancel()
                throw URLError(.dataLengthExceedsMaximum)
            }
            buffer.append(byte)
        }
        return Download(data: buffer, url: final)
    }
}
