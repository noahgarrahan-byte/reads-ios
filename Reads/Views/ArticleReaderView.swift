import SwiftUI

struct ArticleReaderView: View {
    @EnvironmentObject private var store: ReadsStore
    @AppStorage(AppStorageKeys.readerTheme) private var themeRaw = ReaderTheme.system.rawValue
    @AppStorage(AppStorageKeys.readerFontFamily) private var fontRaw = ReaderFontFamily.serif.rawValue
    @AppStorage(AppStorageKeys.readerFontSize) private var fontSize: Double = 18

    let articleID: String

    @State private var article: Article?
    @State private var feedTitle: String = ""
    @State private var isLoading = true
    @State private var showTypographyPopover = false
    @State private var safariItem: IdentifiableURL?

    private var readerFont: ReaderFontFamily {
        ReaderFontFamily(rawValue: fontRaw) ?? .serif
    }

    private var readerTheme: ReaderTheme {
        ReaderTheme(rawValue: themeRaw) ?? .system
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Loading article…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let article {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerView(for: article)

                        Divider()

                        if let leadImage = article.leadImageURL,
                           !article.blocks.prefix(2).contains(where: { $0.imageURL == leadImage }) {
                            ReaderInlineImageView(urlString: leadImage, caption: nil)
                        }

                        if !article.blocks.isEmpty {
                            ForEach(article.blocks) { block in
                                blockView(block)
                            }
                        } else {
                            fallbackBodyView(for: article)
                        }

                        footerActions(for: article)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 44)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .environment(\.openURL, OpenURLAction { url in
                    safariItem = IdentifiableURL(url: url)
                    return .handled
                })
            } else {
                EmptyStateView(
                    systemImage: "doc.text",
                    title: "Article Unavailable",
                    message: "This article could not be loaded."
                )
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let article {
                    Button {
                        store.toggleSaved(id: article.id)
                        self.article?.isSaved.toggle()
                    } label: {
                        Image(systemName: article.isSaved ? "bookmark.fill" : "bookmark")
                    }
                    .accessibilityLabel(article.isSaved ? "Unsave Article" : "Save Article")

                    Button {
                        let nextRead = !article.isRead
                        store.setArticleRead(id: article.id, isRead: nextRead)
                        self.article?.isRead = nextRead
                    } label: {
                        Image(systemName: article.isRead ? "checkmark.circle.fill" : "circle")
                    }
                    .accessibilityLabel(article.isRead ? "Mark Unread" : "Mark Read")

                    Button {
                        showTypographyPopover = true
                    } label: {
                        Image(systemName: "textformat.size")
                    }
                    .sheet(isPresented: $showTypographyPopover) {
                        typographyControls
                            .presentationDetents([.height(230)])
                            .presentationDragIndicator(.visible)
                    }

                    if let url = URL(string: article.url) {
                        Menu {
                            Button {
                                safariItem = IdentifiableURL(url: url)
                            } label: {
                                Label("Open Original in Browser", systemImage: "safari")
                            }
                            ShareLink(item: url) {
                                Label("Share Link", systemImage: "square.and.arrow.up")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
        }
        .sheet(item: $safariItem) { item in
            SafariView(url: item.url)
                .ignoresSafeArea()
        }
        .task(id: articleID) {
            isLoading = true
            if let loaded = await store.loadArticleForReader(id: articleID) {
                self.article = loaded.article
                self.feedTitle = loaded.feedTitle
                if !loaded.article.isRead {
                    store.setArticleRead(id: loaded.article.id, isRead: true)
                    self.article?.isRead = true
                }
            }
            isLoading = false
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private func headerView(for article: Article) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(feedTitle.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(Color.accentColor)

            Text(article.title)
                .font(.system(size: min(fontSize + 9, 32), weight: .bold, design: readerFont.fontDesign))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                if let author = article.author, !author.isEmpty {
                    Text(author)
                        .fontWeight(.medium)
                    Text("·")
                }
                Text(Self.fullDateFormatter.string(from: article.publishedAt))
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func blockView(_ block: ArticleBlock) -> some View {
        switch block {
        case .heading(_, let level, let text):
            let sizeBoost: CGFloat = level <= 2 ? 4 : 2
            Text(text)
                .font(.system(size: fontSize + sizeBoost, weight: .bold, design: readerFont.fontDesign))
                .padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)

        case .paragraph(_, let spans):
            Text(buildAttributedString(from: spans))
                .font(.system(size: fontSize, design: readerFont.fontDesign))
                .lineSpacing(fontSize * 0.36)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

        case .blockquote(_, let spans):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.65))
                    .frame(width: 3)

                Text(buildAttributedString(from: spans))
                    .font(.system(size: fontSize - 0.5, design: readerFont.fontDesign))
                    .foregroundStyle(.secondary)
                    .lineSpacing(fontSize * 0.32)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

        case .codeBlock(_, let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.system(size: max(fontSize - 3, 13), design: .monospaced))
                    .padding(12)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

        case .listItem(_, let orderedIndex, let spans):
            HStack(alignment: .top, spacing: 10) {
                Text(orderedIndex.map { "\($0)." } ?? "•")
                    .font(.system(size: fontSize, weight: .medium, design: readerFont.fontDesign))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 18, alignment: .trailing)

                Text(buildAttributedString(from: spans))
                    .font(.system(size: fontSize, design: readerFont.fontDesign))
                    .lineSpacing(fontSize * 0.34)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .image(_, let url, let caption):
            ReaderInlineImageView(urlString: url, caption: caption)
                .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func fallbackBodyView(for article: Article) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let summary = article.summary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: fontSize, design: readerFont.fontDesign))
                    .lineSpacing(fontSize * 0.36)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Full article text is not available offline.")
                    .font(.subheadline.weight(.medium))
                Text("Some publications restrict full-text extraction or require loading the original webpage.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if let url = URL(string: article.url) {
                    Button {
                        safariItem = IdentifiableURL(url: url)
                    } label: {
                        Label("Open Original Article", systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private func footerActions(for article: Article) -> some View {
        if let url = URL(string: article.url), !article.blocks.isEmpty {
            Divider()
                .padding(.top, 8)

            Button {
                safariItem = IdentifiableURL(url: url)
            } label: {
                HStack {
                    Text("View Original on \(url.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? "Web")")
                    Spacer()
                    Image(systemName: "arrow.up.right")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
            }
        }
    }

    private var typographyControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reader Appearance")
                .font(.subheadline.weight(.semibold))

            Picker("Font", selection: $fontRaw) {
                ForEach(ReaderFontFamily.allCases) { family in
                    Text(family.label).tag(family.rawValue)
                }
            }
            .pickerStyle(.segmented)

            HStack {
                Text("A")
                    .font(.footnote)
                Slider(value: $fontSize, in: 15...24, step: 1)
                Text("A")
                    .font(.title3)
            }

            Picker("Theme", selection: $themeRaw) {
                ForEach(ReaderTheme.allCases) { theme in
                    Text(theme.label).tag(theme.rawValue)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildAttributedString(from spans: [TextSpan]) -> AttributedString {
        var combined = AttributedString()
        for span in spans {
            var part = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.isBold { intent.insert(.stronglyEmphasized) }
            if span.isItalic { intent.insert(.emphasized) }
            if !intent.isEmpty {
                part.inlinePresentationIntent = intent
            }
            if span.isCode {
                part.font = .system(size: fontSize * 0.88, design: .monospaced)
                part.backgroundColor = Color.secondary.opacity(0.14)
            }
            if let linkString = span.linkURL, let linkURL = URL(string: linkString) {
                part.link = linkURL
                part.foregroundColor = .accentColor
            }
            combined.append(part)
        }
        return combined
    }

    private static let fullDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()
}
