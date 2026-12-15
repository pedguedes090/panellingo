import Foundation

/// Keys for the few persisted preferences. A single place so the library, the
/// reader and the settings screen cannot drift apart.
enum SettingsKey {
    static let seriesID = "activeSeriesID"
    static let targetLanguage = "targetLanguageIdentifier"
    static let serverURL = "serverBaseURL"
    static let editingUserName = "editingUserName"

    static let defaultSeriesID = "default"
    static let defaultTargetLanguage = "vi"
    static let defaultServerURL = "http://127.0.0.1:8000"
}

/// Target languages the on-device models cover for comic sources.
enum TargetLanguage: String, CaseIterable, Identifiable {
    case vietnamese = "vi"
    case english = "en"
    case japanese = "ja"
    case simplifiedChinese = "zh-Hans"
    case korean = "ko"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .vietnamese: return "Tiếng Việt"
        case .english: return "English"
        case .japanese: return "日本語"
        case .simplifiedChinese: return "简体中文"
        case .korean: return "한국어"
        }
    }
}
