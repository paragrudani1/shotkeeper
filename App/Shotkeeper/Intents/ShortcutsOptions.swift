import AppIntents
import ShotkeeperCore

// The Find Screenshots action's two list parameters (docs/design/shortcuts-actions.md §4, "Option labels").
// AppEnum and its display representations: docs/research/spotlight-shortcuts-ocr.md [AI1] [AI13]
// (https://developer.apple.com/documentation/appintents/appenum). Values in intent metadata are read at build time,
// so every title and label here is a constant [W25a]. `scripts/check-app-intents.sh` pins both type names and their
// case identifiers in the built metadata (CI and the release build).

/// Type: "Any" plus the search window's six type chips, in chip order. No "Other" (it has no chip).
enum ScreenshotTypeOption: String, AppEnum, CaseIterable {
    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6): the type name and each raw
    // value. The raw values are written out, not taken from `ContentType.rawValue`, so renaming a core case can't
    // change them. A new option adds a case; an old one is never renamed.
    case `any` = "any"
    case tweet = "tweet"
    case article = "article"
    case code = "code"
    case chat = "chat"
    case receipt = "receipt"
    case design = "design"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screenshot type"

    static let caseDisplayRepresentations: [ScreenshotTypeOption: DisplayRepresentation] = [
        .any: "Any",
        .tweet: "Tweet",
        .article: "Article",
        .code: "Code",
        .chat: "Chat",
        .receipt: "Receipt",
        .design: "Design",
    ]

    /// The search window's type filter; nil for Any.
    var contentType: ContentType? {
        switch self {
        case .any: return nil
        case .tweet: return .tweet
        case .article: return .article
        case .code: return .code
        case .chat: return .chat
        case .receipt: return .receipt
        case .design: return .design
        }
    }
}

/// Date: the search window's date presets, in the same order, without "Custom range…" (spec: presets only in v1).
enum DateOption: String, AppEnum, CaseIterable {
    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6). Not `DateFilter`, which is
    // core's type.
    case anyTime = "anyTime"
    case today = "today"
    case yesterday = "yesterday"
    case last7Days = "last7Days"
    case last30Days = "last30Days"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Date"

    static let caseDisplayRepresentations: [DateOption: DisplayRepresentation] = [
        .anyTime: "Any time",
        .today: "Today",
        .yesterday: "Yesterday",
        .last7Days: "Last 7 days",
        .last30Days: "Last 30 days",
    ]

    /// The search window's date filter; nil for Any time.
    var dateFilter: DateFilter? {
        switch self {
        case .anyTime: return nil
        case .today: return .today
        case .yesterday: return .yesterday
        case .last7Days: return .last7Days
        case .last30Days: return .last30Days
        }
    }
}
