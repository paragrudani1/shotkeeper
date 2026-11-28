import AppIntents
import Foundation
import os
import ShotkeeperCore
import UniformTypeIdentifiers

/// The "Find Screenshots" Shortcuts action (spec `docs/specs/shortcuts-spotlight-2026-11.md`, "Shortcuts action:
/// 'Find Screenshots'"; copy and identifiers `docs/design/shortcuts-actions.md` §4 and §6). A thin adapter: parameters →
/// `FindScreenshotsRequest` → `IntentFile`s. All behaviour is core's and tested there (`FindScreenshotsRequestTests`).
///
/// It reads the index only: nothing is uploaded, no file is moved, renamed or written. It runs in the background:
/// without `openAppWhenRun`/`supportedModes` the system "typically" runs an intent in the background [AI15]
/// (docs/research/spotlight-shortcuts-ocr.md). Discovery reads the app bundle's build-time `Metadata.appintents`
/// [AI1] [W23] [W25a], which CI checks names this type (`.github/workflows/ci.yml`, "Check App Intents metadata").
struct FindScreenshotsIntent: AppIntent {
    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6): the type name.

    // Intent metadata must be constant [W25a].
    static let title: LocalizedStringResource = "Find Screenshots"

    static let description = IntentDescription("""
        Finds screenshots by the words in their title, tags, description, app or site, or in the text in the image, \
        ranked as in Shotkeeper's search window. Returns the screenshot files, best match first. Leave Text empty to \
        get the newest screenshots. Returns nothing if no screenshot matches. Only analyzed screenshots are included. \
        Everything stays on this Mac.
        """)

    // Parameters: docs/research/spotlight-shortcuts-ocr.md [AI13]; IntentParameter initializers
    // (https://developer.apple.com/documentation/appintents/intentparameter, macOS 13+). All optional: a blank action
    // means "the newest screenshot".

    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6).
    @Parameter(title: "Text",
               description: "Words from the title, tags, description, app or site, or the text in the image. Leave empty to get the newest screenshots.",
               requestValueDialog: "What are you looking for?")
    var text: String?

    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6).
    @Parameter(title: "Type", description: "The kind of screenshot, as in the search window's type chips.",
               default: .any, requestValueDialog: "Which type?")
    var contentType: ScreenshotTypeOption

    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6).
    @Parameter(title: "Date", description: "When the screenshot was taken.", default: .anyTime,
               requestValueDialog: "Taken when?")
    var date: DateOption

    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6).
    @Parameter(title: "Source",
               description: "The app or site, like Slack or x.com. Capitals and spelling variants such as \"X\" and \"x.com\" count as the same source.",
               requestValueDialog: "Which app or site?")
    var source: String?

    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6).
    // The stepper stops at FindScreenshotsRequest.limits (1...50); a variable outside it is clamped by the request.
    @Parameter(title: "Limit", description: "How many screenshots to return, best match first. From 1 to 50.",
               default: 1, controlStyle: .stepper, inclusiveRange: (1, 50),
               requestValueDialog: "How many screenshots?")
    var limit: Int

    // AppDependency (https://developer.apple.com/documentation/appintents/appdependency, macOS 13+): resolved from
    // AppDependencyManager.shared, where AppDelegate.init registers it [AI14].
    @AppDependency private var access: ShortcutsAppAccess

    /// "Find screenshots of ‹Text›"; Type, Date, Source and Limit sit under the disclosure, in that order.
    static var parameterSummary: some ParameterSummary {
        Summary("Find screenshots of \(\.$text)") {
            \.$contentType
            \.$date
            \.$source
            \.$limit
        }
    }

    // ReturnsValue<[IntentFile]>: docs/research/spotlight-shortcuts-ocr.md [AI11] [AI13] [AI20]
    // (https://developer.apple.com/documentation/appintents/returnsvalue).
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let access = self.access
        access.launchGate.intentStarted()
        let started = ContinuousClock.now
        let sinceLaunch = Self.milliseconds(access.registeredAt.duration(to: started))
        // From applicationDidFinishLaunching; "before" when the intent started first (the real-Mac check, ticket 03).
        let sinceFinished = access.launchGate.launchFinishedInstant
            .map { "\(Self.milliseconds($0.duration(to: started))) ms" } ?? "before"
        let request = FindScreenshotsRequest(text: text ?? "", contentType: contentType.contentType,
                                             date: date.dateFilter, source: source ?? "", limit: limit)
        let urls: [URL]
        do {
            urls = try request.files(in: access.index, indexProblem: access.indexProblem,
                                     fileExists: { FileManager.default.fileExists(atPath: $0.path) },
                                     now: Date(), calendar: .current)
        } catch {
            // Counts and timings only: never the query, titles, paths or the message (spec, Privacy).
            let elapsed = Self.milliseconds(started.duration(to: .now))
            Self.log.error("Find Screenshots failed after \(elapsed) ms, started \(sinceLaunch) ms after launch, \(sinceFinished, privacy: .public) after launch finished")
            throw FindScreenshotsError(message: error.message)
        }
        let files = urls.map { url in
            // IntentFile(fileURL:filename:type:), macOS 13+ [AI11]
            // (https://developer.apple.com/documentation/appintents/intentfile/init(fileurl:filename:type:)):
            // the screenshot in place, not a copy (spec, Output).
            var file = IntentFile(fileURL: url, filename: url.lastPathComponent,
                                  type: UTType(filenameExtension: url.pathExtension))
            // removedOnCompletion (https://developer.apple.com/documentation/appintents/intentfile/removedoncompletion,
            // macOS 13+): "Indicates whether the file should be automatically deleted from disk when the Shortcut is
            // done running. `false` by default." Set anyway, so the user's screenshot never depends on a default.
            file.removedOnCompletion = false
            return file
        }
        let count = files.count, asked = request.limit, elapsed = Self.milliseconds(started.duration(to: .now))
        Self.log.info("Find Screenshots returned \(count) of limit \(asked) in \(elapsed) ms, started \(sinceLaunch) ms after launch, \(sinceFinished, privacy: .public) after launch finished")
        return .result(value: files)
    }

    private static let log = Logger(subsystem: "dev.shotkeeper.Shotkeeper", category: "shortcuts")

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// Shown in Shortcuts' alert when the shortcut stops: `FindScreenshotsFailure`'s approved copy. Errors that conform to
/// `CustomLocalizedStringResourceConvertible` show their `localizedStringResource`
/// (https://developer.apple.com/documentation/foundation/customlocalizedstringresourceconvertible).
struct FindScreenshotsError: Error, CustomLocalizedStringResourceConvertible {
    let message: String

    // init(stringLiteral:) (https://developer.apple.com/documentation/foundation/localizedstringresource): the text as
    // it is; it is already final English copy, not a localization key.
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}
