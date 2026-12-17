import Foundation
import GRDB

enum ExtractionStatus: String, Codable, Hashable {
    case pending
    case feedContent
    case extracted
    case failed
}

struct Article: Codable, FetchableRecord, PersistableRecord, Identifiable, Hashable {
    static let databaseTableName = "articles"

    var id: String
    var feedID: String
    var guid: String?
    var url: String
    var title: String
    var author: String?
    var publishedAt: Date
    var summary: String?
    var rawFeedHTML: String?
    var blocksJSON: String?
    var leadImageURL: String?
    var isRead: Bool
    var isSaved: Bool
    var extractionStatus: String
    var downloadedAt: Date?
    var createdAt: Date

    var status: ExtractionStatus {
        ExtractionStatus(rawValue: extractionStatus) ?? .pending
    }

    var blocks: [ArticleBlock] {
        ArticleBlock.decode(blocksJSON)
    }

    var isOfflineReady: Bool {
        blocksJSON != nil && (status == .feedContent || status == .extracted)
    }
}

/// Lightweight list projection omitting large `blocksJSON` and `rawFeedHTML` payloads.
struct ArticleSummaryRow: FetchableRecord, Decodable, Identifiable, Hashable {
    var id: String
    var feedID: String
    var feedTitle: String
    var url: String
    var title: String
    var author: String?
    var publishedAt: Date
    var summary: String?
    var leadImageURL: String?
    var isRead: Bool
    var isSaved: Bool
    var extractionStatus: String
    var hasOfflineBody: Bool

    var status: ExtractionStatus {
        ExtractionStatus(rawValue: extractionStatus) ?? .pending
    }
}
