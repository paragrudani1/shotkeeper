import AppIntents
import Foundation
import os
import ShotkeeperCore

/// The "Search in Shotkeeper" Shortcuts action (spec `docs/specs/shortcuts-spotlight-2026-11.md`, "Shortcuts action:
/// 'Search in Shotkeeper', and the App Shortcut"; copy and identifiers `docs/design/shortcuts-actions.md` §5 and §6).
/// A thin adapter: the text goes through `ShortcutSearchText` (core, tested), then into the search panel through the
/// same `show()` ⌥⌘S uses (`SearchPanelController.show(typing:returningFocusTo:)`).
///
/// Nothing is read from or written to files, nothing is uploaded, and the log never holds the text. Discovery reads the
/// bundle's build-time `Metadata.appintents` [AI1] [W23] [W25a], which CI checks names this type, its parameter and its
/// App Shortcut (`.github/workflows/ci.yml`, "Check App Intents metadata").
struct SearchInShotkeeperIntent: AppIntent {
    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6): the type name.

    // Intent metadata must be constant [W25a].
    static let title: LocalizedStringResource = "Search in Shotkeeper"

    static let description = IntentDescription(
        "Opens Shotkeeper's search window. Any text you give it is typed into the search field.")

    // openAppWhenRun (https://developer.apple.com/documentation/appintents/appintent/openappwhenrun, macOS 13+,
    // deprecated in 26 for `supportedModes`, which needs 26 [AI16], docs/research/spotlight-shortcuts-ocr.md). The
    // target is 15, so this is the API (spec: keep the property, don't raise the target). The probe's
    // `OpenProbePanel` built with it and no warning (CI run 46149736973); its metadata has `"openAppWhenRun": true`.
    static let openAppWhenRun: Bool = true

    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6).
    // IntentParameter (https://developer.apple.com/documentation/appintents/intentparameter, macOS 13+) [AI13].
    @Parameter(title: "Text", description: "Typed into the search field. Leave empty to open the window as it is.",
               requestValueDialog: "What do you want to search for?")
    var text: String?

    // AppDependency (https://developer.apple.com/documentation/appintents/appdependency, macOS 13+): resolved from
    // AppDependencyManager.shared, where AppDelegate.init registers it [AI14].
    @AppDependency private var access: ShortcutsAppAccess

    /// "Search in Shotkeeper for ‹Text›". The only parameter is optional, so on macOS 26+ Spotlight may offer the
    /// action [W25b].
    static var parameterSummary: some ParameterSummary {
        Summary("Search in Shotkeeper for \(\.$text)")
    }

    // UI work needs the main actor [AI19]. No result value: the window comes to the front (design note §5).
    @MainActor
    func perform() async throws -> some IntentResult {
        let access = self.access
        // First launch: an intent start keeps setup closed (LaunchSetupGate, ticket 03); "Finish Setup…" or opening the
        // app again shows it.
        access.launchGate.intentStarted()
        let started = ContinuousClock.now
        let sinceLaunch = Self.milliseconds(access.registeredAt.duration(to: started))
        let sinceFinished = access.launchGate.launchFinishedInstant
            .map { "\(Self.milliseconds($0.duration(to: started))) ms" } ?? "before"
        access.openSearch(ShortcutSearchText.fieldText(from: text))
        // Timings only: never the text, nor whether there was any (spec, Privacy).
        Self.log.info("Search in Shotkeeper started \(sinceLaunch) ms after launch, \(sinceFinished, privacy: .public) after launch finished")
        return .result()
    }

    private static let log = Logger(subsystem: "dev.shotkeeper.Shotkeeper", category: "shortcuts")

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }
}
