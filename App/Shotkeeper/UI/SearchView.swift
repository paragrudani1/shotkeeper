import AppKit
import ShotkeeperCore
import SwiftUI

/// What the search window's controls do. The panel controller supplies real ones; snapshots use `.none`.
struct SearchViewActions {
    var open: (URL) -> Void
    var copy: (URL) -> Void
    /// A click on the Copy Text badge: ⇧⌘C, or "Read text again" on a failed row.
    var clickCopyTextBadge: () -> Void
    /// The ✎ button (⌘E), and the name editor's Save (↩) and Cancel (esc) buttons.
    var editName: () -> Void
    /// The ✦ button (⇧⌘E): Analyze Again, or the reason line when it is not available.
    var analyzeAgain: () -> Void
    /// A status line's button: Use This Name, Fix Settings….
    var statusLineButton: (SearchStatusLineAction) -> Void
    /// The consent card's Allow (↩) and Cancel (esc, or a click outside it) (wave 2 ticket 09).
    var allowConsent: () -> Void = {}
    var cancelConsent: () -> Void = {}
    var saveName: () -> Void
    var cancelName: () -> Void
    var reveal: (URL) -> Void
    var quickLook: () -> Void
    /// A result was dragged out and the drop was accepted (counts as an open, clean-up ticket 04).
    var dragOut: (URL) -> Void = { _ in }
    var processExisting: () -> Void

    @MainActor static let none = SearchViewActions(open: { _ in }, copy: { _ in }, clickCopyTextBadge: {}, editName: {},
                                                   analyzeAgain: {}, statusLineButton: { _ in },
                                                   saveName: {}, cancelName: {}, reveal: { _ in }, quickLook: {},
                                                   processExisting: {})
}

/// The search window (spec PR 2): 880×540, radius 16. Row 1 field, row 2 type chips and filter pills
/// (`SearchFilterViews.swift`), a 330 pt list and a preview, a 36 pt footer with key hints. The material and the shadow come from the panel; `opaqueBackground` draws the
/// window background instead, for snapshots (offscreen rendering cannot show behind-window blur).
struct SearchView: View {
    static let size = CGSize(width: 880, height: 540)
    static let cornerRadius: CGFloat = 16
    static let listWidth: CGFloat = 330

