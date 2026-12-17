import CryptoKit
import Foundation
import GRDB

enum ArticleFilter: Hashable {
    case all
    case unread
    case saved
}

struct ParsedFeedItem {
    var guid: String?
    var url: String
    var title: String
    var author: String?
    var publishedAt: Date
    var summary: String?
    var rawFeedHTML: String?
    var leadImageURL: String?
}

final class DatabaseManager {
    static let shared = DatabaseManager()

    private let dbPool: DatabasePool

    private init() {
        do {
            let fileManager = FileManager.default
            let appSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let dbDir = appSupport.appendingPathComponent("Reads", isDirectory: true)
            try fileManager.createDirectory(at: dbDir, withIntermediateDirectories: true)
            let dbURL = dbDir.appendingPathComponent("reads.sqlite")

            var config = Configuration()
            config.foreignKeysEnabled = true

            dbPool = try DatabasePool(path: dbURL.path, configuration: config)
            try Self.migrator.migrate(dbPool)
        } catch {
            fatalError("Failed to initialize database: \(error)")
        }
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_initial") { db in
            try db.create(table: "feeds") { t in
                t.column("id", .text).primaryKey()
                t.column("title", .text).notNull()
                t.column("feedURL", .text).notNull().unique()
                t.column("siteURL", .text)
                t.column("etag", .text)
                t.column("lastModified", .text)
                t.column("lastFetchedAt", .datetime)
                t.column("lastError", .text)
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "articles") { t in
                t.column("id", .text).primaryKey()
                t.column("feedID", .text).notNull().references("feeds", onDelete: .cascade)
                t.column("guid", .text)
                t.column("url", .text).notNull()
                t.column("title", .text).notNull()
                t.column("author", .text)
                t.column("publishedAt", .datetime).notNull()
                t.column("summary", .text)
                t.column("rawFeedHTML", .text)
                t.column("blocksJSON", .text)
                t.column("leadImageURL", .text)
                t.column("isRead", .boolean).notNull().defaults(to: false)
                t.column("isSaved", .boolean).notNull().defaults(to: false)
                t.column("extractionStatus", .text).notNull().defaults(to: ExtractionStatus.pending.rawValue)
                t.column("downloadedAt", .datetime)
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(index: "idx_articles_published", on: "articles", columns: ["publishedAt"])
            try db.create(index: "idx_articles_feed_published", on: "articles", columns: ["feedID", "publishedAt"])
            try db.create(index: "idx_articles_feed_guid", on: "articles", columns: ["feedID", "guid"])
            try db.create(index: "idx_articles_feed_url", on: "articles", columns: ["feedID", "url"])
            try db.create(index: "idx_articles_unread", on: "articles", columns: ["isRead", "publishedAt"])
            try db.create(index: "idx_articles_saved", on: "articles", columns: ["isSaved", "publishedAt"])
        }

        return migrator
    }

    // MARK: - Feeds

    func fetchAllFeeds() throws -> [Feed] {
        try dbPool.read { db in
            try Feed.order(Column("title").collating(.localizedCaseInsensitiveCompare)).fetchAll(db)
        }
    }

    func fetchFeedsWithCounts() throws -> [FeedWithCounts] {
        try dbPool.read { db in
            let sql = """
            SELECT
                f.*,
                COALESCE(SUM(CASE WHEN a.isRead = 0 THEN 1 ELSE 0 END), 0) AS unreadCount,
                COUNT(a.id) AS totalCount
            FROM feeds f
            LEFT JOIN articles a ON a.feedID = f.id
            GROUP BY f.id
            ORDER BY f.title COLLATE NOCASE ASC
            """
            let rows = try Row.fetchAll(db, sql: sql)
            return try rows.map { row in
                let feed = try Feed(row: row)
                let unread: Int = row["unreadCount"]
                let total: Int = row["totalCount"]
                return FeedWithCounts(feed: feed, unreadCount: unread, totalCount: total)
            }
        }
    }

