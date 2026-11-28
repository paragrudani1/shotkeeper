import AppKit
import ShotkeeperCore
import SwiftUI

// The preview's title area (wave 2 design §2 "Where the two new actions go", §5.1, §5.2): the title with its two
// quiet icon buttons (✎ Edit name, ✦ Analyze Again), the name editor that replaces it, and the status line under it.
// Wording and rules are core's (`SearchWindowState`, `NameEditorState`, `SearchStatusLine`).

/// The title, or the editor while the selected row's name is being edited, then the status line.
struct SearchPreviewTitle: View {
    let item: SearchResultItem
    let model: SearchViewModel
    let actions: SearchViewActions

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let editor = model.state.nameEditor, editor.rowID == item.id {
                NameEditorView(model: model, editor: editor, actions: actions)
            } else {
                titleRow
            }
            if let line = model.state.statusLine {
                SearchStatusLineView(line: line)
            }
        }
    }

    /// 18 pt semibold, up to 2 lines; the icon buttons sit top-aligned with its first line, 8 pt from it, 4 pt apart.
    private var titleRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(item.title)
                .font(.system(size: 18, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Button(action: actions.editName) {
                    Image(systemName: "pencil")
                }
                .buttonStyle(PanelIconButtonStyle())
                .help(SearchWindowState.editNameHelp)
                .accessibilityLabel("Edit name")
                // Analyze Again stays disabled until ticket 08. A disabled button shows no tooltip of its own, so the
                // tooltip is on a container's shape around it (as for the disabled Source pill).
                HStack(spacing: 0) {
                    Button {} label: {
                        Image(systemName: "sparkles")
                    }
                    .buttonStyle(PanelIconButtonStyle())
                    .disabled(true)
                    .accessibilityLabel("Analyze Again")
                }
                .contentShape(Rectangle())
                .help(SearchWindowState.analyzeAgainHelp)
            }
        }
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

/// The status line under the title (design §2 "Where results go"): a 12 pt symbol, the first phrase semibold in the
/// tone's color, the rest in secondary text, an optional small button; at most 2 lines, the full text in the tooltip
/// and the VoiceOver label.
struct SearchStatusLineView: View {
    let line: SearchStatusLine
    /// A press on the line's button (ticket 08: Use This Name, Fix Settings…).
    var onButton: (SearchStatusLineAction) -> Void = { _ in }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: line.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(color)
                (Text(line.lead).fontWeight(.semibold).foregroundStyle(color)
                    + Text(line.detail.map { " " + $0 } ?? "").foregroundStyle(Brand.secondaryText))
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(line.text)
            .help(line.text)
            if let button = line.button {
                if button.isPrimary {
                    Button(button.title) { onButton(button.action) }.buttonStyle(BrandPrimaryButtonStyle())
                } else {
                    Button(button.title) { onButton(button.action) }.buttonStyle(PanelSecondaryButtonStyle())
                }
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
    func makeBody(configuration: Configuration) -> some View {
        PanelIconButton(configuration: configuration)
    }

    private struct PanelIconButton: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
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
            if configuration.isPressed { return 0.16 }
            return hovering ? 0.08 : 0
        }
    }
}
