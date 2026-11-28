import AppKit
import ShotkeeperCore
import SwiftUI

// The preview's title area (wave 2 design §2 "Where the two new actions go", §5.1, §5.2): the title with its two
// quiet icon buttons (✎ Edit name, ✦ Analyze Again), the name editor that replaces it, and the status line under it.
// Wording and rules are core's (`SearchWindowState`, `NameEditorState`, `SearchStatusLine`).

/// The title, or the editor while the selected row's name is being edited, then the status line. When Analyze Again
/// gives a new title, the old one moves down into the status line, struck through, while the new one fades in (300 ms,
/// design §2 "The one bold choice"); with Reduce Motion the two cross-fade and nothing moves.
struct SearchPreviewTitle: View {
    let item: SearchResultItem
    let model: SearchViewModel
    let actions: SearchViewActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let editor = model.state.nameEditor, editor.rowID == item.id {
                NameEditorView(model: model, editor: editor, actions: actions)
            } else {
                titleRow
            }
            if let line = model.state.statusLine {
                SearchStatusLineView(line: line, onButton: actions.statusLineButton)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        // The turn-over: only Analyze Again's new title animates (Edit name shows its pill instead). The description,
        // tags, type and source cross-fade with it when the change feed's refresh lands.
        .animation(.easeInOut(duration: 0.3), value: model.turnOverCount)
    }

    /// 18 pt semibold, up to 2 lines; the icon buttons sit top-aligned with its first line, 8 pt from it, 4 pt apart.
    /// The title dims to 45% while Analyze Again runs (design §5.3).
    private var titleRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(item.title)
                .font(.system(size: 18, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(model.state.isAnalyzing(item.id) ? 0.45 : 1)
                .id(item.title)
                .transition(.opacity)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Button(action: actions.editName) {
                    Image(systemName: "pencil")
                }
                .buttonStyle(PanelIconButtonStyle())
                .help(SearchWindowState.editNameHelp)
                .accessibilityLabel("Edit name")
                analyzeAgainButton
            }
        }
    }

    /// ✦ (design §5.1, §5.3): enabled when Analyze Again is available; disabled while the row waits or is analyzed.
    /// When it is not available it looks disabled but a click still shows the reason line. A disabled button shows no
    /// tooltip of its own, so the tooltip is on a container's shape around it (as for the disabled Source pill).
    @ViewBuilder
    private var analyzeAgainButton: some View {
        let state = model.state.analyzeAgainButton
        HStack(spacing: 0) {
            Button(action: actions.analyzeAgain) {
                Image(systemName: "sparkles")
            }
            .buttonStyle(PanelIconButtonStyle(looksDisabled: state?.looksDisabled ?? true,
                                              looksPressed: state?.isPressed ?? false))
            .disabled(!(state?.isEnabled ?? false))
            .accessibilityLabel(state?.accessibilityLabel ?? "Analyze Again")
            .accessibilityHint(state?.accessibilityHint ?? "")
        }
        .contentShape(Rectangle())
        .help(state?.help ?? SearchWindowState.analyzeAgainHelp)
    }
}

/// The title turned into a field (design §5.2): an 18 pt rounded-border field holding the name without its
/// extension, all selected; under it the key hint (or the error, or a spinner after 0.3 s) with Cancel and Save.
/// ↩ and Esc reach it through the panel's key handler (`SearchPanelController.handleInNameEditor`); the field has
/// no `onSubmit`, so ↩ in an input method's candidate list commits the text and never saves.
struct NameEditorView: View {
    let model: SearchViewModel
    let editor: NameEditorState
    let actions: SearchViewActions
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("New name", text: Binding(get: { model.state.editingText ?? "" },
                                                set: { model.setEditingText($0) }))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 18, weight: .semibold))
                .focused($focused)
                .disabled(editor.isSaving)
                .accessibilityLabel("New name")
            HStack(spacing: 8) {
                hint
                Spacer(minLength: 8)
                Button("Cancel", action: actions.cancelName)
                    .buttonStyle(PanelSecondaryButtonStyle())
                    .help("Keep the current name (esc)")
                Button("Save", action: actions.saveName)
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(editor.isSaving)
                    .help("Rename the file (↩)")
            }
        }
        // Becoming first responder selects the field's text, so typing replaces the name (like the toast's editor).
        .onAppear { focused = true }
        // Disabled while saving drops the focus; an error keeps the editor open with the text selected again.
        .onChange(of: editor.isSaving) { _, saving in
            if !saving { focused = true }
        }
    }

    @ViewBuilder
    private var hint: some View {
        if model.showsSavingSpinner {
            ProgressView()
                .controlSize(.mini)
                .frame(width: 12, height: 12)
                .accessibilityLabel("Renaming")
        } else if let problem = editor.problem {
            Text(problem)
                .font(.system(size: 11))
                .foregroundStyle(Brand.errorText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(NameEditorState.keyHint)
                .font(.system(size: 11))
                .foregroundStyle(Brand.secondaryText)
                .accessibilityHidden(true)  // the field and the buttons say it
        }
    }
}

