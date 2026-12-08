// Typo tolerance: reads a misspelt date or repeat word as the keyword he meant, and spots near-duplicate task titles (docs/TODO-PANEL.md, Typing and Near-duplicate titles).
import Foundation

/// Edit distance where swapping two neighbouring letters counts as one edit (optimal string alignment).
func editDistance(_ a: String, _ b: String) -> Int {
    let x = Array(a), y = Array(b)
    if x.isEmpty { return y.count }
    if y.isEmpty { return x.count }
    var table = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
    for i in 0...x.count { table[i][0] = i }
    for j in 0...y.count { table[0][j] = j }
    for i in 1...x.count {
        for j in 1...y.count {
            let cost = x[i - 1] == y[j - 1] ? 0 : 1
            var best = min(table[i - 1][j] + 1, table[i][j - 1] + 1, table[i - 1][j - 1] + cost)
            if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { best = min(best, table[i - 2][j - 2] + 1) }
            table[i][j] = best
        }
    }
    return table[x.count][y.count]
}

enum Keywords {
    /// Words already understood exactly. Nothing here is ever corrected to something else.
    static let exact: Set<String> = [
        "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
        "sun", "mon", "tue", "tues", "wed", "weds", "thu", "thur", "thurs", "fri", "sat",
        "sundays", "mondays", "tuesdays", "wednesdays", "thursdays", "fridays", "saturdays",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
        "today", "tonight", "tonite", "tomorrow", "tmrw", "tmr", "tmoz", "tomoz", "2moro", "2morrow",
        "every", "each", "daily", "everyday", "nightly", "weekly", "fortnightly", "biweekly", "monthly", "yearly", "annually",
        "fortnight", "weekday", "weekdays", "workday", "workdays", "other", "starting", "start", "starts", "from", "beginning",
        "day", "days", "week", "weeks", "month", "months", "year", "years", "morning", "night", "evening", "afternoon",
    ]

    /// Real words that sit one letter away from a keyword. Never corrected.
    static let protected: Set<String> = [
        "ever", "very", "even", "eve", "event", "money", "mosaic", "sundae", "sunny", "monkey", "mild", "wedding", "mayo", "juny",
        "match", "much", "marsh", "nearly", "early", "dearly", "yearn", "yearns", "dairy", "dally", "weakly", "weak", "seek", "week's",
        "everybody", "everyone", "others", "otter", "mother", "bother", "annual", "starring", "staring", "startling", "tonnage",
        "monday's", "today's", "tomorrow's", "fridge", "frida", "sundry", "mundane", "thirsty", "satur", "decent", "decimal",
        "jury", "jules", "julie", "aprils", "augusta", "octane", "novel", "novelty", "nightly's", "weekend", "weekends", "sunset",
        "mortar", "mortal", "tuned", "friend", "friends", "frying", "eery", "daisy", "dial", "dials",
        "actually", "soundly", "sundial", "sunray", "toddy", "tody", "toda", "tokay", "doily", "dandily", "dearth", "emery", "evert",
        "foresight", "forthright", "foreday", "footlight", "forenight", "deceiver", "decenter", "nonmember", "augustly", "saturnal",
    ]

    /// Corrections only ever land on one of these: long enough that a near miss is almost always a typo.
    static let fuzzyTargets: [String] = [
        "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
        "sundays", "mondays", "tuesdays", "wednesdays", "thursdays", "fridays", "saturdays",
        "january", "february", "august", "september", "october", "november", "december",
        "today", "tonight", "tomorrow", "every", "everyday", "daily", "weekly", "fortnightly", "fortnight", "monthly", "yearly",
        "annually", "weekday", "weekdays",
    ]

    /// The keyword a word was meant to be, or the word itself. Only a single clear nearest match counts.
    static func normalize(_ word: String) -> String {
        guard word.count >= 4, !exact.contains(word), !protected.contains(word), word.allSatisfy(\.isLetter) else { return word }
        let allowed = word.count >= 7 ? 2 : 1
        var best: (word: String, distance: Int)?
        var tied = false
        // A slip rarely hits the first letter, and allowing it would turn "actually" into annually.
        for target in fuzzyTargets where abs(target.count - word.count) <= allowed && target.first == word.first {
            let distance = editDistance(word, target)
            guard distance <= allowed, target.count >= 5 || distance == 0 else { continue }
            // "mondys" is close to both monday and mondays; those mean the same day, so it isn't a real tie.
            if let current = best {
                if distance < current.distance {
                    best = (target, distance)
                    tied = false
                } else if distance == current.distance, stem(current.word) != stem(target) {
                    // Same distance: the one sharing more letters in order wins ("wensday" is wednesday, not weekday).
                    let (mine, theirs) = (commonRun(word, target), commonRun(word, current.word))
                    if mine > theirs { best = (target, distance); tied = false } else if mine == theirs { tied = true }
                }
            } else {
                best = (target, distance)
            }
        }
        guard let best, !tied else { return word }
        // A short word two edits out is too loose: "tonght" is fine, "hottest" isn't today.
        if best.distance == 2, word.count < 7 { return word }
        return best.word
    }

    private static func stem(_ word: String) -> String { word.hasSuffix("s") ? String(word.dropLast()) : word }

    /// Longest common subsequence length.
    private static func commonRun(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var row = Array(repeating: 0, count: y.count + 1)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            var previous = 0
            for j in 1...max(y.count, 1) where !y.isEmpty {
                let saved = row[j]
                row[j] = x[i - 1] == y[j - 1] ? previous + 1 : max(row[j], row[j - 1])
                previous = saved
            }
        }
        return row[y.count]
    }
}

// MARK: - Near-duplicate titles

/// Lowercase, punctuation dropped, whitespace collapsed.
public func normalizedTitle(_ title: String) -> String {
    let kept = title.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
    return String(kept).split(separator: " ").joined(separator: " ")
}

/// The same task typed twice, allowing one slip of the keyboard per long word. Numbers must match exactly.
public func titlesAreNearDuplicates(_ a: String, _ b: String) -> Bool {
    let x = normalizedTitle(a), y = normalizedTitle(b)
    if x == y { return !x.isEmpty }
    guard x.count >= 10, y.count >= 10 else { return false }
    let left = x.split(separator: " ").map(String.init), right = y.split(separator: " ").map(String.init)
    guard left.count == right.count else { return false }
    for (p, q) in zip(left, right) where p != q {
        if p.contains(where: \.isNumber) || q.contains(where: \.isNumber) { return false }
        guard p.count >= 5, q.count >= 5, editDistance(p, q) <= 1 else { return false }
    }
    return true
}
