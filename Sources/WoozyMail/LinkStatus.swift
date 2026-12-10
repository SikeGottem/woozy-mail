// What the reading pane shows about links: the quiet line with where a hovered link really goes, and the card that asks before opening a link whose words name another site.
import AppKit
import SwiftUI

@MainActor @Observable
final class LinkStatus {
    static let shared = LinkStatus()

    /// Where the link under the pointer goes, shortened ("example.com/sale"). Nil when the pointer is on no link.
    var hover: String?
    /// A click that is waiting for an answer.
    var pending: LinkWarning?

    /// How a link is opened. Tests swap it so nothing leaves the process.
    nonisolated(unsafe) static var opener: (URL) -> Void = { NSWorkspace.shared.open($0) }

    func hovering(_ url: URL?) { hover = url.map { LinkSafety.hoverLine(for: $0) } }

    /// A click on `url` with these visible words: opens at once, or waits for Open anyway.
    func clicked(_ url: URL, shown: String?) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return }
        if let warning = LinkSafety.warning(shown: shown, url: url) { pending = warning } else { Self.opener(url) }
    }

    func openAnyway() {
        guard let url = pending?.url else { return }
        pending = nil
        Self.opener(url)
    }

    func cancel() { pending = nil }

    /// Another email is open, or none: nothing about the last one's links stays.
    func reset() { hover = nil; pending = nil }
}

/// The browser-style status line at the bottom of the email pane.
struct LinkStatusLine: View {
    var status: LinkStatus = .shared
    @Environment(\.ink) private var ink

    var body: some View {
        if let line = status.hover {
            Text(line)
                .type(.note)
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.xs)
                .background(ink.surface.opacity(0.94), in: RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).strokeBorder(ink.rule, lineWidth: ink.hairline))
                .padding(Space.s)
                .allowsHitTesting(false)
                .accessibilityLabel("Link goes to \(line)")
        }
    }
}

/// "This link goes to X, not Y." with Open anyway and Cancel, over the email.
struct LinkWarningCard: View {
    var status: LinkStatus = .shared
    @Environment(\.ink) private var ink

    var body: some View {
        if let warning = status.pending {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Check this link first").type(.body, .semibold).foregroundStyle(ink.primary)
                Text(warning.sentence).type(.body).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                Text(LinkSafety.hoverLine(for: warning.url, limit: 90)).type(.note).foregroundStyle(ink.secondary).lineLimit(2)
                HStack(spacing: Space.m) {
                    TextButton(title: "Open anyway", tone: .destructive) { status.openAnyway() }
                    MailButton(title: "Cancel", size: .compact) { status.cancel() }
                }
            }
            .padding(Space.l)
            .frame(width: 360, alignment: .leading)
            .elevation(.floating, radius: ink.radius.box)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Check this link first. \(warning.sentence)")
            .onExitCommand { status.cancel() }
        }
    }
}
