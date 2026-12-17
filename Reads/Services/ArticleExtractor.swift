import Foundation
import SwiftSoup

struct ExtractionResult {
    var blocks: [ArticleBlock]
    var leadImageURL: String?
    var status: ExtractionStatus
}

enum ArticleExtractor {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "en-US,en;q=0.9"
        ]
        return URLSession(configuration: config)
    }()

    static func extract(for article: Article) async -> ExtractionResult {
        let baseURL = URL(string: article.url)

        // 1. Check if the feed itself already supplied full article HTML (Substack, LessWrong, blogs).
        var feedBlocks: [ArticleBlock] = []
        if let rawFeedHTML = article.rawFeedHTML, !rawFeedHTML.isEmpty,
           let doc = try? SwiftSoup.parseBodyFragment(rawFeedHTML, article.url),
           let body = doc.body() {
            stripBoilerplate(in: body)
            feedBlocks = convertToBlocks(root: body, articleTitle: article.title, baseURL: baseURL, leadImageURL: article.leadImageURL)
            let feedCharCount = totalCharacterCount(in: feedBlocks)
            if feedCharCount >= 450 && !looksTruncatedTeaser(blocks: feedBlocks) {
                let leadImg = article.leadImageURL ?? feedBlocks.compactMap { $0.imageURL }.first
                return ExtractionResult(blocks: feedBlocks, leadImageURL: leadImg, status: .feedContent)
            }
        }

        // 2. Fetch the full webpage HTML and extract readable content.
        if let articleURL = baseURL,
           let (data, response) = try? await session.data(from: articleURL),
           let http = response as? HTTPURLResponse,
           (200...299).contains(http.statusCode),
           let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
            let finalURL = http.url ?? articleURL
            if let doc = try? SwiftSoup.parse(html, finalURL.absoluteString) {
                let metaLeadImage = extractLeadImage(from: doc, baseURL: finalURL)
                stripBoilerplate(in: doc)
                if let mainContainer = findMainContentElement(in: doc) {
                    let blocks = convertToBlocks(
                        root: mainContainer,
                        articleTitle: article.title,
                        baseURL: finalURL,
                        leadImageURL: article.leadImageURL ?? metaLeadImage
                    )
                    if totalCharacterCount(in: blocks) >= 140 {
                        let resolvedLead = article.leadImageURL ?? metaLeadImage ?? blocks.compactMap { $0.imageURL }.first
                        return ExtractionResult(blocks: blocks, leadImageURL: resolvedLead, status: .extracted)
                    }
                }
            }
        }

        // 3. Fall back to feed HTML if it had meaningful text; otherwise mark failed.
        if totalCharacterCount(in: feedBlocks) >= 80 {
            let resolvedLead = article.leadImageURL ?? feedBlocks.compactMap { $0.imageURL }.first
            return ExtractionResult(blocks: feedBlocks, leadImageURL: resolvedLead, status: .feedContent)
        }

        return ExtractionResult(blocks: [], leadImageURL: article.leadImageURL, status: .failed)
    }

    // MARK: - Content Selection & Scoring

    private static func extractLeadImage(from doc: Document, baseURL: URL) -> String? {
        let selectors = [
            "meta[property=\"og:image\"]",
            "meta[name=\"twitter:image\"]",
            "meta[property=\"twitter:image\"]"
        ]
        for selector in selectors {
            if let el = try? doc.select(selector).first(),
               let content = try? el.attr("content"),
               let resolved = resolveURL(content, base: baseURL) {
                return resolved
            }
        }
        return nil
    }

    private static func stripBoilerplate(in root: Element) {
        let junkSelectors = [
            "script", "style", "noscript", "svg", "iframe", "form", "button",
            "nav", "footer", "aside", "header",
            "[role=\"navigation\"]", "[role=\"banner\"]", "[role=\"complementary\"]",
            "[aria-hidden=\"true\"]",
            ".ad", ".ads", ".advertisement", ".promo", ".newsletter", ".newsletter-signup",
            ".subscription-widget", ".subscribe-widget", ".related", ".related-posts",
            ".comments", ".comment-section", ".social-share", ".share-buttons", ".paywall"
        ]
        for selector in junkSelectors {
            if let matches = try? root.select(selector) {
                _ = try? matches.remove()
            }
        }
    }

    private static func findMainContentElement(in doc: Document) -> Element? {
        let prioritySelectors = [
            "[itemprop=\"articleBody\"]",
            ".duet--article--article-body-component",
            ".article__body",
            ".available-content",
            ".body.markup",
            ".post-content",
            ".entry-content",
            ".article-content",
            ".article-body",
            "article",
            "main"
        ]

        var bestElement: Element?
        var bestScore: Double = 0

        for selector in prioritySelectors {
            if let elements = try? doc.select(selector) {
                for el in elements.array() {
                    let score = scoreElement(el)
                    if score > bestScore {
                        bestScore = score
                        bestElement = el
                    }
                }
            }
        }

        if bestScore >= 180, let bestElement {
            return bestElement
        }

        // General Readability-style fallback over block containers
        if let candidates = try? doc.select("article, main, section, div") {
            for candidate in candidates.array() {
                let score = scoreElement(candidate)
                if score > bestScore {
                    bestScore = score
                    bestElement = candidate
                }
            }
        }

        return bestElement ?? doc.body()
    }

    private static func scoreElement(_ element: Element) -> Double {
        guard let paragraphs = try? element.select("p") else { return 0 }
        var score: Double = 0
        var textLength = 0
        var linkTextLength = 0

        for p in paragraphs.array() {
            let text = (try? p.text()) ?? ""
            let trimmedCount = text.trimmingCharacters(in: .whitespacesAndNewlines).count
            guard trimmedCount >= 25 else { continue }
            textLength += trimmedCount
            score += Double(trimmedCount)
            score += Double(text.filter { $0 == "," || $0 == "." }.count * 8)

            if let links = try? p.select("a") {
                for link in links.array() {
                    linkTextLength += ((try? link.text())?.count ?? 0)
                }
            }
        }

        guard textLength > 0 else { return 0 }
        let linkDensity = Double(linkTextLength) / Double(max(textLength, 1))
        if linkDensity > 0.45 {
            score *= 0.25
        }

        return score
    }

    // MARK: - Block Conversion

    private static func convertToBlocks(
        root: Element,
        articleTitle: String,
        baseURL: URL?,
        leadImageURL: String?
    ) -> [ArticleBlock] {
        var builder = BlockBuilder(articleTitle: articleTitle, baseURL: baseURL, leadImageURL: leadImageURL)
        builder.walk(node: root)
        return builder.finalize()
    }

    private static func totalCharacterCount(in blocks: [ArticleBlock]) -> Int {
        var count = 0
        for block in blocks {
            switch block {
            case .heading(_, _, let text), .codeBlock(_, let text):
                count += text.count
            case .paragraph(_, let spans), .blockquote(_, let spans), .listItem(_, _, let spans):
                count += spans.reduce(0) { $0 + $1.text.count }
            case .image:
                break
            }
        }
        return count
    }

    private static func looksTruncatedTeaser(blocks: [ArticleBlock]) -> Bool {
        let joined = blocks.compactMap { block -> String? in
            if case .paragraph(_, let spans) = block {
                return spans.map { $0.text }.joined()
            }
            return nil
        }.joined(separator: " ").lowercased()

        if blocks.count <= 2 && (joined.hasSuffix("read more...") || joined.hasSuffix("read more…") || joined.contains("continue reading")) {
            return true
        }
        return false
    }

    static func resolveURL(_ raw: String, base: URL?) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("data:") else { return nil }
        if let direct = URL(string: trimmed), let scheme = direct.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return direct.absoluteString
        }
        if let base,
           let rel = URL(string: trimmed, relativeTo: base)?.absoluteURL,
           let scheme = rel.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return rel.absoluteString
        }
        return nil
    }
}

