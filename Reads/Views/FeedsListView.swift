import SwiftUI

struct FeedsListView: View {
    @EnvironmentObject private var store: ReadsStore

    @State private var showAddFeed = false
    @State private var showSettings = false

    var body: some View {
        Group {
            if store.feeds.isEmpty {
                EmptyStateView(
                    systemImage: "dot.radiowaves.up.forward",
                    title: "No Subscriptions",
                    message: "Add any RSS or Atom feed URL, or enter a website address to auto-discover its feed.",
                    actionTitle: "Add Feed"
                ) {
                    showAddFeed = true
                }
            } else {
                List {
                    ForEach(store.feeds) { item in
                        NavigationLink(value: item.feed) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.feed.title)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)

                                    if let error = item.feed.lastError, !error.isEmpty {
                                        Label(error, systemImage: "exclamationmark.triangle")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                            .lineLimit(1)
                                    } else if let host = URL(string: item.feed.feedURL)?.host {
                                        Text(host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer()

                                if item.unreadCount > 0 {
                                    Text("\(item.unreadCount)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.secondary.opacity(0.14), in: Capsule())
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            let id = store.feeds[index].feed.id
                            store.deleteFeed(id: id)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable {
                    await store.refreshAll(manual: true)
                }
            }
        }
        .navigationTitle("Feeds")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }

            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 14) {
                    if !store.feeds.isEmpty {
                        Button {
                            Task {
                                await store.refreshAll(manual: true)
                            }
                        } label: {
                            if store.isSyncing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(store.isSyncing)
                        .accessibilityLabel("Refresh Feeds")
                    }

                    Button {
                        showAddFeed = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Feed")
                }
            }
        }
        .sheet(isPresented: $showAddFeed) {
            AddFeedSheet()
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
        }
    }
}