    func insertOrUpdateFeed(_ feed: Feed) throws -> Feed {
        try dbPool.write { db in
            if var existing = try Feed.filter(Column("feedURL") == feed.feedURL).fetchOne(db) {
                existing.title = feed.title
                if let siteURL = feed.siteURL { existing.siteURL = siteURL }
                try existing.update(db)
                return existing
            } else {
                try feed.insert(db)
                return feed
            }
        }
    }

    func deleteFeed(id: String) throws {
        _ = try dbPool.write { db in
            try Feed.deleteOne(db, key: id)
        }
    }

    func updateFeedSyncState(
        feedID: String,
        title: String? = nil,
        siteURL: String? = nil,
        etag: String?,
        lastModified: String?,
        lastFetchedAt: Date,
        lastError: String?
    ) throws {
        try dbPool.write { db in
            guard var feed = try Feed.fetchOne(db, key: feedID) else { return }
            if let title, !title.isEmpty {
                feed.title = title
            }
            if let siteURL, !siteURL.isEmpty {
                feed.siteURL = siteURL
            }
            feed.etag = etag
            feed.lastModified = lastModified
            feed.lastFetchedAt = lastFetchedAt
            feed.lastError = lastError
            try feed.update(db)
        }
    }

    // MARK: - Articles

    @discardableResult
    func upsertParsedArticles(feedID: String, items: [ParsedFeedItem]) throws -> Int {
        guard !items.isEmpty else { return 0 }
        let now = Date()

        return try dbPool.write { db in
            var insertedCount = 0

            for item in items {
                let normalizedURL = Self.normalizeURL(item.url)
                let cleanedGUID = item.guid?.trimmingCharacters(in: .whitespacesAndNewlines)
                let stableKey = Self.articleID(feedID: feedID, guid: cleanedGUID, url: normalizedURL)

                // Deduplicate by primary id, then by (feedID, guid), then by (feedID, url).
                var existing = try Article.fetchOne(db, key: stableKey)
                if existing == nil, let cleanedGUID, !cleanedGUID.isEmpty {
                    existing = try Article
                        .filter(Column("feedID") == feedID && Column("guid") == cleanedGUID)
                        .fetchOne(db)
                }
                if existing == nil {
                    existing = try Article
                        .filter(Column("feedID") == feedID && Column("url") == normalizedURL)
                        .fetchOne(db)
                }

                if var current = existing {
                    // Refresh metadata without overwriting read/saved state or downloaded body.
                    if !item.title.isEmpty { current.title = item.title }
                    if let author = item.author, !author.isEmpty { current.author = author }
                    if let summary = item.summary, !summary.isEmpty { current.summary = summary }
                    if current.leadImageURL == nil, let img = item.leadImageURL {
                        current.leadImageURL = img
                    }
                    if current.blocksJSON == nil, current.rawFeedHTML == nil, let html = item.rawFeedHTML {
                        current.rawFeedHTML = html
                    }
                    try current.update(db)
                } else {
                    let article = Article(
                        id: stableKey,
                        feedID: feedID,
                        guid: cleanedGUID,
                        url: normalizedURL,
                        title: item.title,
                        author: item.author,
                        publishedAt: item.publishedAt,
                        summary: item.summary,
                        rawFeedHTML: item.rawFeedHTML,
                        blocksJSON: nil,
                        leadImageURL: item.leadImageURL,
                        isRead: false,
                        isSaved: false,
                        extractionStatus: ExtractionStatus.pending.rawValue,
                        downloadedAt: nil,
                        createdAt: now
                    )
                    try article.insert(db)
                    insertedCount += 1
                }
            }

            return insertedCount
        }
    }

