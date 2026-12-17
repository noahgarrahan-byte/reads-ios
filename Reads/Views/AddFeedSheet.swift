import SwiftUI

struct AddFeedSheet: View {
    @EnvironmentObject private var store: ReadsStore
    @Environment(\.dismiss) private var dismiss

    @State private var urlInput = ""
    @State private var isAdding = false
    @State private var errorMessage: String?

    private var existingFeedURLs: Set<String> {
        Set(store.feeds.map { $0.feed.feedURL.lowercased() })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Website or RSS/Atom URL", text: $urlInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit {
                            Task { await submit(urlInput) }
                        }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Subscribe")
                } footer: {
                    Text("Paste any RSS/Atom URL or a publication homepage (including Substack, blogs, and news sites).")
                }

                Section {
                    ForEach(SuggestedFeed.examples) { suggestion in
                        let alreadyAdded = existingFeedURLs.contains(suggestion.url.lowercased())
                        Button {
                            urlInput = suggestion.url
                            Task { await submit(suggestion.url) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(suggestion.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if alreadyAdded {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.secondary)
                                } else {
                                    Image(systemName: "plus.circle")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .disabled(isAdding || alreadyAdded)
                    }
                } header: {
                    Text("Examples")
                }
            }
            .navigationTitle("Add Feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .disabled(isAdding)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if isAdding {
                        ProgressView()
                    } else {
                        Button("Add") {
                            Task { await submit(urlInput) }
                        }
                        .disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private func submit(_ raw: String) async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isAdding = true
        errorMessage = nil
        do {
            let feed = try await store.addFeed(urlString: trimmed)
            store.showBanner("Added \(feed.title)")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isAdding = false
    }
}
