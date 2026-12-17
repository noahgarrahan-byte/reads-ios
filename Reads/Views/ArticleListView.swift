import SwiftUI

private struct RowBoundsPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct ArticleListView: View {
    @EnvironmentObject private var store: ReadsStore
    @AppStorage(AppStorageKeys.markReadOnScroll) private var markReadOnScroll = true

    let title: String
    let filter: ArticleFilter
    let feedID: String?

    @State private var searchText = ""
    @State private var seenRowIDs = Set<String>()
    @State private var showMarkAllConfirmation = false
    @State private var showAddFeed = false

    private var displayedArticles: [ArticleSummaryRow] {
        let base: [ArticleSummaryRow]
        if let feedID {
            base = store.articles(forFeedID: feedID, filter: filter, searchText: searchText)
        } else {
            switch filter {
            case .all:
                base = store.allArticles
            case .unread:
                base = store.unreadArticles
            case .saved:
                base = store.savedArticles
            }
        }

        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, feedID == nil else { return base }
        return base.filter { article in
            article.title.lowercased().contains(trimmed)
                || article.feedTitle.lowercased().contains(trimmed)
                || (article.summary?.lowercased().contains(trimmed) ?? false)
        }
    }

    var body: some View {
        Group {
            if store.feeds.isEmpty && filter != .saved {
                EmptyStateView(
                    systemImage: "dot.radiowaves.up.forward",
                    title: "No Feeds Yet",
                    message: "Add RSS or Atom publications to start building your offline reading feed.",
                    actionTitle: "Add Feed"
                ) {
                    showAddFeed = true
                }
            } else if displayedArticles.isEmpty {
                EmptyStateView(
                    systemImage: emptyIconName,
                    title: emptyTitle,
                    message: emptyMessage
                )
            } else {
                List {
                    ForEach(displayedArticles) { article in
                        NavigationLink(value: article.id) {
                            ArticleRowView(article: article)
                        }
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: RowBoundsPreferenceKey.self,
                                    value: [article.id: geo.frame(in: .named("readsArticleList"))]
                                )
                            }
                        )
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                store.setArticleRead(id: article.id, isRead: !article.isRead)
                            } label: {
                                Label(
                                    article.isRead ? "Unread" : "Read",
                                    systemImage: article.isRead ? "circle.fill" : "checkmark.circle"
                                )
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button {
                                store.toggleSaved(id: article.id)
                            } label: {
                                Label(
                                    article.isSaved ? "Unsave" : "Save",
                                    systemImage: article.isSaved ? "bookmark.slash" : "bookmark.fill"
                                )
                            }
                            .tint(.orange)
                        }
                    }
                }
                .listStyle(.plain)
                .coordinateSpace(name: "readsArticleList")
                .onPreferenceChange(RowBoundsPreferenceKey.self) { frames in
                    handleScrollFrames(frames)
                }
                .refreshable {
                    await store.refreshAll(manual: true)
                }
            }
        }
        .navigationTitle(title)
        .searchable(text: $searchText, prompt: "Search articles")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if filter == .unread || filter == .all {
                    HStack(spacing: 12) {
                        if store.isSyncing {
                            ProgressView()
                                .controlSize(.small)
                        }
                        if !displayedArticles.isEmpty && displayedArticles.contains(where: { !$0.isRead }) {
                            Button {
                                showMarkAllConfirmation = true
                            } label: {
                                Image(systemName: "checkmark.circle")
                            }
                            .accessibilityLabel("Mark All Read")
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            "Mark all articles as read?",
            isPresented: $showMarkAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Mark All Read", role: .destructive) {
                store.markAllRead(feedID: feedID)
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showAddFeed) {
            AddFeedSheet()
        }
        .onAppear {
            seenRowIDs.removeAll()
        }
    }

    private func handleScrollFrames(_ frames: [String: CGRect]) {
        guard markReadOnScroll,
              filter != .saved,
              searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        var passedTopIDs: [String] = []
        for (id, frame) in frames {
            if frame.minY >= 0 && frame.minY < 700 {
                seenRowIDs.insert(id)
            } else if frame.maxY < 0 && seenRowIDs.contains(id) {
                passedTopIDs.append(id)
                seenRowIDs.remove(id)
            }
        }

        if !passedTopIDs.isEmpty {
            store.markArticlesReadFromScroll(ids: passedTopIDs)
        }
    }

    private var emptyIconName: String {
        switch filter {
        case .all: return "newspaper"
        case .unread: return "checkmark.circle"
        case .saved: return "bookmark"
        }
    }

    private var emptyTitle: String {
        if !searchText.isEmpty { return "No Matches" }
        switch filter {
        case .all: return "No Articles"
        case .unread: return "All Caught Up"
        case .saved: return "No Saved Articles"
        }
    }

    private var emptyMessage: String {
        if !searchText.isEmpty { return "Try a different search term." }
        switch filter {
        case .all: return "Pull down to refresh your subscriptions."
        case .unread: return "You have read every article in your feed."
        case .saved: return "Bookmark articles while reading to keep them permanently offline."
        }
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            Text(title)
                .font(.headline)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