private struct BlockBuilder {
    private let normalizedTitle: String
    private let baseURL: URL?
    private let leadImageURL: String?

    private var blocks: [ArticleBlock] = []
    private var seenImageURLs = Set<String>()
    private var nextIndex = 0

    init(articleTitle: String, baseURL: URL?, leadImageURL: String?) {
        self.normalizedTitle = articleTitle
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        self.baseURL = baseURL
        self.leadImageURL = leadImageURL
    }

    mutating func walk(node: Node) {
        guard let element = node as? Element else { return }
        let tag = element.tagName().lowercased()

        switch tag {
        case "h1", "h2", "h3", "h4":
            let text = cleanText((try? element.text()) ?? "")
            guard !text.isEmpty else { return }
            // Skip duplicate H1 matching the article title
            if tag == "h1" && text.lowercased() == normalizedTitle {
                return
            }
            let level = Int(String(tag.dropFirst())) ?? 2
            appendBlock(.heading(id: makeID(), level: level, text: text))

        case "p":
            // Handle embedded images inside paragraphs
            if let imgs = try? element.select("img"), !imgs.isEmpty() {
                for img in imgs.array() {
                    appendImage(from: img, caption: nil)
                }
            }
            let spans = extractSpans(from: element)
            if !spans.isEmpty {
                appendBlock(.paragraph(id: makeID(), spans: spans))
            }

        case "blockquote":
            let spans = extractSpans(from: element)
            if !spans.isEmpty {
                appendBlock(.blockquote(id: makeID(), spans: spans))
            }

        case "pre":
            let code = (try? element.text()) ?? ""
            let trimmed = code.trimmingCharacters(in: .newlines)
            if !trimmed.isEmpty {
                appendBlock(.codeBlock(id: makeID(), text: trimmed))
            }

        case "ul", "ol":
            let isOrdered = (tag == "ol")
            var itemNumber = 1
            for child in element.children().array() where child.tagName().lowercased() == "li" {
                let spans = extractSpans(from: child)
                if !spans.isEmpty {
                    appendBlock(.listItem(
                        id: makeID(),
                        orderedIndex: isOrdered ? itemNumber : nil,
                        spans: spans
                    ))
                    itemNumber += 1
                }
            }

        case "figure":
            let caption = cleanText((try? element.select("figcaption").first()?.text()) ?? "")
            if let imgs = try? element.select("img") {
                for img in imgs.array() {
                    appendImage(from: img, caption: caption.isEmpty ? nil : caption)
                }
            }

        case "img":
            appendImage(from: element, caption: nil)

        default:
            // Recurse into container elements (div, section, article, main, etc.)
            for child in element.getChildNodes() {
                if let childEl = child as? Element {
                    walk(node: childEl)
                } else if let textNode = child as? TextNode {
                    let text = cleanText(textNode.text())
                    if text.count >= 40 {
                        appendBlock(.paragraph(id: makeID(), spans: [TextSpan(text: text)]))
                    }
                }
            }
        }
    }

