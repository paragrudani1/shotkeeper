import ShotkeeperCore
import SwiftUI

/// Settings › General, the rows under "Move into the organized folder" (wave 2 ticket 04, design §4): the "Sort into
/// subfolders" menu picker and, when a rule is chosen, the example path with its note (or why the organized folder
/// can't take subfolders) and the "left alone" line. The caller shows these only when an organized folder is set and
/// moving is on. Words come from core `SubfolderSettingsText`. Ticket 05 adds "Sort Existing Screenshots…" after the
/// "left alone" line: counting, the sheet alert, then the progress row with Stop (design §4; `SortText`).
struct SubfolderSettingsRows: View {
    @Binding var settings: AppSettings
    /// The organized folder's name as Finder shows it.
    let folderName: String
    let folderStatus: OrganizedFolderStatus
    /// "Sort Existing Screenshots…" (`FileActions.sorting`), which keeps running when Settings closes.
    let sorting: SortExistingRun

    var body: some View {
        Picker(SubfolderSettingsText.pickerTitle, selection: $settings.subfolderRule) {
            ForEach(SubfolderRule.allCases, id: \.self) { rule in
                Text(SubfolderSettingsText.title(for: rule)).tag(rule)
            }
        }
        .pickerStyle(.menu)
        if settings.subfolderRule != .off {
            if let warning = SubfolderSettingsText.warning(folderStatus, folderName: folderName) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color(nsColor: .systemOrange))
                        .accessibilityHidden(true)
                    Text(warning)
                        .foregroundStyle(Brand.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Warning: \(warning)")
            } else {
                LabeledContent(SubfolderSettingsText.exampleTitle) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(example)
                            .lineLimit(1).truncationMode(.middle)
                            .help(example)
                        if let note = SubfolderSettingsText.note(for: settings.subfolderRule) {
                            Text(note)
                                .font(.system(size: 11))
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .foregroundStyle(Brand.secondaryText)
                }
            }
            Text(SubfolderSettingsText.leftAlone).foregroundStyle(Brand.secondaryText)
            sortRow
                .alert(sorting.question?.alert.title ?? "", isPresented: questionShown, presenting: sorting.question) { question in
                    if let cancel = question.alert.cancelButton {
                        Button(question.alert.defaultButton) { Task { await sorting.start(question.plan) } }
                            .keyboardShortcut(.defaultAction)
                        Button(cancel, role: .cancel) {}
                    } else {
                        Button(question.alert.defaultButton) {}
                            .keyboardShortcut(.defaultAction)
                    }
                } message: { question in
                    Text(question.alert.message)
                }
        }
    }

    /// The button, "Counting screenshots…" with a spinner after 0.3 s, or "Sorting: 120 of 180 left" with a bar and
    /// Stop. Disabled while the organized folder is missing or unreadable (the warning row says why).
    @ViewBuilder
    private var sortRow: some View {
        if let progress = sorting.progress {
            HStack(spacing: 10) {
                Text(SortText.progress(progress)).monospacedDigit()
                    .fixedSize()
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .progressViewStyle(.linear)
                    .accessibilityLabel(SortText.progress(progress))
                Button(SortText.stopButton) { sorting.stop() }
                    .help("Stop sorting. Screenshots already sorted stay sorted; Undo All moves them back.")
            }
        } else {
            HStack(spacing: 8) {
                if sorting.showsSpinner {
                    ProgressView().controlSize(.small)
                        .accessibilityHidden(true)
                    Text(SortText.counting).foregroundStyle(Brand.secondaryText)
                }
                Spacer(minLength: 0)
                Button(SortText.button) {
                    let current = settings
                    let name = folderName
                    Task { await sorting.count(settings: current, folderName: name) }
                }
                .disabled(isBlocked || sorting.phase != .idle)
            }
        }
    }

    private var isBlocked: Bool { SubfolderSettingsText.warning(folderStatus, folderName: folderName) != nil }

    private var questionShown: Binding<Bool> {
        let sorting = self.sorting
        return Binding(get: { sorting.question != nil }, set: { shown in if !shown { sorting.question = nil } })
    }

    private var example: String {
        SubfolderSettingsText.example(rule: settings.subfolderRule, folderName: folderName,
                                      style: settings.filenameStyle, renameEnabled: settings.renameEnabled,
                                      capturedAt: FilenameStyleExample.date,
                                      timeZone: TimeZone(secondsFromGMT: 0)!) ?? ""
    }
}
