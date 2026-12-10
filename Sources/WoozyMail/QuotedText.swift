// The small control under a reply whose quoted earlier mail was left out ("··· Show quoted text"), and the quoted words it reveals in plain text. What is hidden by default is unchanged.
import SwiftUI

/// Which messages the reader asked to see the quoted mail of. Kept until the app quits; asking again hides it.
@MainActor @Observable
final class QuoteChoices {
    static let shared = QuoteChoices()
    private(set) var shown: Set<String> = []

    func isShown(_ messageID: String) -> Bool { shown.contains(messageID) }

    func toggle(_ messageID: String) {
        if shown.contains(messageID) { shown.remove(messageID) } else { shown.insert(messageID) }
    }

    func show(_ messageID: String) { shown.insert(messageID) }
}

/// The control, with the quoted words under it when the message is plain text (`quoted` is nil for a web page, which the
/// page's own class shows and hides).
struct QuotedText: View {
    var messageID: String
    var quoted: String?
    var choices: QuoteChoices = .shared
    @Environment(\.ink) private var ink

    var body: some View {
        let open = choices.isShown(messageID)
        VStack(alignment: .leading, spacing: Space.s) {
            TextButton(title: open ? "Hide quoted text" : "··· Show quoted text", tone: .quiet,
                       help: open ? "Hide the quoted earlier mail" : "Show the earlier mail this reply quotes") {
                choices.toggle(messageID)
            }
            .accessibilityLabel(open ? "Hide quoted text" : "Show quoted text")
            if open, let quoted {
                Text(linked(quoted, accent: ink.accentText, underlined: ink.style.links == .underlinedInk))
                    .type(.body)
                    .lineSpacing(5)
                    .foregroundStyle(ink.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Space.m)
                    .overlay(alignment: .leading) { Rectangle().fill(ink.rule).frame(width: 2) }
            }
        }
    }
}
