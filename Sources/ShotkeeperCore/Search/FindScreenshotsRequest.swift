import Foundation

/// The "Find Screenshots" Shortcuts action, minus its adapter (spec `shortcuts-spotlight-2026-11.md`, "Shortcuts
/// action: 'Find Screenshots'", Core logic). It reads the index only: nothing is sent anywhere, and it logs nothing.
public struct FindScreenshotsRequest: Equatable, Sendable {
    /// The action's Limit parameter: at least one file, at most 50.
    public static let limits: ClosedRange<Int> = 1...50
    /// Rows asked for beyond `limit`, so files that have gone missing can be skipped and the list still filled.
    public static let missingFileAllowance = 20

    public let text: String
    public let contentType: ContentType?
    public let date: DateFilter?
    public let source: String
    /// Always within `limits`.
    public let limit: Int

    public init(text: String = "", contentType: ContentType? = nil, date: DateFilter? = nil, source: String = "",
                limit: Int = 1) {
        self.text = text
        self.contentType = contentType
        self.date = date
        self.source = source
        self.limit = min(max(limit, Self.limits.lowerBound), Self.limits.upperBound)
    }

    /// The search window's query for these parameters. The source goes through `SourceKey`, so "x.com" finds "X";
    /// a blank source is no source filter. The batch `paths` filter is not part of the action.
    public var query: ScreenshotQuery {
        ScreenshotQuery(text: text, contentType: contentType, date: date, source: SourceKey(source))
    }

    /// The files the search window would show for this query, best match (or newest) first: `index.search` for
    /// `limit + missingFileAllowance` rows, without the rows whose file is gone, cut to `limit`. No match → empty.
    /// An index error is thrown as it is (the adapter turns it into `UserFacingError.problem(for:)`'s text).
    public func run(in index: ScreenshotIndex, fileExists: (URL) -> Bool, now: Date,
                    calendar: Calendar) throws -> [URL] {
        let rows = try index.search(query, limit: limit + Self.missingFileAllowance, now: now,
                                    calendar: calendar).rows
        return Array(rows.lazy.map { URL(fileURLWithPath: $0.path) }.filter(fileExists).prefix(limit))
    }
}
