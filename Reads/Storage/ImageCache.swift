import CryptoKit
import Foundation
import ImageIO
import UIKit

final class ImageCache {
    static let shared = ImageCache()

    private let cacheDir: URL
    private let memoryCache = NSCache<NSString, UIImage>()
    private let fileManager = FileManager.default
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        ]
        return URLSession(configuration: config)
    }()

    private init() {
        let appSupport = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory

        cacheDir = appSupport.appendingPathComponent("Reads/ImageCache", isDirectory: true)
        try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        memoryCache.countLimit = 120
        memoryCache.totalCostLimit = 48 * 1024 * 1024
    }

    func hasCachedImage(for urlString: String) -> Bool {
        let fileURL = localFileURL(for: urlString)
        return fileManager.fileExists(atPath: fileURL.path)
    }

    func cachedImage(for urlString: String, maxPixelDimension: CGFloat = 1400) -> UIImage? {
        let cacheKey = "\(urlString)#\(Int(maxPixelDimension))" as NSString
        if let hit = memoryCache.object(forKey: cacheKey) {
            return hit
        }

        let fileURL = localFileURL(for: urlString)
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let image = Self.downsampleImage(at: fileURL, maxPixelDimension: maxPixelDimension)
            ?? UIImage(contentsOfFile: fileURL.path)
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * 4)
            memoryCache.setObject(image, forKey: cacheKey, cost: max(cost, 1))
        }
        return image
    }

    @discardableResult
    func cacheImageIfNeeded(urlString: String) async -> Bool {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return false
        }

        let fileURL = localFileURL(for: urlString)
        if fileManager.fileExists(atPath: fileURL.path) {
            return true
        }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty,
                  data.count <= 10 * 1024 * 1024 else {
                return false
            }

            // Validate image bytes before writing to disk
            guard UIImage(data: data) != nil else {
                return false
            }

            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func prune(retaining retainedURLs: Set<String>) {
        let keepNames = Set(retainedURLs.map { Self.hashedFilename(for: $0) })
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ) else {
            return
        }

        for file in files where !keepNames.contains(file.lastPathComponent) {
            try? fileManager.removeItem(at: file)
        }
    }

    func clearAll() {
        memoryCache.removeAllObjects()
        guard let files = try? fileManager.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files {
            try? fileManager.removeItem(at: file)
        }
    }

    func formattedDiskUsage() -> String {
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: .skipsHiddenFiles
        ) else {
            return "0 MB"
        }

        var totalBytes: Int64 = 0
        for file in files {
            if let values = try? file.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                totalBytes += Int64(size)
            }
        }

        return ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    // MARK: - Helpers

    private func localFileURL(for urlString: String) -> URL {
        cacheDir.appendingPathComponent(Self.hashedFilename(for: urlString))
    }

    private static func hashedFilename(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func downsampleImage(at url: URL, maxPixelDimension: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            return nil
        }

        let downsampleOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension
        ] as CFDictionary

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