    mutating func finalize() -> [ArticleBlock] {
        // If first block is identical to leadImageURL, omit the duplicate since reader header shows lead image or keep inline cleanly
        return blocks
    }

    private mutating func appendBlock(_ block: ArticleBlock) {
        blocks.append(block)
    }

    private mutating func appendImage(from img: Element, caption: String?) {
        // Skip tiny tracking pixels
        if let w = Int((try? img.attr("width")) ?? ""), w > 0 && w < 32 { return }
        if let h = Int((try? img.attr("height")) ?? ""), h > 0 && h < 32 { return }

        guard let rawSrc = pickImageSource(from: img),
              let resolved = ArticleExtractor.resolveURL(rawSrc, base: baseURL) else {
            return
        }

        // Avoid duplicating lead image if it's the very first element
        if blocks.isEmpty && resolved == leadImageURL {
            seenImageURLs.insert(resolved)
            return
        }

        guard seenImageURLs.insert(resolved).inserted else { return }
        let altText = cleanText((try? img.attr("alt")) ?? "")
        let resolvedCaption = caption ?? (altText.count > 12 ? altText : nil)
        appendBlock(.image(id: makeID(), url: resolved, caption: resolvedCaption))
    }

    private func pickImageSource(from img: Element) -> String? {
        let attrs = ["src", "data-src", "data-lazy-src", "data-original"]
        for attr in attrs {
            if let val = try? img.attr(attr), !val.isEmpty, !val.hasPrefix("data:") {
                return val
            }
        }
        if let srcset = try? img.attr("srcset"), !srcset.isEmpty {
            let candidates = srcset.split(separator: ",").compactMap { part -> String? in
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.split(separator: " ").first.map(String.init)
            }
            if let last = candidates.last {
                return last
            }
        }
        return nil
    }

    private func extractSpans(from element: Element) -> [TextSpan] {
        var result: [TextSpan] = []
        collectSpans(
            node: element,
            isBold: false,
            isItalic: false,
            isCode: false,
            linkURL: nil,
            into: &result
        )
        // Trim leading/trailing whitespace on the span array
        if let first = result.first {
            let trimmed = first.text.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression)
            if trimmed.isEmpty {
                result.removeFirst()
            } else {
                result[0].text = trimmed
            }
        }
        if let last = result.last {
            let trimmed = last.text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            if trimmed.isEmpty {
                result.removeLast()
            } else {
                result[result.count - 1].text = trimmed
            }
        }
        return result
    }

    private func collectSpans(
        node: Node,
        isBold: Bool,
        isItalic: Bool,
        isCode: Bool,
        linkURL: String?,
        into spans: inout [TextSpan]
    ) {
        if let textNode = node as? TextNode {
            let raw = textNode.getWholeText()
            let normalized = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            guard !normalized.isEmpty else { return }
            if normalized == " " && (spans.isEmpty || spans.last?.text.hasSuffix(" ") == true) {
                return
            }
            spans.append(TextSpan(
                text: normalized,
                isBold: isBold,
                isItalic: isItalic,
                isCode: isCode,
                linkURL: linkURL
            ))
            return
        }

        guard let el = node as? Element else { return }
        let tag = el.tagName().lowercased()
        if tag == "img" || tag == "script" || tag == "style" || tag == "figcaption" {
            return
        }
        if tag == "br" {
            spans.append(TextSpan(text: "\n", isBold: isBold, isItalic: isItalic, isCode: isCode, linkURL: linkURL))
            return
        }

        let nextBold = isBold || tag == "strong" || tag == "b"
        let nextItalic = isItalic || tag == "em" || tag == "i"
        let nextCode = isCode || tag == "code"
        var nextLink = linkURL
        if tag == "a", let href = try? el.attr("href"),
           let resolved = ArticleExtractor.resolveURL(href, base: baseURL) {
            nextLink = resolved
        }

        for child in el.getChildNodes() {
            collectSpans(
                node: child,
                isBold: nextBold,
                isItalic: nextItalic,
                isCode: nextCode,
                linkURL: nextLink,
                into: &spans
            )
        }
    }

    private mutating func makeID() -> String {
        defer { nextIndex += 1 }
        return "b\(nextIndex)"
    }

    private func cleanText(_ text: String) -> String {
        text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