    let model: SearchViewModel
    var actions: SearchViewActions
    var opaqueBackground = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchRow
            chipRow
                .disabled(isAskingConsent)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .disabled(isAskingConsent)
            Divider()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            if opaqueBackground { Color(nsColor: .windowBackgroundColor) }
        }
        .overlayPreferenceValue(FilterPillAnchorKey.self) { anchors in
            pickerOverlay(anchors)
        }
        .overlayPreferenceValue(PreviewAreaAnchorKey.self) { area in
            if let card = model.state.consentCard {
                SearchConsentOverlay(card: card, previewArea: area, allow: actions.allowConsent,
                                     cancel: actions.cancelConsent)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .onAppear { fieldFocused = searchFieldKeepsFocus }
        .onChange(of: model.focusRequest) { _, _ in fieldFocused = searchFieldKeepsFocus }
        // A picker takes the focus while it is open and gives it back to the field when it closes (design §6).
        .onChange(of: model.state.isPickerOpen) { _, open in fieldFocused = !open }
        // So does the name editor (wave 2 design §9): its field takes the focus when it opens (`NameEditorView`), and
        // the search field gets it back on Save, Cancel or anything else that closes it.
        .onChange(of: model.state.isEditingName) { _, editing in
            if !editing { fieldFocused = !model.state.isPickerOpen }
        }
        // Full Keyboard Access may have moved the focus to the card's Cancel or Allow: the field gets it back when the
        // card closes.
        .onChange(of: isAskingConsent) { _, asking in
            if !asking { fieldFocused = searchFieldKeepsFocus }
        }
    }

    /// The consent card is open (wave 2 ticket 09). Everything behind it except the search field is disabled, so
    /// Full Keyboard Access cycles only the field, Cancel and Allow, and Space can't press a control behind the card
    /// (review of PR #47; core ignores those controls too). The field keeps the keyboard; the panel routes ↩ and Esc to
    /// the card and swallows typing.
    private var isAskingConsent: Bool { model.state.consentCard != nil }

    /// Neither a picker nor the name editor holds the focus.
    private var searchFieldKeepsFocus: Bool {
        !model.state.isPickerOpen && !model.state.isEditingName
    }

    // MARK: Picker

    /// The open picker, hung under its pill (right edges aligned), over the list and preview. A click anywhere else
    /// closes it.
    @ViewBuilder
    private func pickerOverlay(_ anchors: [SearchFilterKind: Anchor<CGRect>]) -> some View {
        if let picker = model.state.datePicker, let anchor = anchors[.date] {
            hung(under: anchor, width: DatePickerPanel.width) {
                DatePickerPanel(model: model, picker: picker, opaqueBackground: opaqueBackground)
            }
        } else if let picker = model.state.sourcePicker, let anchor = anchors[.source] {
            hung(under: anchor, width: SourcePickerPanel.width) {
                SourcePickerPanel(model: model, picker: picker, opaqueBackground: opaqueBackground)
            }
        }
    }

    private func hung<Content: View>(under anchor: Anchor<CGRect>, width: CGFloat,
                                    @ViewBuilder picker: () -> Content) -> some View {
        let content = picker()
        return GeometryReader { proxy in
            let pill = proxy[anchor]
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.closePickers() }
                    .accessibilityHidden(true)
                content
                    .fixedSize(horizontal: false, vertical: true)
                    // 6 pt under row 2 (design): the pill's bottom, row 2's 8 pt bottom padding, then the gap.
                    .offset(x: pill.maxX - width, y: pill.maxY + 8 + 6)
            }
        }
    }

    // MARK: Rows 1 and 2

    private var searchRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search screenshots by what is in them",
                      text: Binding(get: { model.state.text }, set: { model.setText($0) }))
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .focused($fieldFocused)
                .accessibilityLabel("Search screenshots")
            if model.state.showsClearButton {
                Button {
                    model.setText("")
                    fieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(isAskingConsent)
                .accessibilityLabel("Clear search")
                .help("Clear search")
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
    }

    private var chipRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(SearchChip.allCases, id: \.self) { chip in
                    let selected = model.state.chip == chip
                    Button(chip.title) { model.selectChip(chip) }
                        .buttonStyle(SearchChipStyle(isSelected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(chip.help)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Type")
            Spacer(minLength: 0)
            DateFilterPill(model: model)
            SourceFilterPill(model: model)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: Body

    @ViewBuilder
    private var content: some View {
        switch model.state.phase {
        case .loading:
            Color.clear
        case .results:
            HStack(spacing: 0) {
                SearchResultList(model: model, actions: actions)
                    .frame(width: Self.listWidth)
                Divider()
                Group {
                    if let item = model.selected {
                        SearchPreview(item: item, model: model, actions: actions)
                    } else {
                        Color.clear
                    }
                }
                .anchorPreference(key: PreviewAreaAnchorKey.self, value: .bounds) { $0 }
            }
        case .noMatch(let message):
            SearchMessageView(symbol: "magnifyingglass", tint: .secondary, title: message.title, message: message.message) {
                HStack(spacing: 8) {
                    ForEach(model.state.noMatchButtons, id: \.self) { button in
                        Button(button.title) {
                            switch button {
                            case .clearFilters: model.clearFilters()
                            case .clearSearch: model.clearSearch()
                            }
                        }
                        .buttonStyle(PanelSecondaryButtonStyle())
                        .help(model.state.help(for: button))
                    }
                }
            }
        case .emptyIndex:
            SearchMessageView(symbol: "viewfinder", tint: Brand.indigo, title: "No screenshots yet",
                              message: "Take a screenshot with ⌘⇧4. Shotkeeper gives it a name from its content, and it shows up here in a few seconds.") {
                Button("Process Existing Screenshots…", action: actions.processExisting)
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .help("Name and index the screenshots already in the watched folder")
            }
        case .error(let message):
            SearchMessageView(symbol: "exclamationmark.triangle", tint: Color(nsColor: .systemOrange),
                              title: message.title, message: message.message) { EmptyView() }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            Text(model.state.footerText)
                .font(.system(size: 12))
                .foregroundStyle(Brand.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 8)
            KeyHint(keys: "↑↓", label: "Select", spoken: "Up or Down Arrow")
            KeyHint(keys: "↩", label: "Open", spoken: "Return")
            KeyHint(keys: "Space", label: "Quick Look", spoken: "Space")
            KeyHint(keys: "⌘C", label: "Copy", spoken: "Command C")
            KeyHint(keys: "esc", label: "Close", spoken: "Escape")
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
    }
}

/// Type chip: the selected one is filled indigo with white text; the others have a light neutral fill.
struct SearchChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? AnyShapeStyle(Color.white) : AnyShapeStyle(HierarchicalShapeStyle.primary))
            .padding(.horizontal, 11)
            .frame(height: 24)
            .background(Capsule().fill(isSelected ? AnyShapeStyle(Brand.indigo)
                                                  : AnyShapeStyle(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07))))
            .contentShape(Capsule())
    }
}

