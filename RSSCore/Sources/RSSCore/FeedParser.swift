import Foundation

public struct FeedSource: Codable, Hashable, Sendable {
    public let name: String
    public let url: URL
    public let iconURL: URL?
    public let tintHex: String?

    public init(name: String, url: URL, iconURL: URL? = nil, tintHex: String? = nil) {
        self.name = name
        self.url = url
        self.iconURL = iconURL
        self.tintHex = tintHex
    }

    private enum CodingKeys: String, CodingKey { case name, url, iconURL, tintHex }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        url = try values.decode(URL.self, forKey: .url)
        if let candidate = try? values.decode(URL.self, forKey: .iconURL), WebURL.allows(candidate, httpsOnly: true) {
            iconURL = candidate
        } else {
            iconURL = nil
        }
        tintHex = try? values.decode(String.self, forKey: .tintHex)
    }

    public var badgeTint: FeedBrandTint? { tintHex.flatMap(FeedBrandTint.init(hex:)) }

    public var badgeIconURLs: [URL] {
        guard WebURL.allows(url, httpsOnly: true),
              var origin = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [] }
        origin.path = "/favicon.ico"
        origin.query = nil
        origin.fragment = nil
        let preferred = iconURL.flatMap { WebURL.allows($0, httpsOnly: true) ? $0 : nil }
        return [preferred, origin.url == preferred ? nil : origin.url].compactMap { $0 }
    }
}

public struct FeedBrandTint: Equatable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init?(hex: String) {
        let text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.utf8.count == 6,
              digits.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let value = UInt32(digits, radix: 16) else { return nil }
        red = UInt8(truncatingIfNeeded: value >> 16)
        green = UInt8(truncatingIfNeeded: value >> 8)
        blue = UInt8(truncatingIfNeeded: value)
    }
}

public struct Headline: Codable, Hashable, Identifiable, Sendable {
    public let title: String
    public let source: String
    public let url: URL
    public let published: Date?
    public let thumbnailURL: URL?

    public var id: URL { url }

    public init(title: String, source: String, url: URL, published: Date?, thumbnailURL: URL?) {
        self.title = title
        self.source = source
        self.url = url
        self.published = published
        self.thumbnailURL = thumbnailURL
    }
}

public enum FeedParser {
    public enum ParseError: Error { case invalidFeed }

    public static func parse(_ data: Data, source: FeedSource, baseURL: URL? = nil) throws -> [Headline] {
        let reader = FeedReader(source: source, baseURL: baseURL ?? source.url)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), reader.isFeed else { throw ParseError.invalidFeed }
        let sorted = reader.headlines.sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        var seen = Set<URL>()
        return Array(sorted.filter { seen.insert($0.url).inserted }.prefix(24))
    }
}

public enum WebURL {
    public static func allows(_ url: URL, httpsOnly: Bool = false) -> Bool {
        let scheme = url.scheme?.lowercased()
        return (scheme == "https" || (!httpsOnly && scheme == "http"))
            && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }
}

private final class FeedReader: NSObject, XMLParserDelegate {
    enum Kind { case rss, atom }

    private struct Item {
        var title = ""
        var link: URL?
        var permalink: URL?
        var published: Date?
        var updated: Date?
        var thumbnail: URL?
        var image: URL?
    }

    private struct Element {
        let name: String
        let namespace: String
        let base: URL
    }

    private static let atom = "http://www.w3.org/2005/Atom"
    private static let media = "http://search.yahoo.com/mrss/"
    private static let dublinCore = "http://purl.org/dc/elements/1.1/"
    private let source: FeedSource
    private let baseURL: URL
    private var elements = [Element]()
    private var item: Item?
    private var itemDepth = 0
    private var field: (name: String, depth: Int, text: String)?
    private let iso = ISO8601DateFormatter()
    private lazy var mailDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
    private var kind: Kind?
    private var hasChannel = false
    var isFeed: Bool { kind == .atom || (kind == .rss && hasChannel) }
    private(set) var headlines = [Headline]()

