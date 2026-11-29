import ShotkeeperCore
import SwiftUI

/// The Clean Up list (design §5.2–§5.4): pinned section headers, duplicate groups, then Never opened
/// (`CleanUpNeverOpened.swift`), ↑/↓ and Space from the keyboard.
struct CleanUpList: View {
    let model: CleanUpCheck
    @FocusState private var focused: Bool

    var body: some View {
        let state = model.state
        VStack(spacing: 0) {
            if let line = state.showingTickedLine {
                Text(line)
                    .font(.system(size: 12)).foregroundStyle(Brand.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                Hairline()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section {
                            if state.groups.isEmpty {
                                Text(state.showOnlyTicked ? CleanUpText.noTickedCopies : CleanUpText.noDuplicates)
                                    .font(.system(size: 13)).foregroundStyle(Brand.secondaryText)
                                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                    .padding(.horizontal, 16)
                                Hairline()
                            }
                            ForEach(state.groups) { group in
                                CleanUpGroupView(group: group, model: model)
                                Hairline()
                            }
                        } header: {
                            CleanUpSectionHeader(model: model)
                        }
                        Section {
                            CleanUpNeverOpenedRows(model: model)
                        } header: {
                            CleanUpNeverOpenedHeader(model: model)
                        }
                    }
                }
                .onChange(of: state.selection) { _, selection in
                    guard let selection else { return }
                    withAnimation(nil) { proxy.scrollTo(selection) }
                }
            }
            .focusable(interactions: .edit)
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.upArrow) {
                model.moveSelection(by: -1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                model.moveSelection(by: 1)
                return .handled
            }
            .onKeyPress(.space) {
                model.toggleSelected()  // ticks; never Quick Look or scroll (design §11)
                return .handled
            }
            .onAppear { focused = true }
        }
    }
}

/// The Duplicates header, pinned while the list scrolls (design §5.2).
struct CleanUpSectionHeader: View {
    let model: CleanUpCheck

    var body: some View {
        let state = model.state
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(CleanUpText.duplicatesTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if state.duplicatesSummary != nil {
                    Button(CleanUpText.selectAll) { model.selectAll(.duplicates) }
                        .buttonStyle(SmallSecondaryButtonStyle())
                        .disabled(!state.canSelectAll(.duplicates))
                        .help("Tick every extra copy (⌘A)")
                    Button(CleanUpText.selectNone) { model.selectNone(.duplicates) }
                        .buttonStyle(SmallSecondaryButtonStyle())
                        .disabled(!state.canSelectNone(.duplicates))
                        .help("Untick every copy (⇧⌘A)")
                }
            }
            if let summary = state.duplicatesSummary {
                Text(summary).font(.system(size: 12)).foregroundStyle(Brand.secondaryText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// One group of identical files: one thumbnail and title, then the copies with a bracket (design §5.2).
struct CleanUpGroupView: View {
    let group: CleanUpReviewState.GroupRow
    let model: CleanUpCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ThumbnailView(path: group.thumbnailPath, side: 44, cornerRadius: 8)
                Text(group.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                Text(group.copiesText).font(.system(size: 12)).foregroundStyle(Brand.secondaryText)
            }
            .frame(height: 52)
            .accessibilityHidden(true)  // the group container carries the same words
            HStack(spacing: 0) {
                Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 2)
                    .padding(.leading, 21)
                VStack(spacing: 0) {
                    ForEach(group.copies) { copy in
                        CleanUpCopyRow(copy: copy, model: model).id(copy.path)
                    }
                }
                .padding(.leading, 4)
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(group.accessibilityLabel)
    }
}

/// One copy: Keep pill or checkbox, file name, folder, note, date (design §5.2, §5.4).
struct CleanUpCopyRow: View {
    let copy: CleanUpReviewState.CopyRow
    let model: CleanUpCheck
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if copy.isKeep {
                    KeepPill().help(copy.keepHelp ?? "")
                } else {
                    Toggle("", isOn: Binding(get: { copy.isTicked }, set: { _ in model.toggleTick(copy.path) }))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .disabled(!copy.canTick)
                        .help(CleanUpText.tickHelp)
                }
            }
            .frame(width: 44, alignment: .leading)
            Text(copy.name)
                .font(.system(size: 13))
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(copy.folder)
                .font(.system(size: 12)).foregroundStyle(Brand.secondaryText)
                .lineLimit(1).truncationMode(.middle)
                .frame(width: 150, alignment: .leading)
                .help(copy.folderHelp)
            if let note = copy.note {
                Text(note.text)
                    .font(.system(size: 11, weight: note.isBrand ? .medium : .regular))
                    .foregroundStyle(note.isBrand ? Brand.indigoText : note.isWarning ? Brand.warningText : Brand.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
            }
            if !copy.isKeep, hovering || copy.isSelected {
                Button(CleanUpText.keepThisCopy) { model.keep(copy.path) }
                    .buttonStyle(SmallSecondaryButtonStyle())
                    .disabled(!copy.canKeep)  // a changed group is locked until Check Again (ticket 08)
                    .help(CleanUpText.keepThisCopyHelp)
                    .frame(width: 96, alignment: .trailing)
            } else {
                Text(copy.date)
                    .font(.system(size: 12)).foregroundStyle(Brand.secondaryText)
                    .monospacedDigit()
                    .frame(width: 96, alignment: .trailing)
            }
        }
        .padding(.leading, 8).padding(.trailing, 6)
        .frame(height: 32)
        .background {
            if copy.isSelected {
                RoundedRectangle(cornerRadius: 8).fill(Brand.indigo.opacity(colorScheme == .dark ? 0.34 : 0.14))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.select(copy.path) }  // a click selects; only the checkbox ticks (design §5.4)
        .onHover { hovering = $0 }
        .contextMenu {
            if !copy.isKeep {
                Button(copy.isTicked ? CleanUpText.untick : CleanUpText.tick) { model.toggleTick(copy.path) }
                    .disabled(!copy.canTick)
                Button(CleanUpText.keepThisCopy) { model.keep(copy.path) }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(!copy.canKeep)
                Divider()
            }
            Button(CleanUpText.quickLook) { model.quickLook(copy.path) }
                .keyboardShortcut("y", modifiers: .command)
            Button(CleanUpText.revealInFinder) { model.revealInFinder(copy.path) }
                .keyboardShortcut("r", modifiers: .command)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(copy.accessibilityLabel)
        .accessibilityAddTraits(copy.isSelected ? [.isSelected] : [])
        .accessibilityAction { if copy.canTick { model.toggleTick(copy.path) } }
        .accessibilityAction(named: CleanUpText.keepThisCopy) { model.keep(copy.path) }
        .accessibilityAction(named: CleanUpText.quickLook) { model.quickLook(copy.path) }
        .accessibilityAction(named: CleanUpText.revealInFinder) { model.revealInFinder(copy.path) }
    }
}

/// "Keep": indigo text on the indigo tag fill, a capsule (design §5.2, §12).
struct KeepPill: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(CleanUpText.keepPill)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Brand.indigoText)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(Brand.indigo.opacity(colorScheme == .dark ? 0.22 : 0.12)))
    }
}

/// The small secondary buttons in section headers and rows (design: 20 pt, 11.5 pt text).
struct SmallSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 5))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 5))
    }
}
