# RSS Headlines

A native macOS desktop widget for your own RSS and Atom feeds. The large tile shows four distinct headlines at a time, with a source label and a thumbnail or badge. The arrows to the right of the RSS title browse up to 16 cached stories, newest first. They do not refetch, open an app, turn automatically or wrap around. Clicking a story opens the publisher’s URL in your default browser. The widget doesn’t scrape articles or bypass publisher paywalls.

| Rendered preview | macOS 26 desktop |
| --- | --- |
| ![RSS Headlines preview with publisher logos on tinted squares, navigation arrows, and an article thumbnail](docs/rss-branding-preview.png) | ![RSS Headlines on the macOS 26 desktop, with translucent glass over the wallpaper](docs/rss-macos26-desktop.png) |

On the desktop, the glass takes on some of the wallpaper’s color. The publisher tint stays inside the thumbnail square.

## Run locally

1. Open `RSSHeadlines.xcodeproj` in Xcode. Select the **RSS Headlines** scheme and **My Mac**, then click Run. The app shows a live preview.
2. Right-click the macOS desktop, choose **Edit Widgets…**, search for **RSS Headlines**, and add the large widget. If you've added an older build, remove that tile and re-add it after running the newer app.

Or build and open the app from this checkout:

```sh
xcodebuild -project RSSHeadlines.xcodeproj -scheme 'RSS Headlines' \
  -destination 'platform=macOS' -derivedDataPath DerivedData -jobs 2 build
open 'DerivedData/Build/Products/Debug/RSS Headlines.app'
```

The project uses ad-hoc signing for local development. It isn't a signed, notarized distribution build. Keep the built app in place while using its widget, or build a copy before removing `DerivedData`.

## Choose your sources

Edit `Shared/Feeds.json` and rebuild. Supply a display name and the **HTTPS URL of the RSS/Atom feed**, not the publisher homepage. Up to eight distinct feed URLs are read; the three bundled AI/tech feeds are examples, not hard-coded subscriptions. There is no settings UI in this version.

The thumbnail priority is **article photo → publisher logo → initials**. Optionally set `iconURL` to an HTTPS raster image (PNG works well) and `tintHex` to a six-digit RGB color such as `#FFD21E`. If the icon is absent or unusable, the widget tries `/favicon.ico` on the feed's origin. The tint is applied only behind a usable logo at low opacity; omit it for a neutral square. Logos are cached once per feed and reused offline; the widget never fetches article pages or website CSS to find them.

The extension fetches directly during WidgetKit timeline updates and caches the last successful data per feed. A broken feed doesn't erase saved articles from other feeds. The widget requests another update after 45 minutes (15 minutes if empty); macOS may update later. The preview app’s refresh button is for the preview; it doesn’t force the desktop widget to refresh. Thumbnails are taken from supported feed metadata and downsampled; missing images use a source badge. No Docker, Flask, local model, background login item, or third-party Swift packages are required.

## Verify

```sh
cd RSSCore
swift test --jobs 2
RSS_LIVE_TESTS=1 swift test --jobs 2
```

The first command exercises RSS/Atom parsing, sorting, URL deduplication, bounded paging, offline cache recovery, and validated widget-to-app routing. The second also downloads the sample feeds and their available thumbnails. The Xcode app and extension compile the same core Swift files exercised by these tests.

On the desktop widget itself, verify that **›** shows the next four stories, **‹** restores the previous four, and the arrows dim on the first and last pages respectively. A page turn should not open the app or trigger a feed fetch. Click a story separately: the expected result is the publisher’s article in your default browser.
