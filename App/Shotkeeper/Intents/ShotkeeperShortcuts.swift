import AppIntents

/// Shotkeeper's App Shortcuts: Siri phrases and the "Search Screenshots" tile in the Shortcuts app; on macOS 26+
/// Spotlight may offer it too [W25b]. Copy: `docs/design/shortcuts-actions.md` §5, "App Shortcut".
///
/// Only "Search in Shotkeeper" has one; Find Screenshots gets no phrase (spec, decision 6). Phrases can't carry the
/// search text [W22b], so the window opens and the user types. Apple recommends App Shortcuts for "usually between two
/// and five intents" [AI19]; one is enough here. App Shortcuts "are available as soon as someone installs your app, and
/// you don't have to register them yourself" [AI3]; Apple's sample still calls `updateAppShortcutParameters()` at
/// launch [AI19], so `AppDelegate` does too. All in docs/research/spotlight-shortcuts-ocr.md.
struct ShotkeeperShortcuts: AppShortcutsProvider {
    // Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6): the type name.

    // AppShortcut(intent:phrases:shortTitle:systemImageName:)
    // (https://developer.apple.com/documentation/appintents/appshortcut, macOS 13.3+). Every phrase must name the app
    // with `\(.applicationName)` [W22b] [AI19]. Prior art: the probe's `ProbeShortcuts` (CI run 46149736973), whose
    // metadata lists it under `autoShortcuts`.
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SearchInShotkeeperIntent(),
            phrases: [
                "Search screenshots in \(.applicationName)",
                "Open \(.applicationName) search",
            ],
            shortTitle: "Search Screenshots",
            systemImageName: "magnifyingglass"
        )
    }
}
