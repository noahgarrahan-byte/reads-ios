import Foundation

struct TextSpan: Codable, Hashable {
    var text: String
    var isBold: Bool
    var isItalic: Bool
    var isCode: Bool
    var linkURL: String?

    init(
        text: String,
        isBold: Bool = false,
        isItalic: Bool = false,
        isCode: Bool = false,
        linkURL: String? = nil
    ) {
        self.text = text
        self.isBold = isBold
        self.isItalic = isItalic
        self.isCode = isCode
        self.linkURL = linkURL
    }
}

enum ArticleBlock: Codable, Hashable, Identifiable {
    case heading(id: String, level: Int, text: String)
    case paragraph(id: String, spans: [TextSpan])
    case blockquote(id: String, spans: [TextSpan])
    case codeBlock(id: String, text: String)
    case listItem(id: String, orderedIndex: Int?, spans: [TextSpan])
    case image(id: String, url: String, caption: String?)

    var id: String {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .blockquote(let id, _),
             .codeBlock(let id, _),
             .listItem(let id, _, _),
             .image(let id, _, _):
            return id
        }
    }

    var imageURL: String? {
        if case .image(_, let url, _) = self {
            return url
        }
        return nil
    }

    static func encode(_ blocks: [ArticleBlock]) -> String? {
        guard !blocks.isEmpty else { return nil }
        guard let data = try? JSONEncoder().encode(blocks) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decode(_ json: String?) -> [ArticleBlock] {
        guard let json, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ArticleBlock].self, from: data)) ?? []
    }
}
