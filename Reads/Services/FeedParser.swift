import Foundation
import SwiftSoup

struct ParsedFeed {
    var title: String
    var siteURL: String?
    var items: [ParsedFeedItem]
}

enum FeedParserError: LocalizedError {
    case emptyData
    case invalidFeed

    var errorDescription: String? {
        switch self {
        case .emptyData:
            return "The feed returned no data."
        case .invalidFeed:
            return "This URL does not appear to be a valid RSS or Atom feed."
        }
    }
}

final class FeedParser: NSObject, XMLParserDelegate {
    private enum FeedKind {
        case unknown
        case rss
        case atom
    }

    private let baseURL: URL
    private var feedKind: FeedKind = .unknown
    private var feedTitle = ""
    private var feedSiteURL: String?

    private var items: [ParsedFeedItem] = []

    // Current context
    private var inChannel = false
    private var inItem = false
    private var inAuthor = false
    private var inImage = false
    private var elementStack: [String] = []
    private var currentText = ""

    // Current item fields
    private var itemTitle = ""
    private var itemLink = ""
    private var itemGUID = ""
    private var itemAuthor = ""
    private var itemDateString = ""
    private var itemSummary = ""
    private var itemContentHTML = ""
    private var itemLeadImageURL: String?

    // XHTML Atom <content type="xhtml"> capture
    private var capturingXHTML = false
    private var xhtmlDepth = 0
    private var xhtmlBuffer = ""

    private init(baseURL: URL) {
        self.baseURL = baseURL
    }

    static func parse(data: Data, feedURL: URL) throws -> ParsedFeed {
        guard !data.isEmpty else {
            throw FeedParserError.emptyData
        }
        let parser = FeedParser(baseURL: feedURL)
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parser
        xmlParser.shouldResolveExternalEntities = false

        let success = xmlParser.parse()
        if parser.feedKind == .unknown && parser.items.isEmpty {
            throw FeedParserError.invalidFeed
        }
        if !success && parser.items.isEmpty {
            throw xmlParser.parserError ?? FeedParserError.invalidFeed
        }

        let resolvedTitle = parser.feedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = feedURL.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? "Feed"

        return ParsedFeed(
            title: resolvedTitle.isEmpty ? fallbackTitle : resolvedTitle,
            siteURL: parser.feedSiteURL,
            items: parser.items
        )
    }

    // MARK: - XMLParserDelegate

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()

        if capturingXHTML {
            xhtmlDepth += 1
            xhtmlBuffer += "<\(elementName)"
            for (key, value) in attributeDict {
                xhtmlBuffer += " \(key)=\"\(Self.escapeXMLAttr(value))\""
            }
            xhtmlBuffer += ">"
            return
        }

        elementStack.append(lower)
        currentText = ""

