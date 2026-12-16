import AppKit
import SwiftUI
import WidgetKit

@main
struct RSSHeadlinesApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var receivedArticle = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSMenuItem()
        let menu = NSMenu(title: "RSS Headlines")
        menu.addItem(withTitle: "Quit RSS Headlines", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = menu
        let mainMenu = NSMenu()
        mainMenu.addItem(item)
        NSApplication.shared.mainMenu = mainMenu
        let reloadKey = "lastWidgetReloadVersion"
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           UserDefaults.standard.string(forKey: reloadKey) != version {
            WidgetCenter.shared.reloadTimelines(ofKind: "RSSHeadlines")
            UserDefaults.standard.set(version, forKey: reloadKey)
        }
        // Launch Services can deliver a cold-start URL immediately after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, !self.receivedArticle else { return }
            self.showPreview()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let article = urls.compactMap(ArticleRoute.destination(for:)).first else { return }
        receivedArticle = true
        NSWorkspace.shared.open(article)
        if window == nil { application.terminate(nil) }
    }

    func applicationShouldHandleReopen(_ application: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showPreview() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func showPreview() {
        if window == nil {
            let controller = NSHostingController(rootView: PreviewWindow())
            let newWindow = NSWindow(contentViewController: controller)
            newWindow.title = "RSS Headlines"
            newWindow.styleMask = [.titled, .closable, .miniaturizable]
            newWindow.isReleasedWhenClosed = false
            newWindow.center()
            window = newWindow
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct PreviewWindow: View {
    @State private var batch = HeadlineBatch(items: [], updatedAt: nil, usingCache: false)
    @State private var paging = HeadlinePagingState()
    @State private var loading = true
    private let service = HeadlineService()

    var body: some View {
        let page = batch.page(at: paging.position)
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Desktop widget preview").font(.headline)
                Spacer()
                Button {
                    Task { await refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .accessibilityLabel("Refresh headlines")
                }
                .disabled(loading)
            }
            HeadlineCard(page: page, showsSavedHeadlines: batch.usingCache && batch.updatedAt != nil,
                         isLoading: loading, target: { $0 }) {
                HeadlineArrows(page: page) { direction in
                    Button {
                        paging.move(direction, in: batch)
                    } label: {
                        HeadlineArrowGlyph(direction: direction)
                    }
                }
            }
            .padding(16)
            .frame(width: 344, height: 344)
            .background(.background, in: .rect(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.quaternary) }
            Text("Add **RSS Headlines** from the desktop’s **Edit Widgets…** menu.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 344, alignment: .leading)
        }
        .padding(18)
        .task {
            batch = await service.cached(sources: configuredFeeds)
            await refresh()
        }
    }

    @MainActor private func refresh() async {
        loading = true
        let refreshed = await service.refresh(sources: configuredFeeds)
        paging.recordRefresh(refreshed, at: .now)
        batch = refreshed
        loading = false
    }
}
