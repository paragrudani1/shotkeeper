import Foundation

/// How old a screenshot must be for Clean Up's Never opened section (clean-up spec "Old"): taken more than this long
/// ago. Chosen in the window's inline picker and remembered as `AppSettings.cleanUpAge`. Default 3 months.
public enum CleanUpAge: String, Codable, CaseIterable, Hashable, Sendable {
    case oneMonth
    case threeMonths
    case sixMonths
    case oneYear

    public static let `default`: CleanUpAge = .threeMonths
    /// The youngest choice: the plan reads macOS dates only for files older than this, so any choice can be applied
    /// to a listed plan without listing again (`CleanUpPlan.neverOpened(olderThan:calendar:)`).
    public static let shortest: CleanUpAge = .oneMonth

    /// Calendar months back from now.
    public var months: Int {
        switch self {
        case .oneMonth: return 1
        case .threeMonths: return 3
        case .sixMonths: return 6
        case .oneYear: return 12
        }
    }

    /// The picker's words: "1 month", "3 months", "6 months", "1 year".
    public var title: String {
        switch self {
        case .oneMonth: return "1 month"
        case .threeMonths: return "3 months"
        case .sixMonths: return "6 months"
        case .oneYear: return "1 year"
        }
    }

    /// A screenshot taken before this date is old enough; one taken at it or after is not ("more than 3 months ago").
    public func cutoff(before now: Date, calendar: Calendar) -> Date {
        // `!`: `date(byAdding:)` returns nil only when the calendar can't add the component; every Foundation
        // calendar adds whole months (at most 12) to a real date, so there is no fallback to test.
        calendar.date(byAdding: .month, value: -months, to: now)!
    }
}
