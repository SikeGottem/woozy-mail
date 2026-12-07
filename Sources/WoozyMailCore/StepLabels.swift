// The rules for the short names a person gives the Tasks tree's nodes: how a typed label is cleaned, and which label a stage shows when its steps carry several.
import Foundation

/// A label is a short one-line name for a node on the flow ("Visuals", "Frontend"). It lives with the steps (a stage's label is
/// written on each of its steps), outside the task database. These are the pure rules; the file is `StepLabelStore`.
public enum StepLabels {
    /// The most characters a label keeps.
    public static let limit = 40

    /// What a typed label is kept as: one line, spaces collapsed, cut at `limit`. Nil when nothing is left, which is no label.
    public static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let words = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        let cut = words.count > limit ? String(words.prefix(limit)).trimmingCharacters(in: .whitespaces) : words
        return cut.isEmpty ? nil : cut
    }

    /// The label a stage shows: the one most of its steps carry. On a tie, the one carried by the lowest step id. Steps with no
    /// label do not vote. Nil when none carries one.
    public static func stageLabel(members: [Int], labels: [Int: String]) -> String? {
        var votes: [String: (count: Int, lowest: Int)] = [:]
        for id in members {
            guard let label = labels[id] else { continue }
            let seen = votes[label]
            votes[label] = (count: (seen?.count ?? 0) + 1, lowest: min(seen?.lowest ?? id, id))
        }
        return votes.max { a, b in
            a.value.count != b.value.count ? a.value.count < b.value.count : a.value.lowest > b.value.lowest
        }?.key
    }

    /// The steps of a stage that should take on its label: those with none, when the stage shows one. A step added to a labelled
    /// stage gets the label the next time the stage is loaded. Steps not yet saved (ids at or under 0) are left out.
    public static func adoptions(members: [Int], labels: [Int: String]) -> [Int: String] {
        guard let label = stageLabel(members: members, labels: labels) else { return [:] }
        return Dictionary(uniqueKeysWithValues: members.filter { $0 > 0 && labels[$0] == nil }.map { ($0, label) })
    }
}