    func fetchArticleSummaries(
        filter: ArticleFilter,
        feedID: String? = nil,
        searchText: String = "",
        limit: Int = 500
    ) throws -> [ArticleSummaryRow] {
        try dbPool.read { db in
            var clauses: [String] = []
            var arguments: [DatabaseValueConvertible] = []

            switch filter {
            case .all:
                break
            case .unread:
                clauses.append("a.isRead = 0")
            case .saved:
                clauses.append("a.isSaved = 1")
            }

            if let feedID {
                clauses.append("a.feedID = ?")
                arguments.append(feedID)
            }

            let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSearch.isEmpty {
                clauses.append("(a.title LIKE ? OR f.title LIKE ? OR COALESCE(a.summary, '') LIKE ?)")
                let pattern = "%\(trimmedSearch)%"
                arguments.append(pattern)
                arguments.append(pattern)
                arguments.append(pattern)
            }

            let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            arguments.append(limit)

            let sql = """
            SELECT
                a.id,
                a.feedID,
                f.title AS feedTitle,
                a.url,
                a.title,
                a.author,
                a.publishedAt,
                a.summary,
                a.leadImageURL,
                a.isRead,
                a.isSaved,
                a.extractionStatus,
                (a.blocksJSON IS NOT NULL) AS hasOfflineBody
            FROM articles a
            JOIN feeds f ON f.id = a.feedID
            \(whereSQL)
            ORDER BY a.publishedAt DESC, a.createdAt DESC
            LIMIT ?
            """

            return try ArticleSummaryRow.fetchAll(db, sql: sql, arguments: StatementArguments(arguments))
        }
    }

    func fetchArticle(id: String) throws -> Article? {
        try dbPool.read { db in
            try Article.fetchOne(db, key: id)
        }
    }

    func fetchFeedTitle(feedID: String) throws -> String? {
        try dbPool.read { db in
            try String.fetchOne(db, sql: "SELECT title FROM feeds WHERE id = ?", arguments: [feedID])
        }
    }

    func setArticleRead(id: String, isRead: Bool) throws {
        try dbPool.write { db in
            try db.execute(
                sql: "UPDATE articles SET isRead = ? WHERE id = ?",
                arguments: [isRead, id]
            )
        }
    }

    func markArticlesRead(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try dbPool.write { db in
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            try db.execute(
                sql: "UPDATE articles SET isRead = 1 WHERE id IN (\(placeholders)) AND isRead = 0",
                arguments: StatementArguments(ids)
            )
        }
    }

    func markAllRead(feedID: String? = nil) throws {
        try dbPool.write { db in
            if let feedID {
                try db.execute(
                    sql: "UPDATE articles SET isRead = 1 WHERE feedID = ? AND isRead = 0",
                    arguments: [feedID]
                )
            } else {
                try db.execute(sql: "UPDATE articles SET isRead = 1 WHERE isRead = 0")
            }
        }
    }

    func setArticleSaved(id: String, isSaved: Bool) throws {
        try dbPool.write { db in
            try db.execute(
                sql: "UPDATE articles SET isSaved = ? WHERE id = ?",
                arguments: [isSaved, id]
            )
        }
    }

    // MARK: - Offline Management

    func fetchArticlesNeedingDownload(unreadLimit: Int) throws -> [Article] {
        try dbPool.read { db in
            let sql = """
            SELECT * FROM (
                SELECT * FROM articles
                WHERE isSaved = 1 AND extractionStatus = ?
                UNION
                SELECT * FROM (
                    SELECT * FROM articles
                    WHERE isRead = 0
                    ORDER BY publishedAt DESC, createdAt DESC
                    LIMIT ?
                )
                WHERE extractionStatus = ?
            )
            ORDER BY isSaved DESC, publishedAt DESC
            """
            return try Article.fetchAll(
                db,
                sql: sql,
                arguments: [ExtractionStatus.pending.rawValue, unreadLimit, ExtractionStatus.pending.rawValue]
            )
        }
    }

