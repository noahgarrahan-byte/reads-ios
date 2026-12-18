import Foundation

struct FeedSyncSummary {
    var totalFeeds: Int
    var newArticlesCount: Int
    var failedFeedsCount: Int
}

actor FeedSyncService {
    static let shared = FeedSyncService()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = [
            "User-Agent": "Croissant/1.0 (iOS RSS Reader)",
            "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml;q=0.9"
        ]
        return URLSession(configuration: config)
    }()

    func syncAllFeeds(db: DatabaseManager = .shared) async -> FeedSyncSummary {
        let feeds = (try? db.fetchAllFeeds()) ?? []
        guard !feeds.isEmpty else {
            return FeedSyncSummary(totalFeeds: 0, newArticlesCount: 0, failedFeedsCount: 0)
        }

        var totalNew = 0
        var failures = 0

        await withTaskGroup(of: (Int, Bool).self) { group in
            // Limit concurrency to 4 feeds at a time for low resource usage
            var iterator = feeds.makeIterator()
            for _ in 0..<min(4, feeds.count) {
                if let feed = iterator.next() {
                    group.addTask {
                        await self.syncSingleFeed(feed, db: db)
                    }
                }
            }

            while let (added, didFail) = await group.next() {
                totalNew += added
                if didFail { failures += 1 }
                if let nextFeed = iterator.next() {
                    group.addTask {
                        await self.syncSingleFeed(nextFeed, db: db)
                    }
                }
            }
        }

        return FeedSyncSummary(
            totalFeeds: feeds.count,
            newArticlesCount: totalNew,
            failedFeedsCount: failures
        )
    }

    @discardableResult
    func syncSingleFeed(_ feed: Feed, db: DatabaseManager = .shared) async -> (Int, Bool) {
        guard let url = URL(string: feed.feedURL) else {
            try? db.updateFeedSyncState(
                feedID: feed.id,
                etag: feed.etag,
                lastModified: feed.lastModified,
                lastFetchedAt: Date(),
                lastError: "Invalid feed URL."
            )
            return (0, true)
        }

        var request = URLRequest(url: url)
        if let etag = feed.etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastModified = feed.lastModified, !lastModified.isEmpty {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }

            if http.statusCode == 304 {
                try? db.updateFeedSyncState(
                    feedID: feed.id,
                    etag: feed.etag,
                    lastModified: feed.lastModified,
                    lastFetchedAt: Date(),
                    lastError: nil
                )
                return (0, false)
            }

            guard (200...299).contains(http.statusCode) else {
                throw NSError(
                    domain: "FeedSync",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"]
                )
            }

            let parsed = try FeedParser.parse(data: data, feedURL: http.url ?? url)
            let inserted = try db.upsertParsedArticles(feedID: feed.id, items: parsed.items)

            let newEtag = http.value(forHTTPHeaderField: "ETag") ?? feed.etag
            let newLastModified = http.value(forHTTPHeaderField: "Last-Modified") ?? feed.lastModified

            try? db.updateFeedSyncState(
                feedID: feed.id,
                title: parsed.title,
                siteURL: parsed.siteURL ?? feed.siteURL,
                etag: newEtag,
                lastModified: newLastModified,
                lastFetchedAt: Date(),
                lastError: nil
            )

            return (inserted, false)
        } catch {
            try? db.updateFeedSyncState(
                feedID: feed.id,
                etag: feed.etag,
                lastModified: feed.lastModified,
                lastFetchedAt: Date(),
                lastError: error.localizedDescription
            )
            return (0, true)
        }
    }
}