/// A keycap and its action in the footer ("⌘C Copy").
struct KeyHint: View {
    let keys: String
    let label: String
    let spoken: String

    var body: some View {
        HStack(spacing: 5) {
            Text(keys)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Brand.secondaryText)
                .padding(.horizontal, 5)
                .frame(minWidth: 20, minHeight: 18)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Brand.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(spoken): \(label)")
    }
}

/// Centered icon, title, text and an optional button (no match, empty index, error).
struct SearchMessageView<Accessory: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let message: String
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(tint)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Brand.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            accessory().padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - List

struct SearchResultList: View {
    let model: SearchViewModel
    let actions: SearchViewActions

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.state.items.enumerated()), id: \.element.id) { offset, item in
                        SearchResultRow(item: item, isSelected: offset == model.state.selectedIndex,
                                        now: model.now(), time: model.time,
                                        indicator: indicator(for: item.id),
                                        accessibilityText: model.state.rowAccessibilityLabel(item, now: model.now()),
                                        onDragOut: { actions.dragOut(URL(fileURLWithPath: item.path)) }) { clickCount in
                            // AppKit clicks: select on the first mouse-down (no double-click delay), open on the second.
                            if clickCount >= 2 { actions.open(URL(fileURLWithPath: item.path)) } else { model.select(offset) }
                        }
                        .id(item.id)
                        .accessibilityAction { model.select(offset) }
                        .accessibilityAction(named: "Open") { actions.open(URL(fileURLWithPath: item.path)) }
                    }
                }
                .padding(8)
            }
            // The id and the index: a refresh that re-sorts the list keeps the selected row (followed by path) but
            // moves it, and the row must stay in view then too.
            .onChange(of: SelectionPosition(id: model.state.selected?.id, index: model.state.selectedIndex)) { _, position in
                guard let id = position.id else { return }
                proxy.scrollTo(id)  // no anchor: scrolls only as far as needed
            }
        }
        .accessibilityLabel("Results")
    }
}

extension SearchResultList {
    /// The row's trailing indicator (design §5.4): a spinner while analyzing (or renaming, after 0.3 s), `clock`
    /// while waiting to analyze (warning color when the queue is held).
    func indicator(for id: Int64) -> SearchRowIndicator? {
        switch model.state.activity(for: id) {
        case .renaming?: return model.showsSavingSpinner ? .spinner : nil
        case .analyzing?: return .spinner
        case .waitingToAnalyze(let held)?: return .clock(held: held)
        case nil: return nil
        }
    }
}

/// What sits at a result row's trailing edge.
enum SearchRowIndicator: Equatable {
    case spinner
    case clock(held: Bool)
}

/// What the result list scrolls to follow: the selected row and where it is in the list.
private struct SelectionPosition: Equatable {
    let id: Int64?
    let index: Int?
}

