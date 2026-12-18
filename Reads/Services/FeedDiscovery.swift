import Foundation
import SwiftSoup

enum FeedDiscoveryError: LocalizedError {
    case invalidURL
    case noFeedFound
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Please enter a valid website or feed URL."
        case .noFeedFound:
            return "No RSS or Atom feed was found at that address."
        case .networkError(let error):
            return error.localizedDescription
        }
    }
}

struct DiscoveredFeed {
    let feedURL: URL
    let parsed: ParsedFeed
}

enum FeedDiscovery {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = [
            "User-Agent": "Croissant/1.0 (iOS RSS Reader)",
            "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, text/html;q=0.8"
        ]
        return URLSession(configuration: config)
    }()

    /// Accepts either a direct RSS/Atom URL or a site homepage URL and resolves a valid parsed feed.
    static func resolveAndParse(input: String) async throws -> DiscoveredFeed {
        let normalizedInput = normalizeInputURL(input)
        guard let url = URL(string: normalizedInput),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw FeedDiscoveryError.invalidURL
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw FeedDiscoveryError.networkError(error)
        }

        let finalURL = response.url ?? url

        // 1. Try parsing directly as RSS/Atom
        if let parsed = try? FeedParser.parse(data: data, feedURL: finalURL) {
            return DiscoveredFeed(feedURL: finalURL, parsed: parsed)
        }

        // 2. Parse HTML for <link rel="alternate" type="application/rss+xml|application/atom+xml">
        var candidateURLs: [URL] = []
        if let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
           let doc = try? SwiftSoup.parse(html, finalURL.absoluteString) {
            let selectors = [
                "link[rel~=alternate][type=\"application/rss+xml\"]",
                "link[rel~=alternate][type=\"application/atom+xml\"]",
                "link[rel~=alternate][type=\"application/xml\"]",
                "link[rel~=alternate][type=\"text/xml\"]"
            ]
            for selector in selectors {
                if let links = try? doc.select(selector) {
                    for link in links.array() {
                        if let href = try? link.attr("abs:href"),
                           let candidate = URL(string: href) {
                            candidateURLs.append(candidate)
                        }
                    }
                }
            }
        }

        // 3. Common feed path fallbacks (Substack / WordPress / Ghost / Atom)
        let baseRoot = URL(string: "/", relativeTo: finalURL)?.absoluteURL ?? finalURL
        let commonPaths = ["feed", "rss", "rss.xml", "feed.xml", "atom.xml", "index.xml"]
        for path in commonPaths {
            candidateURLs.append(baseRoot.appendingPathComponent(path))
        }

        var seen = Set<String>()
        for candidate in candidateURLs where seen.insert(candidate.absoluteString).inserted {
            guard let (cData, cResp) = try? await session.data(from: candidate) else { continue }
            let resolvedURL = cResp.url ?? candidate
            if let parsed = try? FeedParser.parse(data: cData, feedURL: resolvedURL) {
                return DiscoveredFeed(feedURL: resolvedURL, parsed: parsed)
            }
        }

        throw FeedDiscoveryError.noFeedFound
    }

    private static func normalizeInputURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return trimmed
        }
        return "https://" + trimmed
    }
}
