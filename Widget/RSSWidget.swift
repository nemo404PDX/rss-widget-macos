import AppIntents
import SwiftUI
import WidgetKit

private let widgetKind = "RSSHeadlines"
private let pager = WidgetHeadlinePager()

struct HeadlineEntry: TimelineEntry {
    let date: Date
    let page: HeadlinePage
    let showsSaved: Bool
}

// The intent and provider both run in the widget extension. Persist navigation so
// the next extension process can restore the page without starting the app.
private actor WidgetHeadlinePager {
    private let service = HeadlineService()
    private let preferences = UserDefaults.standard
    private let key = "headline-pager-v1"
    private let lastRefreshVersionKey = "headline-pager-last-refresh-version"
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private var refreshing = false

    func turn(_ direction: HeadlineDirection) async {
        let batch = await service.cached(sources: configuredFeeds)
        var state = load()
        state.move(direction, in: batch)
        save(state)
    }

    func snapshot() async -> HeadlineEntry {
        let batch = await service.cached(sources: configuredFeeds)
        return entry(batch, state: load(), date: .now)
    }

    func timeline() async -> Timeline<HeadlineEntry> {
        var batch = await service.cached(sources: configuredFeeds)
        var state = load()
        // Discover branding on the first timeline of a new build, without resetting the page.
        if let version, preferences.string(forKey: lastRefreshVersionKey) != version { state.markRefreshDue() }
        let shouldFetch = state.takeRefreshRequest(at: .now)
        save(state)
        if shouldFetch, !refreshing {
            refreshing = true
            batch = await service.refresh(sources: configuredFeeds)
            // An arrow can turn the page while the network request is suspended.
            state = load()
            state.recordRefresh(batch, at: .now)
            save(state)
            if let version { preferences.set(version, forKey: lastRefreshVersionKey) }
            refreshing = false
        }
        let now = Date()
        // Return the cached page immediately, then let WidgetKit run any overdue check.
        // Only avoid an immediate retry if a network request is already in flight.
        let next = refreshing ? max(state.nextRefresh, now.addingTimeInterval(5 * 60)) : max(state.nextRefresh, now)
        return Timeline(entries: [entry(batch, state: state, date: now)], policy: .after(next))
    }

    private func entry(_ batch: HeadlineBatch, state: HeadlinePagingState, date: Date) -> HeadlineEntry {
        HeadlineEntry(date: date, page: batch.page(at: state.position), showsSaved: state.showsSavedHeadlines)
    }

    private func load() -> HeadlinePagingState {
        if let data = preferences.data(forKey: key),
           let decoded = try? JSONDecoder().decode(HeadlinePagingState.self, from: data) { return decoded }
        return HeadlinePagingState()
    }

    private func save(_ state: HeadlinePagingState) {
        if let data = try? JSONEncoder().encode(state) { preferences.set(data, forKey: key) }
    }
}

struct TurnHeadlinesPage: AppIntent {
    static let title: LocalizedStringResource = "Turn RSS Headlines page"
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "Forward") var forward: Bool

    init() {}
    init(_ direction: HeadlineDirection) { forward = direction == .next }

    func perform() async throws -> some IntentResult {
        await pager.turn(forward ? .next : .previous)
        return .result()
    }
}

struct HeadlineProvider: TimelineProvider {
    func placeholder(in context: Context) -> HeadlineEntry { sample }

    func getSnapshot(in context: Context, completion: @escaping (HeadlineEntry) -> Void) {
        if context.isPreview { completion(sample); return }
        Task {
            let entry = await pager.snapshot()
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HeadlineEntry>) -> Void) {
        Task {
            let timeline = await pager.timeline()
            completion(timeline)
        }
    }

    private var sample: HeadlineEntry {
        let stories = [
            ("Apple Developer", "Build experiences for the Mac desktop", "https://developer.apple.com/news/"),
            ("Simon Willison", "Notes on working with local language models", "https://simonwillison.net/"),
            ("Hugging Face", "A closer look at small open models", "https://huggingface.co/blog"),
            ("Ars Technica AI", "What’s new in AI research", "https://arstechnica.com/ai/"),
        ].compactMap { source, title, url -> CardHeadline? in
            guard let url = URL(string: url) else { return nil }
            return CardHeadline(headline: Headline(title: title, source: source, url: url, published: nil, thumbnailURL: nil))
        }
        let batch = HeadlineBatch(items: stories, updatedAt: nil, usingCache: false)
        return HeadlineEntry(date: .now, page: batch.page(at: 0), showsSaved: false)
    }
}

@main
struct RSSHeadlinesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: widgetKind, provider: HeadlineProvider()) { entry in
            HeadlineCard(page: entry.page, showsSavedHeadlines: entry.showsSaved, target: ArticleRoute.make(for:)) {
                HeadlineArrows(page: entry.page) { direction in
                    Button(intent: TurnHeadlinesPage(direction)) { HeadlineArrowGlyph(direction: direction) }
                }
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("RSS Headlines")
        .description("Browse recent headlines from your RSS and Atom feeds, four at a time.")
        .supportedFamilies([.systemLarge])
    }
}
