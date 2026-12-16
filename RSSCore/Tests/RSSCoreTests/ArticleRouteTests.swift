import Foundation
import XCTest
@testable import RSSCore

final class ArticleRouteTests: XCTestCase {
    func testRoundTripsAnArticleURLWithQueryAndFragment() throws {
        let article = try XCTUnwrap(URL(string: "https://example.org/a%20story?q=a%2Bb&format=full#section"))
        let route = try XCTUnwrap(ArticleRoute.make(for: article))
        XCTAssertEqual(route.scheme, "rssheadlines")
        XCTAssertEqual(ArticleRoute.destination(for: route), article)
    }

    func testRejectsWrongCommandsAndNonWebDestinations() throws {
        for raw in [
            "rssheadlines://article?url=file:///tmp/local",
            "rssheadlines://article?url=javascript:alert(1)",
            "rssheadlines://article?url=https://user:pass@example.org/a",
            "rssheadlines://article?url=https://example.org&url=https://other.example",
            "rssheadlines://settings?url=https://example.org",
            "https://article?url=https://example.org",
        ] {
            XCTAssertNil(ArticleRoute.destination(for: try XCTUnwrap(URL(string: raw))), raw)
        }
    }
}
