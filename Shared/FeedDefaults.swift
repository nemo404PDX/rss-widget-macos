import Foundation

let configuredFeeds: [FeedSource] = {
    guard let url = Bundle.main.url(forResource: "Feeds", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let sources = try? JSONDecoder().decode([FeedSource].self, from: data) else { return [] }
    return sources
}()
