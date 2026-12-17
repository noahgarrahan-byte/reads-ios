import SwiftUI

struct ArticleRowView: View {
    let article: ArticleSummaryRow

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(article.isRead ? Color.clear : Color.accentColor)
                .frame(width: 7, height: 7)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(article.feedTitle)
                        .lineLimit(1)

                    Text("·")

                    Text(Self.compactDateString(from: article.publishedAt))

                    if article.isSaved {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

                Text(article.title)
                    .font(.system(size: 16.5, weight: article.isRead ? .regular : .semibold))
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                if let summary = article.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)

            if let imageURL = article.leadImageURL {
                ThumbnailView(urlString: imageURL)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    private static func compactDateString(from date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        if days < 7 { return "\(days)d" }
        return shortDateFormatter.string(from: date)
    }
}

private struct ThumbnailView: View {
    let urlString: String
    @State private var uiImage: UIImage?

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.top, 2)
            }
        }
        .task(id: urlString) {
            if let cached = ImageCache.shared.cachedImage(for: urlString, maxPixelDimension: 220) {
                self.uiImage = cached
                return
            }
            if await ImageCache.shared.cacheImageIfNeeded(urlString: urlString) {
                self.uiImage = ImageCache.shared.cachedImage(for: urlString, maxPixelDimension: 220)
            }
        }
    }
}
