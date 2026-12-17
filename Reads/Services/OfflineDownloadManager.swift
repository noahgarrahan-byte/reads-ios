import Foundation

actor OfflineDownloadManager {
    static let shared = OfflineDownloadManager()

    private var isSyncing = false

    func syncOfflineQueue(unreadLimit: Int, db: DatabaseManager = .shared) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        // 1. Download article text for saved + latest `unreadLimit` unread articles
        let pendingArticles = (try? db.fetchArticlesNeedingDownload(unreadLimit: unreadLimit)) ?? []
        if !pendingArticles.isEmpty {
            await withTaskGroup(of: Void.self) { group in
                var iterator = pendingArticles.makeIterator()
                for _ in 0..<min(3, pendingArticles.count) {
                    if let article = iterator.next() {
                        group.addTask {
                            await self.downloadArticleContent(article, db: db)
                        }
                    }
                }

                while await group.next() != nil {
                    if let next = iterator.next() {
                        group.addTask {
                            await self.downloadArticleContent(next, db: db)
                        }
                    }
                }
            }
        }

        // 2. Cache thumbnails & inline images for retained articles
        let retained = (try? db.fetchRetainedArticlesWithMedia(unreadLimit: unreadLimit)) ?? []
        var imageURLs: [String] = []
        var seen = Set<String>()

        for article in retained {
            if let lead = article.leadImageURL, seen.insert(lead).inserted {
                imageURLs.append(lead)
            }
            var articleImageCount = 0
            for block in article.blocks {
                if let url = block.imageURL, seen.insert(url).inserted {
                    imageURLs.append(url)
                    articleImageCount += 1
                    if articleImageCount >= 25 { break }
                }
            }
        }

        if !imageURLs.isEmpty {
            await withTaskGroup(of: Void.self) { group in
                var iterator = imageURLs.makeIterator()
                for _ in 0..<min(4, imageURLs.count) {
                    if let url = iterator.next() {
                        group.addTask {
                            await ImageCache.shared.cacheImageIfNeeded(urlString: url)
                        }
                    }
                }

                while await group.next() != nil {
                    if let next = iterator.next() {
                        group.addTask {
                            await ImageCache.shared.cacheImageIfNeeded(urlString: next)
                        }
                    }
                }
            }
        }

        // 3. Prune expired bodies and unreferenced images
        if let retainedImages = try? db.pruneOfflineBodies(unreadLimit: unreadLimit) {
            ImageCache.shared.prune(retaining: retainedImages)
        }
    }

    func ensureArticleDownloaded(articleID: String, db: DatabaseManager = .shared) async {
        guard let article = try? db.fetchArticle(id: articleID) else { return }

        var blocks = article.blocks
        var leadImage = article.leadImageURL

        if article.blocksJSON == nil || article.status == .pending {
            let result = await ArticleExtractor.extract(for: article)
            let json = ArticleBlock.encode(result.blocks)
            try? db.saveExtractedArticle(
                id: article.id,
                blocksJSON: json,
                leadImageURL: result.leadImageURL,
                status: result.status
            )
            blocks = result.blocks
            leadImage = leadImage ?? result.leadImageURL
        }

        if let leadImage {
            await ImageCache.shared.cacheImageIfNeeded(urlString: leadImage)
        }
        for block in blocks.prefix(25) {
            if let img = block.imageURL {
                await ImageCache.shared.cacheImageIfNeeded(urlString: img)
            }
        }
    }

    private func downloadArticleContent(_ article: Article, db: DatabaseManager) async {
        let result = await ArticleExtractor.extract(for: article)
        let json = ArticleBlock.encode(result.blocks)
        try? db.saveExtractedArticle(
            id: article.id,
            blocksJSON: json,
            leadImageURL: result.leadImageURL,
            status: result.status
        )
    }
}