struct SearchResultRow: View {
    let item: SearchResultItem
    let isSelected: Bool
    let now: Date
    let time: TimeLabel
    /// The row's end: a 12 pt spinner (renaming after 0.3 s, analyzing) or `clock` (waiting to analyze), design §5.4.
    var indicator: SearchRowIndicator?
    /// The VoiceOver label with the row's activity ("…, renaming"); nil reads the item's own label.
    var accessibilityText: String?
    /// The row was dragged out and the drop was accepted. Declared before `onMouseDown`, which callers pass as the
    /// trailing closure.
    var onDragOut: () -> Void = {}
    /// Mouse-down on the row with its click count (1 = select, 2 = open).
    var onMouseDown: (Int) -> Void = { _ in }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.thumbnailSource) private var thumbnails

    var body: some View {
        HStack(spacing: 10) {
            ThumbnailView(path: item.path, side: 44, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(item.subtitle(now: now, time: time))
                    .font(.system(size: 12))
                    .foregroundStyle(Brand.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            switch indicator {
            case .spinner?:
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 12, height: 12)
            case .clock(let held)?:
                Image(systemName: "clock")
                    .font(.system(size: 12))
                    .foregroundStyle(held ? Brand.warningText : Brand.secondaryText)
                    .frame(width: 12, height: 12)
            case nil:
                EmptyView()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Brand.indigo.opacity(colorScheme == .dark ? 0.34 : 0.14))
            }
        }
        .overlay {
            FileDragArea(path: item.path, dragImage: { thumbnails.cached(item.path, 44) }, onMouseDown: onMouseDown,
                         onDragOut: onDragOut)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText ?? item.accessibilityLabel(now: now, time: time))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Preview

struct SearchPreview: View {
    let item: SearchResultItem
    let model: SearchViewModel
    let actions: SearchViewActions

    private var url: URL { URL(fileURLWithPath: item.path) }

    var body: some View {
        // Height budget (540 window): the body is ~410 pt; image 220 + title + a 2-line description + tags + the
        // metadata grid + the buttons fit without scrolling. Longer text scrolls; the buttons stay put.
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    PreviewImageView(path: item.path, title: item.title, pill: model.pill,
                                     badge: model.state.copyTextBadge, onCopyText: actions.clickCopyTextBadge,
                                     onDoubleClick: { actions.open(url) }, onDragOut: { actions.dragOut(url) })
                    VStack(alignment: .leading, spacing: 3) {
                        // The title with ✎ and ✦, or the name editor; then the status line (SearchTitleViews.swift).
                        SearchPreviewTitle(item: item, model: model, actions: actions)
                        if let description = item.description {
                            Text(description)
                                .font(.system(size: 13))
                                .foregroundStyle(Brand.secondaryText)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !item.tags.isEmpty {
                        FlowLayout(spacing: 6) {
                            ForEach(item.tags, id: \.self) { tag in
                                Button("#\(tag)") { model.clickTag(tag) }
                                    .buttonStyle(TagChipStyle())
                                    .accessibilityLabel("Tag \(tag)")
                                    .help("Search for #\(tag)")
                            }
                        }
                    }
                    metadataGrid
                }
                .padding(.top, 12)
                .padding(.horizontal, 16)
            }
            HStack(spacing: 8) {
                Button("Open") { actions.open(url) }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .help("Open in the default app (↩)")
                Button("Copy Image") { actions.copy(url) }
                    .buttonStyle(PanelSecondaryButtonStyle())
                    .help("Copy the image (⌘C)")
                Button("Reveal in Finder") { actions.reveal(url) }
                    .buttonStyle(PanelSecondaryButtonStyle())
                    .help("Show the file in Finder (⌘R)")
                Button("Quick Look", action: actions.quickLook)
                    .buttonStyle(PanelSecondaryButtonStyle())
                    .help("Preview with Quick Look (Space)")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private var metadataGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 2) {
            let rows = item.metadata(time: model.time, organizedFolder: model.state.organizedFolder)
            GridRow {
                ForEach(rows, id: \.label) { row in
                    Text(row.label).font(.system(size: 11)).foregroundStyle(Brand.secondaryText)
                }
            }
            GridRow {
                ForEach(rows, id: \.label) { row in
                    Text(row.value).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        .help(ifSet: row.help)
                        .accessibilityLabel(row.accessibilityLabel)
                }
            }
        }
    }
}

/// "#tag": indigo text on a light indigo fill.
struct TagChipStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Brand.indigoText)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(Brand.indigo.opacity((colorScheme == .dark ? 0.22 : 0.12)
                                                              + (configuration.isPressed ? 0.1 : 0))))
            .contentShape(Capsule())
    }
}

