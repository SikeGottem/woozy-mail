// A step's status as the Tasks screen names it, and the short words built from step titles: "After ..." lines, entry-stub words, the sidebar's "where it's at" and "doing" lines.
import Foundation

/// Where a step stands: what its mark shows.
public enum StepState: String, Hashable, Sendable {
    case done
    case doingNow
    case canStart
    case waiting

    /// The status word the screen shows.
    public var word: String {
        switch self {
        case .done: "Done"
        case .doingNow: "Doing now"
        case .canStart: "Can start"
        case .waiting: "Waiting"
        }
    }
}

/// Short words made from step titles, shared by the tree, the step card, the New project sheet and the projects column.
public enum StepWords {
    /// Verbs a step title may start with, and their -ing form for "where it's at".
    static let verbs: [String: String] = [
        "add": "Adding", "approve": "Approving", "assemble": "Assembling", "book": "Booking", "build": "Building", "buy": "Buying", "calibrate": "Calibrating",
        "call": "Calling", "check": "Checking", "choose": "Choosing", "clean": "Cleaning", "code": "Coding", "cook": "Cooking",
        "create": "Creating", "decide": "Deciding", "design": "Designing", "draft": "Drafting", "draw": "Drawing", "edit": "Editing",
        "email": "Emailing", "film": "Filming", "finalise": "Finalising", "finalize": "Finalizing", "finish": "Finishing", "fix": "Fixing",
        "get": "Getting", "implement": "Implementing", "install": "Installing", "make": "Making", "measure": "Measuring", "mount": "Mounting",
        "order": "Ordering", "organise": "Organising", "organize": "Organizing", "paint": "Painting", "pick": "Picking", "plan": "Planning",
        "polish": "Polishing", "prepare": "Preparing", "print": "Printing", "read": "Reading", "record": "Recording", "refine": "Refining",
        "renew": "Renewing", "reply": "Replying", "research": "Researching", "return": "Returning", "review": "Reviewing",
        "send": "Sending", "set": "Setting", "ship": "Shipping", "shoot": "Shooting", "sketch": "Sketching", "sort": "Sorting",
        "study": "Studying", "submit": "Submitting", "test": "Testing", "update": "Updating", "wire": "Wiring", "write": "Writing",
    ]
    /// Words that may follow a dropped verb and still read well after "After": "Design the gripper" → "the gripper".
    static let determiners: Set<String> = ["the", "my", "our", "your", "his", "her", "their"]
    /// Words a short title is cut before, once it has at least two words: "the servo driver to the Pi" → "the servo driver",
    /// "installing LeRobot and calibrating" → "installing LeRobot", "recording demos of one task" → "recording demos".
    static let prepositions: Set<String> = [
        "to", "for", "with", "from", "into", "onto", "on", "in", "at", "by", "about", "before", "after", "via", "so", "until", "using",
        "and", "or", "of", "then",
    ]
    /// The sidebar's "doing" words cut only at a true preposition, so they read as before.
    static let doingCuts: Set<String> = prepositions.subtracting(["and", "or", "of", "then"])
    /// Ordinary words that start titles and are never names, so they may be lowercased mid-sentence.
    static let commonStarts: Set<String> = ["first", "second", "third", "final", "last", "next", "new", "another", "one", "some", "all"]
    static let maxShortWords = 5
    /// A step's title shortened to sit after "After": only its first clause (up to a bracket, comma, colon, semicolon or dash);
    /// a leading verb is dropped when "the" (or "my", "our"...) follows, or a number ("Order 6 servos" → "the servos"); otherwise
    /// it becomes its -ing form. The rest is cut at its first preposition or "and" and kept to five words. Never an ellipsis.
    /// Names and acronyms keep their case.
    ///
    ///     "Design the gripper" → "the gripper"
    ///     "Wire the servo driver to the Pi" → "the servo driver"
    ///     "Order 6 follower servos (12V 30 kg)" → "the follower servos"
    ///     "Buy power supplies, cables and clamps" → "buying power supplies"
    ///     "Install LeRobot and calibrate the follower" → "installing LeRobot"
    ///     "Teleoperate: follower copies the leader" → "teleoperating"
    ///     "Calibrate each servo's range" → "calibrating each servo's range"
    ///     "First reach test" → "first reach test"
    public static func shortTitle(_ title: String) -> String {
        // The first clause only.
        var clause = title
        var endsAtColon = false
        let marks = ["(", ",", ":", ";", " - ", " – ", " — "]
        if let first = marks.compactMap({ mark in title.range(of: mark).map { (mark, $0) } }).min(by: { $0.1.lowerBound < $1.1.lowerBound }),
           first.1.lowerBound > title.startIndex {
            clause = String(title[..<first.1.lowerBound])
            endsAtColon = first.0 == ":"
        }
        var words = clause.split(whereSeparator: \.isWhitespace).map(String.init)
        while let last = words.last, let ch = last.last, ".!?,;:".contains(ch) {
            let trimmed = String(last.dropLast())
            if trimmed.isEmpty { words.removeLast() } else { words[words.count - 1] = trimmed }
        }
        guard let first = words.first else { return "" }
        let verb = verbs[first.lowercased()]
        if words.count >= 3, verb != nil, words[1].allSatisfy(\.isNumber) {
            // "Order 6 follower servos" → "the follower servos".
            words.removeFirst(2)
            words.insert("the", at: 0)
        } else if words.count >= 3, verb != nil, determiners.contains(words[1].lowercased()) {
            words.removeFirst()
            words[0] = words[0].lowercased()
        } else if let ing = verb, isPlainWord(first) {
            // A verb that stays reads as what is being done: "After calibrating each servo's range".
            words[0] = ing.lowercased()
        } else if words.count == 1, endsAtColon, isPlainWord(first) {
            // "Teleoperate: ..." names what is done: "teleoperating".
            words[0] = ingForm(first.lowercased())
        } else if isPlainWord(first), commonStarts.contains(first.lowercased()) {
            words[0] = first.lowercased()
        }
        return cut(words)
    }

