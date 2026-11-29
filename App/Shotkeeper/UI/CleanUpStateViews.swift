import ShotkeeperCore
import SwiftUI

/// The check running (design §6 "Checking"): a spinner while walking, a bar while comparing and while checking
/// opens, Stop (Esc, ⌘.).
struct CleanUpCheckingView: View {
    let title: String
    let progress: CleanUpProgress?
    let stop: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            switch progress {
            case .comparing(let done, let total):
                Text(CleanUpText.comparing(total: total)).font(.system(size: 13, weight: .semibold))
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .progressViewStyle(.linear)
                    .frame(width: 220)
                Text(CleanUpText.comparingProgress(done: done, total: total))
                    .font(.system(size: 12)).foregroundStyle(Brand.secondaryText).monospacedDigit()
            case .checkingOpens(let done, let total):
                Text(CleanUpText.checkingOpens(total: total)).font(.system(size: 13, weight: .semibold))
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .progressViewStyle(.linear)
                    .frame(width: 220)
                Text(CleanUpText.comparingProgress(done: done, total: total))
                    .font(.system(size: 12)).foregroundStyle(Brand.secondaryText).monospacedDigit()
            case .listing(let files):
                ProgressView().controlSize(.regular)
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(CleanUpText.filesSoFar(files))
                    .font(.system(size: 12)).foregroundStyle(Brand.secondaryText).monospacedDigit()
            case nil:
                ProgressView().controlSize(.regular)
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            Button(CleanUpText.stop, action: stop)
                .buttonStyle(PanelSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .help("Stop (Esc)")
                .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .accessibilityElement(children: .contain)
    }
}

/// A centered state with a symbol, a title, a message and an optional button (design §6).
struct CleanUpCenteredState: View {
    let symbol: String
    let tint: Color
    let title: String
    let message: String
    var buttonTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Brand.secondaryText)
                .frame(maxWidth: 380)
                .fixedSize(horizontal: false, vertical: true)
            if let buttonTitle {
                Button(buttonTitle, action: action)
                    .buttonStyle(PanelSecondaryButtonStyle())
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .accessibilityElement(children: .contain)
    }
}

/// The warning banner under the header (design §6: a folder missing or unreadable while the other is listed).
struct CleanUpBanner: View {
    let text: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Brand.warningText)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Brand.warningText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(buttonTitle, action: action)
                .buttonStyle(PanelSecondaryButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
        .accessibilityElement(children: .combine)
    }
}
