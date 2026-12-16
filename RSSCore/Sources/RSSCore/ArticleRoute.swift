import Foundation

public enum ArticleRoute {
    private static let scheme = "rssheadlines"
    private static let host = "article"

    public static func make(for article: URL) -> URL? {
        guard WebURL.allows(article) else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = [URLQueryItem(name: "url", value: article.absoluteString)]
        return components.url
    }

    public static func destination(for url: URL) -> URL? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == scheme, parts.host == host, parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let query = parts.queryItems, query.count == 1, query[0].name == "url",
              let text = query[0].value, let destination = URL(string: text),
              WebURL.allows(destination) else { return nil }
        return destination
    }
}