/// The large preview: 220 pt tall, aspect fit, radius 12, thin border, the "✓ Copied" pill, and the Copy Text badge
/// (`CopyTextBadgeView`) in its bottom-right corner.
struct PreviewImageView: View {
    static let height: CGFloat = 220
    /// Longest side requested from QuickLook (points); the image is scaled to fit.
    static let requestSide: CGFloat = 640

    let path: String
    let title: String
    let pill: SearchPill?
    /// nil hides the badge (no text, no selection).
    var badge: CopyTextBadge?
    var onCopyText: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onDragOut: () -> Void = {}
    @Environment(\.thumbnailSource) private var source
    @Environment(\.displayScale) private var displayScale
    @State private var loaded: (path: String, image: NSImage)?

    var body: some View {
        let image = loaded?.path == path ? loaded?.image : source.cached(path, Self.requestSide)
        ZStack {
            Color.primary.opacity(0.04)
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(.tertiary)
            }
            switch pill {
            case .copied?:
                pillLabel("Copied", symbol: "checkmark")
            case .renamed?:
                pillLabel("Renamed", symbol: "checkmark")
            case .textCopied?:
                pillLabel("Text copied", symbol: "checkmark")
            case .noText?:
                pillLabel(SearchWindowState.noTextMessage, symbol: "text.viewfinder")
            case .problem(let message)?:
                pillLabel(message, symbol: "exclamationmark.triangle.fill")
            case nil:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .animation(.easeOut(duration: 0.15), value: pill)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(title)")
        .accessibilityAddTraits(.isImage)
        .overlay(alignment: .bottomTrailing) {
            // Its own VoiceOver element, outside the image's ignored children.
            if let badge {
                CopyTextBadgeView(badge: badge, action: onCopyText).padding(CopyTextBadgeView.inset)
            }
        }
        .overlayPreferenceValue(CopyTextBadgeFrameKey.self) { badgeAnchor in
            // Topmost, so every click on the image reaches the drag view; it hands a press on the badge to the badge.
            GeometryReader { proxy in
                FileDragArea(path: path, dragImage: { loadedImage }, onMouseDown: { if $0 >= 2 { onDoubleClick() } },
                             badgeFrame: badgeAnchor.map { proxy[$0] }, badgeHelp: badge?.help, onBadgeClick: onCopyText,
                             onDragOut: onDragOut)
            }
        }
        .task(id: path) {
            guard source.cached(path, Self.requestSide) == nil else { return }
            if let image = await source.load(path, Self.requestSide, displayScale) { loaded = (path, image) }
        }
    }

    private var loadedImage: NSImage? {
        loaded?.path == path ? loaded?.image : source.cached(path, Self.requestSide)
    }

    /// "✓ Copied", or a short problem ("This file is no longer there…"). Announced by the controller, so hidden here.
    private func pillLabel(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 30)
            .background(Capsule().fill(Color.black.opacity(0.72)))
            .padding(.horizontal, 24)
            .transition(.opacity)
            .accessibilityHidden(true)
    }
}

/// A transparent AppKit view over a result (row or preview image) that drags the file and reports clicks.
/// The drag puts `public.file-url` on the pasteboard (an `NSURL` writer), which Finder, Mail, Slack and browsers accept;
/// a SwiftUI `NSItemProvider(contentsOf:)` becomes a file promise, which Slack and Chrome often refuse. The only
/// operation offered is `.copy`, whatever modifier keys are held, so Finder never moves the user's file.
struct FileDragArea: NSViewRepresentable {
    let path: String
    var dragImage: () -> NSImage?
    var onMouseDown: (Int) -> Void
    /// The Copy Text badge's frame in this view (SwiftUI coordinates, origin top-left); nil when there is none.
    var badgeFrame: CGRect?
    /// The badge's tooltip. The drag view lies over the badge, so the badge's own `.help` never gets the hover.
    var badgeHelp: String?
    var onBadgeClick: () -> Void = {}
    /// A drag from this view ended with the drop accepted (any operation but none).
    var onDragOut: () -> Void = {}

    func makeNSView(context: Context) -> FileDragView {
        let view = FileDragView()
        view.setAccessibilityElement(false)  // the SwiftUI element above carries the label and actions
        return view
    }