    func fetchRetainedArticlesWithMedia(unreadLimit: Int) throws -> [Article] {
        try dbPool.read { db in
            let sql = """
            SELECT * FROM articles
            WHERE isSaved = 1
            UNION
            SELECT * FROM (
                SELECT * FROM articles
                WHERE isRead = 0
                ORDER BY publishedAt DESC, createdAt DESC
                LIMIT ?
            )
            """
            return try Article.fetchAll(db, sql: sql, arguments: [unreadLimit])
        }
    }

    func saveExtractedArticle(
        id: String,
        blocksJSON: String?,
        leadImageURL: String?,
        status: ExtractionStatus
    ) throws {
        try dbPool.write { db in
            guard var article = try Article.fetchOne(db, key: id) else { return }
            article.blocksJSON = blocksJSON
            if article.leadImageURL == nil, let leadImageURL {
                article.leadImageURL = leadImageURL
            }
            article.extractionStatus = status.rawValue
            article.downloadedAt = Date()
            if status != .pending {
                article.rawFeedHTML = nil
            }
            try article.update(db)
        }
    }

    func pruneOfflineBodies(unreadLimit: Int) throws -> Set<String> {
        try dbPool.write { db in
            // Keep body content for all saved articles AND latest `unreadLimit` unread articles.
            // Also keep the latest 50 read articles' bodies briefly so back-navigation feels instant.
            let keepIDsSQL = """
            SELECT id FROM articles WHERE isSaved = 1
            UNION
            SELECT id FROM (
                SELECT id FROM articles WHERE isRead = 0 ORDER BY publishedAt DESC, createdAt DESC LIMIT ?
            )
            UNION
            SELECT id FROM (
                SELECT id FROM articles WHERE isRead = 1 ORDER BY publishedAt DESC, createdAt DESC LIMIT 50
            )
            """
            let keepIDs = Set(try String.fetchAll(db, sql: keepIDsSQL, arguments: [unreadLimit]))

            let articlesWithBodies = try Article
                .filter(Column("blocksJSON") != nil)
                .fetchAll(db)

            var retainedImageURLs = Set<String>()

            for var article in articlesWithBodies {
                if keepIDs.contains(article.id) {
                    if let lead = article.leadImageURL {
                        retainedImageURLs.insert(lead)
                    }
                    for block in article.blocks {
                        if let img = block.imageURL {
                            retainedImageURLs.insert(img)
                        }
                    }
                } else {
                    article.blocksJSON = nil
                    article.rawFeedHTML = nil
                    article.extractionStatus = ExtractionStatus.pending.rawValue
                    article.downloadedAt = nil
                    try article.update(db)
                }
            }

            // Also keep lead thumbnails for visible recent articles (top 200)
            let recentThumbs = try String.fetchAll(
                db,
                sql: "SELECT leadImageURL FROM articles WHERE leadImageURL IS NOT NULL ORDER BY publishedAt DESC LIMIT 200"
            )
            for thumb in recentThumbs {
                retainedImageURLs.insert(thumb)
            }

            return retainedImageURLs
        }
    }

    func offlineStats() throws -> (downloadedCount: Int, savedCount: Int, totalCount: Int) {
        try dbPool.read { db in
            let downloaded = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM articles WHERE blocksJSON IS NOT NULL"
            ) ?? 0
            let saved = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM articles WHERE isSaved = 1"
            ) ?? 0
            let total = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM articles") ?? 0
            return (downloaded, saved, total)
        }
    }

    // MARK: - Helpers

    private static func normalizeURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed) else { return trimmed }
        components.fragment = nil
        if let queryItems = components.queryItems {
            let filtered = queryItems.filter { item in
                let name = item.name.lowercased()
                return !name.hasPrefix("utm_") && name != "fbclid" && name != "gclid"
            }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }
        return components.string ?? trimmed
    }

    private static func articleID(feedID: String, guid: String?, url: String) -> String {
        let basis = (guid?.isEmpty == false) ? "\(feedID)::guid::\(guid!)" : "\(feedID)::url::\(url)"
        let digest = SHA256.hash(data: Data(basis.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