        switch lower {
        case "rss", "rdf:rdf":
            feedKind = .rss
        case "feed":
            feedKind = .atom
        case "channel":
            inChannel = true
        case "image":
            if !inItem {
                inImage = true
            }
        case "item", "entry":
            inItem = true
            resetItemFields()
        case "author":
            if inItem {
                inAuthor = true
            }
        case "content":
            if inItem && feedKind == .atom && attributeDict["type"]?.lowercased() == "xhtml" {
                capturingXHTML = true
                xhtmlDepth = 0
                xhtmlBuffer = ""
            }
        case "link":
            handleLinkElement(attributes: attributeDict)
        case "enclosure":
            if inItem,
               let url = attributeDict["url"],
               let type = attributeDict["type"]?.lowercased(),
               type.hasPrefix("image/") {
                setLeadImageIfNil(url)
            }
        case "media:thumbnail", "media:content":
            if inItem, let url = attributeDict["url"] {
                let medium = attributeDict["medium"]?.lowercased()
                let type = attributeDict["type"]?.lowercased() ?? ""
                if medium == nil || medium == "image" || type.hasPrefix("image/") || lower == "media:thumbnail" {
                    setLeadImageIfNil(url)
                }
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturingXHTML {
            xhtmlBuffer += string
        } else {
            currentText += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let str = String(data: CDATABlock, encoding: .utf8) ?? String(data: CDATABlock, encoding: .isoLatin1) {
            if capturingXHTML {
                xhtmlBuffer += str
            } else {
                currentText += str
            }
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lower = elementName.lowercased()

        if capturingXHTML {
            if xhtmlDepth == 0 && lower == "content" {
                capturingXHTML = false
                if itemContentHTML.isEmpty {
                    itemContentHTML = xhtmlBuffer
                }
                xhtmlBuffer = ""
                _ = elementStack.popLast()
                return
            } else {
                xhtmlBuffer += "</\(elementName)>"
                xhtmlDepth -= 1
                return
            }
        }

        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inItem {
            switch lower {
            case "item", "entry":
                finalizeCurrentItem()
                inItem = false
                inAuthor = false
            case "author":
                if inAuthor && itemAuthor.isEmpty && !trimmed.isEmpty {
                    itemAuthor = Self.cleanAuthor(trimmed)
                }
                inAuthor = false
            case "name":
                if inAuthor && !trimmed.isEmpty {
                    itemAuthor = trimmed
                }
            case "dc:creator":
                if itemAuthor.isEmpty && !trimmed.isEmpty {
                    itemAuthor = trimmed
                }
            case "title":
                if itemTitle.isEmpty {
                    itemTitle = Self.decodePlainText(trimmed)
                }
            case "link":
                if itemLink.isEmpty && !trimmed.isEmpty {
                    itemLink = Self.resolveURL(trimmed, base: baseURL) ?? trimmed
                }
            case "guid", "id":
                if itemGUID.isEmpty && !trimmed.isEmpty {
                    itemGUID = trimmed
                }
            case "pubdate", "published", "dc:date", "updated":
                if itemDateString.isEmpty && !trimmed.isEmpty {
                    itemDateString = trimmed
                } else if lower == "published" && !trimmed.isEmpty {
                    // Prefer published over updated in Atom
                    itemDateString = trimmed
                }
            case "description", "summary":
                if itemSummary.isEmpty && !trimmed.isEmpty {
                    itemSummary = trimmed
                }
            case "content:encoded", "content":
                if itemContentHTML.isEmpty && !trimmed.isEmpty {
                    itemContentHTML = trimmed
                }
            default:
                break
            }
        } else if inImage {
            if lower == "image" {
                inImage = false
            }
        } else {
            switch lower {
            case "channel":
                inChannel = false
            case "title":
                if (inChannel || feedKind == .atom) && feedTitle.isEmpty && !trimmed.isEmpty {
                    feedTitle = Self.decodePlainText(trimmed)
                }
            case "link":
                if (inChannel || feedKind == .atom) && feedSiteURL == nil && !trimmed.isEmpty {
                    feedSiteURL = Self.resolveURL(trimmed, base: baseURL) ?? trimmed
                }
            default:
                break
            }
        }

        _ = elementStack.popLast()
        currentText = ""
    }

    // MARK: - Helpers

    private func handleLinkElement(attributes: [String: String]) {
        guard let href = attributes["href"], !href.isEmpty else { return }
        let rel = attributes["rel"]?.lowercased() ?? "alternate"
        let resolved = Self.resolveURL(href, base: baseURL) ?? href

        if inItem {
            if rel == "enclosure" {
                if let type = attributes["type"]?.lowercased(), type.hasPrefix("image/") {
                    setLeadImageIfNil(resolved)
                }
            } else if rel == "alternate" || itemLink.isEmpty {
                itemLink = resolved
            }
        } else if !inImage && (inChannel || feedKind == .atom) {
            if rel == "alternate" {
                feedSiteURL = resolved
            }
        }
    }

    private func resetItemFields() {
        itemTitle = ""
        itemLink = ""
        itemGUID = ""
        itemAuthor = ""
        itemDateString = ""
        itemSummary = ""
        itemContentHTML = ""
        itemLeadImageURL = nil
    }

    private func finalizeCurrentItem() {
        let link = itemLink.isEmpty ? (Self.looksLikeHTTPURL(itemGUID) ? itemGUID : "") : itemLink
        guard !link.isEmpty else { return }

        let title = itemTitle.isEmpty ? link : itemTitle
        let bestHTML = !itemContentHTML.isEmpty ? itemContentHTML : (itemSummary.contains("<") ? itemSummary : nil)
        let plainSummarySource = !itemSummary.isEmpty ? itemSummary : itemContentHTML
        let summary = Self.makePlainSummary(from: plainSummarySource)

        if itemLeadImageURL == nil, let bestHTML {
            itemLeadImageURL = Self.extractFirstImageURL(from: bestHTML, baseURL: URL(string: link) ?? baseURL)
        }

        let publishedAt = Self.parseDate(itemDateString) ?? Date()

        let item = ParsedFeedItem(
            guid: itemGUID.isEmpty ? nil : itemGUID,
            url: link,
            title: title,
            author: itemAuthor.isEmpty ? nil : itemAuthor,
            publishedAt: publishedAt,
            summary: summary,
            rawFeedHTML: bestHTML,
            leadImageURL: itemLeadImageURL
        )
        items.append(item)
    }

    private func setLeadImageIfNil(_ rawURL: String) {
        guard itemLeadImageURL == nil else { return }
        if let resolved = Self.resolveURL(rawURL, base: baseURL), Self.looksLikeHTTPURL(resolved) {
            itemLeadImageURL = resolved
        }
    }

    private static func resolveURL(_ raw: String, base: URL) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = URL(string: trimmed), direct.scheme != nil {
            return direct.absoluteString
        }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL.absoluteString
    }

    private static func looksLikeHTTPURL(_ str: String) -> Bool {
        guard let url = URL(string: str), let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private static func cleanAuthor(_ raw: String) -> String {
        // Strip email patterns like "name@example.com (Real Name)"
        if let start = raw.firstIndex(of: "("), let end = raw.lastIndex(of: ")"), start < end {
            let inside = String(raw[raw.index(after: start)..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !inside.isEmpty { return inside }
        }
        return decodePlainText(raw)
    }

    private static func decodePlainText(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if raw.contains("<") || raw.contains("&") {
            if let doc = try? SwiftSoup.parseBodyFragment(raw),
               let text = try? doc.text() {
                return collapseWhitespace(text)
            }
        }
        return collapseWhitespace(raw)
    }

    private static func makePlainSummary(from htmlOrText: String) -> String? {
        let text = decodePlainText(htmlOrText)
        guard !text.isEmpty else { return nil }
        if text.count <= 240 { return text }
        let idx = text.index(text.startIndex, offsetBy: 240)
        let prefix = String(text[..<idx])
        if let lastSpace = prefix.lastIndex(of: " ") {
            return String(prefix[..<lastSpace]) + "…"
        }
        return prefix + "…"
    }

    private static func extractFirstImageURL(from html: String, baseURL: URL) -> String? {
        guard let doc = try? SwiftSoup.parseBodyFragment(html),
              let imgs = try? doc.select("img") else {
            return nil
        }
        for img in imgs.array() {
            if let src = try? img.attr("src"), !src.isEmpty,
               !src.hasPrefix("data:"),
               let resolved = resolveURL(src, base: baseURL),
               looksLikeHTTPURL(resolved) {
                return resolved
            }
        }
        return nil
    }

    private static func collapseWhitespace(_ string: String) -> String {
        string
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func escapeXMLAttr(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Date Parsing

    private static let iso8601WithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let iso8601Basic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let rfcFormatters: [DateFormatter] = {
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss zzz",
            "dd MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm:ss zzz",
            "yyyy-MM-dd HH:mm:ss Z",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd"
        ]
        return formats.map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(secondsFromGMT: 0)
            df.dateFormat = fmt
            return df
        }
    }()

    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let date = iso8601WithFractional.date(from: trimmed) { return date }
        if let date = iso8601Basic.date(from: trimmed) { return date }
        for formatter in rfcFormatters {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }
}