    /// "teleoperate" → "teleoperating", "test" → "testing".
    static func ingForm(_ word: String) -> String {
        if word.hasSuffix("ing") { return word }
        if word.hasSuffix("e"), !word.hasSuffix("ee"), word.count > 2 { return String(word.dropLast()) + "ing" }
        return word + "ing"
    }

    /// What a waiting step waits on: "After the calibration", "After calibration and the kinematics" (two are always both
    /// named, never "and 1 more"), "After the calibration and 2 more" for three or more.
    public static func afterText(_ shorts: [String]) -> String {
        let parts = shorts.filter { !$0.isEmpty }
        switch parts.count {
        case 0: return "After"
        case 1: return "After \(parts[0])"
        case 2: return "After \(parts[0]) and \(parts[1])"
        default: return "After \(parts[0]) and \(parts.count - 1) more"
        }
    }

    /// The words of an entry stub: "After the signage proof · Fernhill rebrand", or without the project when it is in none.
    public static func stubText(title: String, projectName: String?) -> String {
        let after = afterText([shortTitle(title)])
        guard let name = projectName?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return after }
        return "\(after) · \(name)"
    }

    /// What a step in progress is, as a sidebar would say it: "Wire the servo driver to the Pi" → "Wiring the servo driver".
    public static func doingText(_ title: String) -> String {
        var words = title.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return "" }
        if let ing = verbs[first.lowercased()], isPlainWord(first) || first == first.lowercased() {
            words[0] = ing
            // Cut at a preposition only after the object, never straight after the verb ("Reply to Juno" stays whole).
            if words.count > 2, let p = words.indices.dropFirst(2).first(where: { doingCuts.contains(words[$0].lowercased()) }) {
                words = Array(words[..<p])
            }
            return capped(words, ellipsis: true)
        }
        return capped(words, ellipsis: true)
    }

    /// "Where it's at" for a project row, from the sidebar summary alone.
    ///
    ///     now + 2 can start → "Wiring the servo driver, 2 more can start"
    ///     nothing in progress → "2 steps can start"
    public static func whereItsAt(_ p: ProjectSummary) -> String {
        switch p.status {
        case .onHold: return "On hold"
        case .archived: return "Archived"
        case .done: return "Done"
        case .active: break
        }
        if p.openCount == 0 { return p.doneCount > 0 ? "All done" : "No steps yet" }
        return whereItsAt(nowTitle: p.nowTitle, canStart: p.canStartCount, waitingOn: nil)
    }

    /// "Where it's at" for a narrow row: only what is in progress ("Printing the follower arm parts"), or the full words when
    /// nothing is.
    public static func whereItsAtShort(_ p: ProjectSummary) -> String {
        guard p.status == .active, p.openCount > 0, let now = p.nowTitle, !now.trimmingCharacters(in: .whitespaces).isEmpty else {
            return whereItsAt(p)
        }
        return doingText(now)
    }

    public static func whereItsAt(nowTitle: String?, canStart: Int, waitingOn: String?) -> String {
        if let now = nowTitle, !now.trimmingCharacters(in: .whitespaces).isEmpty {
            return canStart > 0 ? "\(doingText(now)), \(canStart) more can start" : doingText(now)
        }
        if canStart > 0 { return canStart == 1 ? "1 step can start" : "\(canStart) steps can start" }
        if let w = waitingOn { return "Waiting on \(w)" }
        return "Everything is waiting"
    }

    /// Capitalised or lowercase letters only, so not a name like "iPhone" or an acronym like "TPX2041".
    static func isPlainWord(_ w: String) -> Bool {
        guard let f = w.first, f.isLetter else { return false }
        return w.dropFirst().allSatisfy { $0.isLowercase || $0 == "'" || $0 == "-" }
    }

    static func cut(_ words: [String]) -> String {
        var w = words
        if w.count > 2, let p = w.indices.dropFirst(2).first(where: { prepositions.contains(w[$0].lowercased()) }) { w = Array(w[..<p]) }
        return capped(w)
    }

    /// At most five words, never ending on a small word. Only the sidebar's "doing" words mark the cut with an ellipsis.
    static func capped(_ words: [String], ellipsis: Bool = false) -> String {
        guard words.count > maxShortWords else { return words.joined(separator: " ") }
        var kept = Array(words.prefix(maxShortWords))
        while kept.count > 1, let last = kept.last, ["and", "or", "&", "the", "a", "an", "of", "to", "for", "with"].contains(last.lowercased()) {
            kept.removeLast()
        }
        return kept.joined(separator: " ") + (ellipsis ? "…" : "")
    }
}
