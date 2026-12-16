import AppKit
import SwiftUI
import WidgetKit

struct HeadlineCard<Trailing: View>: View {
    let page: HeadlinePage
    let showsSavedHeadlines: Bool
    let isLoading: Bool
    let target: (URL) -> URL?
    private let trailing: Trailing

    init(page: HeadlinePage, showsSavedHeadlines: Bool = false, isLoading: Bool = false,
         target: @escaping (URL) -> URL?, @ViewBuilder trailing: () -> Trailing) {
        self.page = page
        self.showsSavedHeadlines = showsSavedHeadlines
        self.isLoading = isLoading
        self.target = target
        self.trailing = trailing()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 12, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("RSS").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                if showsSavedHeadlines, !isLoading {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Showing saved headlines")
                }
                trailing
            }
            if page.items.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(isLoading ? "Loading headlines…" : "No headlines yet").font(.subheadline.bold())
                    Text(isLoading ? "Checking your feeds." : "Check your feeds or try again when you’re online.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            } else {
                GeometryReader { geometry in
                    // Keep four equal slots so a short final page doesn't stretch its few rows.
                    let rowHeight = max(0, geometry.size.height / CGFloat(HeadlinePage.size))
                    let thumbnailSize = min(56, max(0, rowHeight - 12))
                    VStack(spacing: 0) {
                        ForEach(Array(page.items.enumerated()), id: \.element.headline.id) { index, item in
                            headlineLink(item, thumbnailSize: thumbnailSize)
                                .frame(height: rowHeight)
                                .overlay(alignment: .top) {
                                    if index != 0 { Divider().opacity(0.45).accessibilityHidden(true) }
                                }
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func headlineLink(_ item: CardHeadline, thumbnailSize: CGFloat) -> some View {
        if let url = target(item.headline.url) {
            Link(destination: url) { row(item, thumbnailSize: thumbnailSize) }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.headline.source): \(item.headline.title)")
        } else {
            row(item, thumbnailSize: thumbnailSize)
        }
    }

    private func row(_ item: CardHeadline, thumbnailSize: CGFloat) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.headline.source)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                Text(item.headline.title)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let data = item.thumbnail, let image = NSImage(data: data) {
                    widgetImage(image).scaledToFill()
                } else if let badge = item.badge, let logo = NSImage(data: badge.logo) {
                    ZStack {
                        if badge.tint == nil { RoundedRectangle(cornerRadius: 9).fill(.secondary.opacity(0.14)) }
                        widgetImage(brandTile(logo: logo, tint: badge.tint)).scaledToFit()
                    }
                } else {
                    RoundedRectangle(cornerRadius: 9).fill(.secondary.opacity(0.14))
                        .overlay {
                            Text(String(item.headline.source.prefix(2)).uppercased())
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: thumbnailSize, height: thumbnailSize)
            .clipped()
            .clipShape(.rect(cornerRadius: 9))
            .accessibilityHidden(true)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func widgetImage(_ image: NSImage) -> some View {
        let graphic = Image(nsImage: image).resizable()
        if #available(macOS 15, *) {
            graphic.widgetAccentedRenderingMode(.fullColor)
        } else {
            graphic
        }
    }

    private func brandTile(logo: NSImage, tint: FeedBrandTint?) -> NSImage {
        // Give WidgetKit one color-preserving, translucent plate. A separate SwiftUI
        // Color fill can be flattened to white when the desktop dims its widgets.
        NSImage(size: NSSize(width: 80, height: 80), flipped: false) { rect in
            if let tint {
                NSColor(srgbRed: CGFloat(tint.red) / 255, green: CGFloat(tint.green) / 255,
                        blue: CGFloat(tint.blue) / 255, alpha: 0.18).setFill()
                NSBezierPath(rect: rect).fill()
            }
            let edge = max(logo.size.width, logo.size.height)
            guard edge > 0 else { return true }
            let scale = rect.width * 0.59 / edge
            let fitted = CGSize(width: logo.size.width * scale, height: logo.size.height * scale)
            logo.draw(in: CGRect(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2,
                                 width: fitted.width, height: fitted.height))
            return true
        }
    }
}

struct HeadlineArrows<ActiveButton: View>: View {
    let page: HeadlinePage
    @ViewBuilder let activeButton: (HeadlineDirection) -> ActiveButton

    var body: some View {
        HStack(spacing: 4) {
            arrow(.previous, enabled: page.hasPrevious)
            arrow(.next, enabled: page.hasNext)
        }
    }

    @ViewBuilder
    private func arrow(_ direction: HeadlineDirection, enabled: Bool) -> some View {
        if enabled {
            activeButton(direction)
                .buttonStyle(.plain)
                .accessibilityLabel(direction.label)
                .accessibilityValue("Page \(page.index + 1) of \(page.count)")
        } else {
            HeadlineArrowGlyph(direction: direction)
                .opacity(0.27)
                .accessibilityHidden(true)
        }
    }
}

struct HeadlineArrowGlyph: View {
    let direction: HeadlineDirection

    var body: some View {
        Image(systemName: direction == .next ? "chevron.right" : "chevron.left")
            .font(.system(size: 11, weight: .semibold))
            .frame(width: 24, height: 21)
            .contentShape(Rectangle())
    }
}

private extension HeadlineDirection {
    var label: String { self == .next ? "Next headlines" : "Previous headlines" }
}
