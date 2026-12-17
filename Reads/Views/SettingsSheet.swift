import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject private var store: ReadsStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage(AppStorageKeys.readerTheme) private var themeRaw = ReaderTheme.system.rawValue
    @AppStorage(AppStorageKeys.readerFontFamily) private var fontRaw = ReaderFontFamily.serif.rawValue
    @AppStorage(AppStorageKeys.readerFontSize) private var fontSize: Double = 18
    @AppStorage(AppStorageKeys.offlineLimit) private var offlineLimit = 100
    @AppStorage(AppStorageKeys.markReadOnScroll) private var markReadOnScroll = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $themeRaw) {
                        ForEach(ReaderTheme.allCases) { theme in
                            Text(theme.label).tag(theme.rawValue)
                        }
                    }

                    Picker("Reader Font", selection: $fontRaw) {
                        ForEach(ReaderFontFamily.allCases) { family in
                            Text(family.label).tag(family.rawValue)
                        }
                    }

                    HStack {
                        Text("Text Size")
                        Spacer()
                        Text("\(Int(fontSize)) pt")
                            .foregroundStyle(.secondary)
                        Stepper("", value: $fontSize, in: 15...24, step: 1)
                            .labelsHidden()
                    }
                }

                Section {
                    Toggle("Mark Read While Scrolling", isOn: $markReadOnScroll)
                } header: {
                    Text("Reading")
                } footer: {
                    Text("Marks unread articles as read after they scroll past the top of the list.")
                }

                Section {
                    Picker("Unread Download Limit", selection: $offlineLimit) {
                        Text("Latest 50 unread").tag(50)
                        Text("Latest 100 unread").tag(100)
                        Text("Latest 200 unread").tag(200)
                    }

                    HStack {
                        Text("Offline Articles Cached")
                        Spacer()
                        Text("\(store.downloadedCount)")
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Text("Saved Articles Preserved")
                        Spacer()
                        Text("\(store.savedCount)")
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Text("Image Cache Size")
                        Spacer()
                        Text(store.imageCacheSize)
                            .foregroundStyle(.secondary)
                    }

                    Button("Download Offline Queue Now") {
                        store.triggerOfflineDownload()
                    }
                    .disabled(store.isDownloadingOffline || !store.isOnline)

                    Button("Clear Image Cache", role: .destructive) {
                        store.clearCacheAndRedownload()
                    }
                } header: {
                    Text("Offline Storage")
                } footer: {
                    Text("Saved articles are always kept offline regardless of the unread limit.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}
