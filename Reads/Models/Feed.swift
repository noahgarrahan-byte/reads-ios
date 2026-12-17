import Foundation
import GRDB

struct Feed: Codable, FetchableRecord, PersistableRecord, Identifiable, Hashable {
    static let databaseTableName = "feeds"

    var id: String
    var title: String
    var feedURL: String
    var siteURL: String?
    var etag: String?
    var lastModified: String?
    var lastFetchedAt: Date?
    var lastError: String?
    var createdAt: Date

    init(
        id: String = UUID().uuidString,
        title: String,
        feedURL: String,
        siteURL: String? = nil,
        etag: String? = nil,
        lastModified: String? = nil,
        lastFetchedAt: Date? = nil,
        lastError: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.feedURL = feedURL
        self.siteURL = siteURL
        self.etag = etag
        self.lastModified = lastModified
        self.lastFetchedAt = lastFetchedAt
        self.lastError = lastError
        self.createdAt = createdAt
    }
}

struct FeedWithCounts: FetchableRecord, Decodable, Identifiable, Hashable {
    var id: String { feed.id }
    var feed: Feed
    var unreadCount: Int
    var totalCount: Int
}

struct SuggestedFeed: Identifiable, Hashable {
    var id: String { url }
    let name: String
    let subtitle: String
    let url: String

    static let examples: [SuggestedFeed] = [
        SuggestedFeed(
            name: "The Verge",
            subtitle: "Technology, science, art, and culture",
            url: "https://www.theverge.com/rss/index.xml"
        ),
        SuggestedFeed(
            name: "Wired",
            subtitle: "Top stories from Wired",
            url: "https://www.wired.com/feed/rss"
        ),
        SuggestedFeed(
            name: "LessWrong",
            subtitle: "Curated and frontpage posts",
            url: "https://www.lesswrong.com/feed.xml"
        ),
        SuggestedFeed(
            name: "Astral Codex Ten",
            subtitle: "Substack publication example",
            url: "https://www.astralcodexten.com/feed"
        )
    ]
}