    init(source: FeedSource, baseURL: URL) {
        self.source = source
        self.baseURL = baseURL
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        let parent = elements.last
        let inheritedBase = parent?.base ?? baseURL
        let effectiveBase = attributes["xml:base"].flatMap { URL(string: $0, relativeTo: inheritedBase)?.absoluteURL } ?? inheritedBase
        let namespace = namespaceURI ?? ""
        elements.append(Element(name: name, namespace: namespace, base: effectiveBase))
        let depth = elements.count
        if depth == 1 {
            if name == "rss", namespace.isEmpty { kind = .rss }
            if name == "feed", namespace == Self.atom { kind = .atom }
        }
        if kind == .rss, depth == 2, name == "channel", namespace.isEmpty { hasChannel = true }
        if (kind == .rss && depth == 3 && parent?.name == "channel" && parent?.namespace == ""
            && name == "item" && namespace.isEmpty)
            || (kind == .atom && depth == 2 && name == "entry" && namespace == Self.atom) {
            item = Item()
            itemDepth = depth
            return
        }
        guard item != nil else { return }
        if namespaceURI == Self.media {
            if name == "thumbnail", item?.thumbnail == nil {
                item?.thumbnail = url(attributes["url"], httpsOnly: true)
            } else if name == "content", item?.image == nil,
                      attributes["medium"] == "image" || isImage(attributes["type"]) {
                item?.image = url(attributes["url"], httpsOnly: true)
            }
            return
        }
        guard depth == itemDepth + 1 else { return }
        let isDublinDate = kind == .rss && name == "date" && namespace == Self.dublinCore
        guard namespace == (kind == .atom ? Self.atom : "") || isDublinDate else { return }
        if kind == .atom, name == "link" {
            let rel = attributes["rel"] ?? "alternate"
            if rel == "alternate", item?.link == nil { item?.link = url(attributes["href"]) }
            if rel == "enclosure", isImage(attributes["type"]), item?.image == nil {
                item?.image = url(attributes["href"], httpsOnly: true)
            }
        } else if name == "enclosure", isImage(attributes["type"]), item?.image == nil {
            item?.image = url(attributes["url"], httpsOnly: true)
        } else if kind == .rss, name == "guid" {
            if (attributes["isPermaLink"] ?? "true").lowercased() == "true" { field = (name, depth, "") }
        } else if ["title", "link", "pubDate", "published", "updated", "date"].contains(name) {
            field = (name, depth, "")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { field?.text += string }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if let text = String(data: data, encoding: .utf8) { field?.text += text }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer { elements.removeLast() }
        if let field, field.depth == elements.count {
            switch field.name {
            case "title": item?.title = String(field.text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300))
            case "link": if item?.link == nil { item?.link = url(field.text) }
            case "guid": if item?.permalink == nil { item?.permalink = url(field.text) }
            case "updated": item?.updated = parseDate(field.text)
            default: if item?.published == nil { item?.published = parseDate(field.text) }
            }
            self.field = nil
        }
        if elements.count == itemDepth, let completed = item {
            if let link = completed.link ?? completed.permalink, !completed.title.isEmpty {
                headlines.append(Headline(
                    title: completed.title, source: source.name, url: link,
                    published: completed.published ?? completed.updated,
                    thumbnailURL: completed.thumbnail ?? completed.image
                ))
            }
            item = nil
        }
    }

    private func url(_ raw: String?, httpsOnly: Bool = false) -> URL? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let resolved = URL(string: text, relativeTo: elements.last?.base ?? baseURL)?.absoluteURL,
              WebURL.allows(resolved, httpsOnly: httpsOnly) else { return nil }
        return resolved
    }

    private func isImage(_ contentType: String?) -> Bool {
        contentType?.lowercased().hasPrefix("image/") == true
    }

    private func parseDate(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], .withInternetDateTime] {
            iso.formatOptions = options
            if let date = iso.date(from: text) { return date }
        }
        for format in ["EEE, dd MMM yyyy HH:mm:ss z", "dd MMM yyyy HH:mm:ss z", "EEE, dd MMM yyyy HH:mm z"] {
            mailDate.dateFormat = format
            if let date = mailDate.date(from: text) { return date }
        }
        return nil
    }
}
