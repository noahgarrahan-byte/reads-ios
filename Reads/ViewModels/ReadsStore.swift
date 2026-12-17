import Foundation
import Network
import SwiftUI

@MainActor
final class ReadsStore: ObservableObject {
    @Published var allArticles: [ArticleSummaryRow] = []
    @Published var unreadArticles: [ArticleSummaryRow] = []
    @Published var savedArticles: [ArticleSummaryRow] = []
    @Published var feeds: [FeedWithCounts] = []

    @Published var isSyncing = false
    @Published var isDownloadingOffline = false
    @Published var isOnline = true
    @Published var statusBanner: String?

    @Published var downloadedCount = 0
    @Published var savedCount = 0
    @Published var totalArticlesCount = 0
    @Published var imageCacheSize = "0 KB"

    private let db = DatabaseManager.shared
    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.local.reads.network")
    private var bannerDismissTask: Task<Void, Never>?
    private var offlineTask: Task<Void, Never>?

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.isOnline = online
            }
        }
        monitor.start(queue: monitorQueue)
        reloadFromDatabase()
    }

    deinit {
        monitor.cancel()
    }

    var totalUnreadCount: Int {
        feeds.reduce(0) { $0 + $1.unreadCount }
    }

    private var offlineLimit: Int {
        let saved = UserDefaults.standard.integer(forKey: AppStorageKeys.offlineLimit)
        return saved > 0 ? saved : 100
    }

    func reloadFromDatabase(searchText: String = "") {
        do {
            allArticles = try db.fetchArticleSummaries(filter: .all, searchText: searchText)
            unreadArticles = try db.fetchArticleSummaries(filter: .unread, searchText: searchText)
            savedArticles = try db.fetchArticleSummaries(filter: .saved, searchText: searchText)
            feeds = try db.fetchFeedsWithCounts()
            let stats = try db.offlineStats()
            downloadedCount = stats.downloadedCount
            savedCount = stats.savedCount
            totalArticlesCount = stats.totalCount
            imageCacheSize = ImageCache.shared.formattedDiskUsage()
        } catch {
            showBanner("Database error: \(error.localizedDescription)")
        }
    }

    func articles(forFeedID feedID: String, filter: ArticleFilter = .all, searchText: String = "") -> [ArticleSummaryRow] {
        (try? db.fetchArticleSummaries(filter: filter, feedID: feedID, searchText: searchText)) ?? []
    }

    func refreshIfNeededOnForeground() async {
        let lastSync = UserDefaults.standard.double(forKey: AppStorageKeys.lastSyncAt)
        let elapsed = Date().timeIntervalSince1970 - lastSync
        // Refresh automatically if more than 15 minutes since last sync
        guard lastSync == 0 || elapsed > 15 * 60 else { return }
        await refreshAll(manual: false)
    }

    func refreshAll(manual: Bool) async {
        guard !isSyncing else { return }
        guard !feeds.isEmpty else {
            if manual {
                showBanner("Add a feed in the Feeds tab to get started.")
            }
            return
        }
        guard isOnline else {
            if manual {
                showBanner("Offline — showing cached articles")
            }
            return
        }

        isSyncing = true
        let summary = await FeedSyncService.shared.syncAllFeeds(db: db)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: AppStorageKeys.lastSyncAt)
        isSyncing = false

        reloadFromDatabase()

        if manual {
            if summary.failedFeedsCount > 0 && summary.newArticlesCount == 0 {
                showBanner("Refreshed with \(summary.failedFeedsCount) feed error(s)")
            } else if summary.newArticlesCount > 0 {
                showBanner("\(summary.newArticlesCount) new article\(summary.newArticlesCount == 1 ? "" : "s")")
            } else {
                showBanner("Up to date")
            }
        }

        triggerOfflineDownload()
    }

    func triggerOfflineDownload() {
        guard isOnline else { return }
        offlineTask?.cancel()
        let limit = offlineLimit
        offlineTask = Task {
            isDownloadingOffline = true
            await OfflineDownloadManager.shared.syncOfflineQueue(unreadLimit: limit, db: db)
            isDownloadingOffline = false
            refreshStatsOnly()
        }
    }

    func addFeed(urlString: String) async throws -> Feed {
        let discovered = try await FeedDiscovery.resolveAndParse(input: urlString)
        let newFeed = Feed(
            title: discovered.parsed.title,
            feedURL: discovered.feedURL.absoluteString,
            siteURL: discovered.parsed.siteURL,
            lastFetchedAt: Date(),
            lastError: nil
        )
        let savedFeed = try db.insertOrUpdateFeed(newFeed)
        _ = try db.upsertParsedArticles(feedID: savedFeed.id, items: discovered.parsed.items)
        reloadFromDatabase()
        triggerOfflineDownload()
        return savedFeed
    }

    func deleteFeed(id: String) {
        do {
            try db.deleteFeed(id: id)
            reloadFromDatabase()
            if let retained = try? db.pruneOfflineBodies(unreadLimit: offlineLimit) {
                ImageCache.shared.prune(retaining: retained)
            }
            refreshStatsOnly()
        } catch {
            showBanner("Could not remove feed")
        }
    }

    func setArticleRead(id: String, isRead: Bool) {
        do {
            try db.setArticleRead(id: id, isRead: isRead)
            updateArticleInMemory(id: id) { row in
                row.isRead = isRead
            }
            feeds = (try? db.fetchFeedsWithCounts()) ?? feeds
        } catch {
            showBanner("Could not update read state")
        }
    }

    func markArticlesReadFromScroll(ids: [String]) {
        guard !ids.isEmpty else { return }
        let unreadIDs = ids.filter { id in
            allArticles.first(where: { $0.id == id })?.isRead == false
        }
        guard !unreadIDs.isEmpty else { return }

        do {
            try db.markArticlesRead(ids: unreadIDs)
            let idSet = Set(unreadIDs)
            for idx in allArticles.indices where idSet.contains(allArticles[idx].id) {
                allArticles[idx].isRead = true
            }
            for idx in unreadArticles.indices where idSet.contains(unreadArticles[idx].id) {
                unreadArticles[idx].isRead = true
            }
            for idx in savedArticles.indices where idSet.contains(savedArticles[idx].id) {
                savedArticles[idx].isRead = true
            }
            feeds = (try? db.fetchFeedsWithCounts()) ?? feeds
        } catch {
            // Non-fatal
        }
    }

    func markAllRead(feedID: String? = nil) {
        do {
            try db.markAllRead(feedID: feedID)
            reloadFromDatabase()
            showBanner("Marked all as read")
        } catch {
            showBanner("Could not mark all read")
        }
    }

    func toggleSaved(id: String) {
        let currentSaved = allArticles.first(where: { $0.id == id })?.isSaved
            ?? savedArticles.first(where: { $0.id == id })?.isSaved
            ?? false
        let nextSaved = !currentSaved

        do {
            try db.setArticleSaved(id: id, isSaved: nextSaved)
            updateArticleInMemory(id: id) { row in
                row.isSaved = nextSaved
            }
            savedArticles = (try? db.fetchArticleSummaries(filter: .saved)) ?? savedArticles
            refreshStatsOnly()

            if nextSaved && isOnline {
                Task {
                    await OfflineDownloadManager.shared.ensureArticleDownloaded(articleID: id, db: db)
                    refreshStatsOnly()
                }
            }
        } catch {
            showBanner("Could not update saved state")
        }
    }

    func loadArticleForReader(id: String) async -> (article: Article, feedTitle: String)? {
        guard let article = try? db.fetchArticle(id: id) else { return nil }
        let feedTitle = (try? db.fetchFeedTitle(feedID: article.feedID)) ?? "Article"

        if article.blocksJSON == nil && isOnline && article.status != .failed {
            await OfflineDownloadManager.shared.ensureArticleDownloaded(articleID: id, db: db)
            if let updated = try? db.fetchArticle(id: id) {
                refreshStatsOnly()
                return (updated, feedTitle)
            }
        }

        return (article, feedTitle)
    }

    func clearCacheAndRedownload() {
        ImageCache.shared.clearAll()
        refreshStatsOnly()
        triggerOfflineDownload()
        showBanner("Image cache cleared")
    }

    // MARK: - Helpers

    private func refreshStatsOnly() {
        if let stats = try? db.offlineStats() {
            downloadedCount = stats.downloadedCount
            savedCount = stats.savedCount
            totalArticlesCount = stats.totalCount
        }
        imageCacheSize = ImageCache.shared.formattedDiskUsage()
    }

    private func updateArticleInMemory(id: String, mutate: (inout ArticleSummaryRow) -> Void) {
        if let idx = allArticles.firstIndex(where: { $0.id == id }) {
            mutate(&allArticles[idx])
        }
        if let idx = unreadArticles.firstIndex(where: { $0.id == id }) {
            mutate(&unreadArticles[idx])
        }
        if let idx = savedArticles.firstIndex(where: { $0.id == id }) {
            mutate(&savedArticles[idx])
        }
    }

    func showBanner(_ message: String) {
        statusBanner = message
        bannerDismissTask?.cancel()
        bannerDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            statusBanner = nil
        }
    }
}