    func updateNSView(_ view: FileDragView, context: Context) {
        view.path = path
        view.dragImage = dragImage
        view.onMouseDown = onMouseDown
        view.badgeFrame = badgeFrame
        view.badgeHelp = badgeHelp
        view.onBadgeClick = onBadgeClick
        view.onDragOut = onDragOut
    }
}

final class FileDragView: NSView, NSDraggingSource, NSViewToolTipOwner {
    var path = ""
    var dragImage: () -> NSImage? = { nil }
    var onMouseDown: (Int) -> Void = { _ in }
    /// The Copy Text badge's frame (SwiftUI coordinates, origin top-left). A press there belongs to the badge: it
    /// never starts a drag, never reports a click, and the next press elsewhere is not its double-click.
    var badgeFrame: CGRect? {
        didSet { if badgeFrame != oldValue { updateBadgeToolTip() } }
    }
    /// Shown on hover over `badgeFrame`. This view lies over the badge, so AppKit asks it, not the SwiftUI button.
    var badgeHelp: String? {
        didSet { if badgeHelp != oldValue { updateBadgeToolTip() } }
    }
    var onBadgeClick: () -> Void = {}
    var onDragOut: () -> Void = {}
    /// The tooltip rectangle now registered (view coordinates); nil when there is none.
    private(set) var badgeToolTipRect: NSRect?
    private var mouseDownLocation: NSPoint?
    private var pressIsOnBadge = false
    private var lastPressWasOnBadge = false
    /// Points the mouse must move with the button down before a drag starts.
    static let dragThreshold: CGFloat = 4

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        pressIsOnBadge = isOnBadge(event)
        defer { lastPressWasOnBadge = pressIsOnBadge }
        guard !pressIsOnBadge else {
            mouseDownLocation = nil
            return
        }
        mouseDownLocation = event.locationInWindow
        onMouseDown(lastPressWasOnBadge ? 1 : event.clickCount)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownLocation = nil
        if pressIsOnBadge, isOnBadge(event) { onBadgeClick() }  // like a button: released on it
        pressIsOnBadge = false
    }

    // MARK: The badge's tooltip

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateBadgeToolTip()  // the rectangle is measured from the top, which moves with the height
    }

    /// The badge's frame in view coordinates (the badge frame's origin is top-left).
    private var badgeRectInView: NSRect? {
        guard let badgeFrame else { return nil }
        return NSRect(x: badgeFrame.minX, y: isFlipped ? badgeFrame.minY : bounds.height - badgeFrame.maxY,
                      width: badgeFrame.width, height: badgeFrame.height)
    }

    private func updateBadgeToolTip() {
        removeAllToolTips()
        badgeToolTipRect = nil
        guard badgeHelp?.isEmpty == false, let rect = badgeRectInView, !rect.isEmpty else { return }
        addToolTip(rect, owner: self, userData: nil)
        badgeToolTipRect = rect
    }

    /// AppKit asks on the main thread (as for the dragging source above, the protocol is not main-actor annotated).
    nonisolated func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
                          userData data: UnsafeMutableRawPointer?) -> String {
        MainActor.assumeIsolated { badgeHelp ?? "" }
    }

    private func isOnBadge(_ event: NSEvent) -> Bool {
        guard let badgeFrame else { return false }
        let point = convert(event.locationInWindow, from: nil)
        return badgeFrame.contains(CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y))
    }

    override func mouseDragged(with event: NSEvent) {
        guard !pressIsOnBadge, let start = mouseDownLocation else { return }
        let location = event.locationInWindow
        guard hypot(location.x - start.x, location.y - start.y) >= Self.dragThreshold else { return }
        mouseDownLocation = nil
        guard !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let image = dragImage() ?? NSWorkspace.shared.icon(forFile: path)
        let side: CGFloat = 64
        let point = convert(location, from: nil)
        item.setDraggingFrame(NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                              contents: image)
        beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
    }

    nonisolated func draggingSession(_ session: NSDraggingSession,
                                     sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    nonisolated func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    /// AppKit ends the session on the main thread. A drop that was refused, or cancelled, has the operation `[]`.
    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                                     operation: NSDragOperation) {
        guard !operation.isEmpty else { return }
        MainActor.assumeIsolated { onDragOut() }
    }
}

/// Wraps children onto new lines (tag chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row(y: current.y + current.height + spacing)
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
