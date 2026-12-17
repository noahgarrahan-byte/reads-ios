import SwiftUI

enum MainTab: Hashable {
    case feed
    case unread
    case saved
    case feeds
}

struct ContentView: View {
    @EnvironmentObject private var store: ReadsStore
    @AppStorage(AppStorageKeys.readerTheme) private var themeRaw = ReaderTheme.system.rawValue

    @State private var selectedTab: MainTab = .unread

    private var readerTheme: ReaderTheme {
        ReaderTheme(rawValue: themeRaw) ?? .system
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                ArticleListView(title: "Feed", filter: .all, feedID: nil)
                    .navigationDestination(for: String.self) { articleID in
                        ArticleReaderView(articleID: articleID)
                    }
            }
            .tabItem {
                Label("Feed", systemImage: "newspaper")
            }
            .tag(MainTab.feed)

            NavigationStack {
                ArticleListView(title: "Unread", filter: .unread, feedID: nil)
                    .navigationDestination(for: String.self) { articleID in
                        ArticleReaderView(articleID: articleID)
                    }
            }
            .tabItem {
                Label("Unread", systemImage: "circle.inset.filled")
            }
            .badge(store.totalUnreadCount)
            .tag(MainTab.unread)

            NavigationStack {
                ArticleListView(title: "Saved", filter: .saved, feedID: nil)
                    .navigationDestination(for: String.self) { articleID in
                        ArticleReaderView(articleID: articleID)
                    }
            }
            .tabItem {
                Label("Saved", systemImage: "bookmark")
            }
            .tag(MainTab.saved)

            NavigationStack {
                FeedsListView()
                    .navigationDestination(for: Feed.self) { feed in
                        ArticleListView(title: feed.title, filter: .all, feedID: feed.id)
                    }
                    .navigationDestination(for: String.self) { articleID in
                        ArticleReaderView(articleID: articleID)
                    }
            }
            .tabItem {
                Label("Feeds", systemImage: "dot.radiowaves.up.forward")
            }
            .tag(MainTab.feeds)
        }
        .preferredColorScheme(readerTheme.colorScheme)
        .overlay(alignment: .bottom) {
            if let message = store.statusBanner {
                Text(message)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.82), in: Capsule())
                    .padding(.bottom, 62)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.statusBanner)
        .onChange(of: selectedTab) { _ in
            store.reloadFromDatabase()
        }
    }
}