/// The status line under the title (design §2 "Where results go"): a 12 pt symbol (or spinner), the first phrase
/// semibold in the tone's color, the old title struck through after a turn-over, the rest in secondary text, an
/// optional small button; at most 2 lines, the full text in the tooltip and the VoiceOver label. "Kept your name" puts
/// its suggestion and Use This Name on a second line (design §5.3).
struct SearchStatusLineView: View {
    let line: SearchStatusLine
    /// A press on the line's button: Use This Name, Fix Settings….
    var onButton: (SearchStatusLineAction) -> Void = { _ in }

    var body: some View {
        Group {
            if line.detailOnOwnLine {
                VStack(alignment: .leading, spacing: 4) {
                    phrase(detail: nil)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let detail = line.detail {
                            Text(detail)
                                .font(.system(size: 12))
                                .foregroundStyle(Brand.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(detail)
                        }
                        button
                    }
                    .padding(.leading, 17)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    phrase(detail: line.detail)
                    button
                }
            }
        }
    }

    private func phrase(detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if line.showsSpinner {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 12, height: 12)
            } else {
                Image(systemName: line.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(color)
            }
            (Text(line.lead).fontWeight(.semibold).foregroundStyle(color)
                + struck
                + Text(detail.map { " " + $0 } ?? "").foregroundStyle(Brand.secondaryText))
                .font(.system(size: 12))
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.text)
        .help(line.text)
    }

    /// The old title after a turn-over: 12 pt, struck through in the secondary color (design §10).
    private var struck: Text {
        guard let title = line.struckTitle else { return Text("") }
        return Text(" ") + Text(title).strikethrough(true, color: Brand.secondaryText).foregroundStyle(Brand.secondaryText)
    }

    @ViewBuilder
    private var button: some View {
        if let button = line.button {
            if button.isPrimary {
                Button(button.title) { onButton(button.action) }.buttonStyle(BrandPrimaryButtonStyle())
            } else {
                Button(button.title) { onButton(button.action) }.buttonStyle(PanelSecondaryButtonStyle())
            }
        }
    }

    private var color: Color {
        switch line.tone {
        case .secondary: return Brand.secondaryText
        case .brand: return Brand.indigoText
        case .warning: return Brand.warningText
        case .error: return Brand.errorText
        }
    }
}

/// A quiet 22×22 icon button (design §2): a 13 pt symbol in `.secondary`, no fill until hover (label 8%) or press
/// (label 16%), radius 6.
struct PanelIconButtonStyle: ButtonStyle {
    /// Drawn as disabled while still clickable (✦ when Analyze Again is not available: a click explains why).
    var looksDisabled = false
    /// Drawn pressed (✦ while its consent card is open, design §5.3).
    var looksPressed = false

    func makeBody(configuration: Configuration) -> some View {
        PanelIconButton(configuration: configuration, looksDisabled: looksDisabled, looksPressed: looksPressed)
    }

    private struct PanelIconButton: View {
        let configuration: ButtonStyleConfiguration
        let looksDisabled: Bool
        let looksPressed: Bool
        @Environment(\.isEnabled) private var enabled
        /// ✦ drawn pressed stays drawn enabled while the controls behind the consent card are disabled (`SearchView`).
        private var isEnabled: Bool { (enabled || looksPressed) && !looksDisabled }
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(fillOpacity)))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { hovering = $0 }
        }

        private var fillOpacity: Double {
            guard isEnabled else { return 0 }
            if configuration.isPressed || looksPressed { return 0.16 }
            return hovering ? 0.08 : 0
        }
    }
}
