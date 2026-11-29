import ShotkeeperCore
import SwiftUI

/// The Never opened header, pinned while the list scrolls (ticket 06, design §5.3): the title with Select All/None,
/// the sentence with the inline age picker and the counts, and the note on how opens are counted. The note is the
/// one place that says macOS may have no record (design departure 2: not on every row).
struct CleanUpNeverOpenedHeader: View {
    let model: CleanUpCheck

    var body: some View {
        let state = model.state
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(CleanUpText.neverOpenedTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if state.showsNeverOpenedSelectButtons {
                    Button(CleanUpText.selectAll) { model.selectAll(.neverOpened) }
                        .buttonStyle(SmallSecondaryButtonStyle())
                        .disabled(!state.canSelectAll(.neverOpened))
                        .help("Tick every screenshot in Never opened (⌘A)")
                    Button(CleanUpText.selectNone) { model.selectNone(.neverOpened) }
                        .buttonStyle(SmallSecondaryButtonStyle())
                        .disabled(!state.canSelectNone(.neverOpened))
                        .help("Untick every screenshot in Never opened (⇧⌘A)")
                }
            }
            HStack(spacing: 4) {
                Text(CleanUpText.neverOpenedLead)
                Picker(CleanUpText.agePickerLabel, selection: Binding(get: { state.age }, set: { model.setAge($0) })) {
                    ForEach(CleanUpAge.allCases, id: \.self) { age in
                        Text(age.title).tag(age)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel(CleanUpText.agePickerLabel)
                Text(state.neverOpenedSummary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(.system(size: 12))
            .foregroundStyle(Brand.secondaryText)
            Text(state.neverOpenedNote)
                .font(.system(size: 12)).foregroundStyle(Brand.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// The Never opened rows, or the line that says there are none (design §5.3, §6).
struct CleanUpNeverOpenedRows: View {
    let model: CleanUpCheck

    var body: some View {
        let state = model.state
        if let empty = state.neverOpenedEmptyText {
            Text(empty)
                .font(.system(size: 13)).foregroundStyle(Brand.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .padding(.horizontal, 16)
            Hairline()
        }
        ForEach(state.neverOpenedRows) { row in
            CleanUpNeverOpenedRow(row: row, model: model).id(row.path)
            Hairline()
        }
    }
}

/// One never-opened screenshot (56 pt): checkbox, 44 pt thumbnail, title over folder, date taken and size in fixed
/// columns (design §5.3, §5.4). A click selects; only the checkbox ticks. Quick Look and Reveal don't count as opened.
struct CleanUpNeverOpenedRow: View {
    let row: CleanUpReviewState.NeverOpenedRow
    let model: CleanUpCheck
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { row.isTicked }, set: { _ in model.toggleTick(row.path) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!row.canTick)  // changed since the list was made (ticket 08)
                .help(CleanUpText.tickHelp)
            ThumbnailView(path: row.path, side: 44, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(.primary)
                Text(row.folder)
                    .font(.system(size: 12)).foregroundStyle(Brand.secondaryText)
                    .lineLimit(1).truncationMode(.middle)
                    .help(row.folderHelp)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let note = row.note {  // "Left in place: <reason>" (ticket 07), "Changed since the list was made" (08)
                Text(note.text)
                    .font(.system(size: 11))
                    .foregroundStyle(note.isWarning ? Brand.warningText : Brand.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text(row.date)
                .frame(width: 96, alignment: .trailing)
            Text(row.size)
                .frame(width: 64, alignment: .trailing)
        }
        .font(.system(size: 12))
        .foregroundStyle(Brand.secondaryText)
        .monospacedDigit()
        .padding(.leading, 12).padding(.trailing, 10)
        .frame(height: 56)
        .background {
            if row.isSelected {
                RoundedRectangle(cornerRadius: 10).fill(Brand.indigo.opacity(colorScheme == .dark ? 0.34 : 0.14))
                    .padding(.horizontal, 4)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.select(row.path) }
        .contextMenu {
            Button(row.isTicked ? CleanUpText.untick : CleanUpText.tick) { model.toggleTick(row.path) }
                .disabled(!row.canTick)
            Divider()
            Button(CleanUpText.quickLook) { model.quickLook(row.path) }
                .keyboardShortcut("y", modifiers: .command)
            Button(CleanUpText.revealInFinder) { model.revealInFinder(row.path) }
                .keyboardShortcut("r", modifiers: .command)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(row.isSelected ? [.isSelected] : [])
        .accessibilityAction { model.toggleTick(row.path) }
        .accessibilityAction(named: CleanUpText.quickLook) { model.quickLook(row.path) }
        .accessibilityAction(named: CleanUpText.revealInFinder) { model.revealInFinder(row.path) }
    }
}
