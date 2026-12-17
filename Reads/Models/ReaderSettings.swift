import SwiftUI

enum ReaderTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum ReaderFontFamily: String, CaseIterable, Identifiable {
    case serif
    case sans

    var id: String { rawValue }

    var label: String {
        switch self {
        case .serif: return "Serif"
        case .sans: return "Sans"
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .serif: return .serif
        case .sans: return .default
        }
    }
}

enum AppStorageKeys {
    static let readerTheme = "reads.readerTheme"
    static let readerFontFamily = "reads.readerFontFamily"
    static let readerFontSize = "reads.readerFontSize"
    static let offlineLimit = "reads.offlineLimit"
    static let markReadOnScroll = "reads.markReadOnScroll"
    static let lastSyncAt = "reads.lastSyncAt"
}
