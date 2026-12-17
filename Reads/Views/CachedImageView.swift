import SwiftUI

struct CachedImageView: View {
    let urlString: String
    let maxPixelDimension: CGFloat
    var cornerRadius: CGFloat = 8

    @State private var uiImage: UIImage?
    @State private var didAttemptLoad = false

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
        .task(id: urlString) {
            if let cached = ImageCache.shared.cachedImage(for: urlString, maxPixelDimension: maxPixelDimension) {
                self.uiImage = cached
                self.didAttemptLoad = true
                return
            }
            guard !didAttemptLoad else { return }
            didAttemptLoad = true
            let ok = await ImageCache.shared.cacheImageIfNeeded(urlString: urlString)
            if ok {
                self.uiImage = ImageCache.shared.cachedImage(for: urlString, maxPixelDimension: maxPixelDimension)
            }
        }
    }
}

struct ReaderInlineImageView: View {
    let urlString: String
    let caption: String?

    @State private var uiImage: UIImage?
    @State private var isLoading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if isLoading {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))
                    .frame(height: 180)
                    .overlay {
                        ProgressView()
                    }
            }
        }
        .task(id: urlString) {
            if let cached = ImageCache.shared.cachedImage(for: urlString, maxPixelDimension: 1600) {
                self.uiImage = cached
                self.isLoading = false
                return
            }
            let ok = await ImageCache.shared.cacheImageIfNeeded(urlString: urlString)
            if ok {
                self.uiImage = ImageCache.shared.cachedImage(for: urlString, maxPixelDimension: 1600)
            }
            self.isLoading = false
        }
    }
}
