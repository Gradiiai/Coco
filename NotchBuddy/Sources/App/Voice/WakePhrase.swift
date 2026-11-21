import Foundation

// MARK: - WakePhrase
// Pure functions — no Speech or AVFoundation dependencies.
// Compiled into both the app and standalone test scripts.

enum WakePhrase {

    // MARK: - Public API

    struct SplitResult {
        let matched: Bool
        /// Words after the LAST wake phrase occurrence, extracted from the **original** transcript
        /// (original casing, apostrophes, hyphens, accents preserved).
        /// Leading punctuation on the first word is stripped.
        let command: String
    }

    /// Scans `raw` for a wake phrase at a word boundary (anywhere in the transcript,
    /// not just the start). Returns the text following the **last** occurrence as the command,
    /// preserving the original casing and punctuation of the command portion.
    ///
    /// Accepted patterns (case-insensitive, after phonetic normalisation):
    /// - "ok coucou" and variants: "okay coucou", "ok cuckoo", "ok kuku", "ok cou cou" …
    /// - "hey coucou"
    ///
    /// Word-boundary search means "euh ok coucou add" matches and returns "add".
    /// Standalone "coucou" never matches (no preceding "ok"/"hey").
    ///
    /// `name` is the wake name set in Settings → Voice ("AEGIS" wakes on "hey aegis").
    static func split(_ raw: String, name: String = defaultName) -> SplitResult {
        // Split original into whitespace-separated tokens (punctuation stays attached to words)
        let originalWords = raw.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        guard !originalWords.isEmpty else { return SplitResult(matched: false, command: "") }

        let key = nameKey(name)
        let isCoucou = key == nameKey(defaultName)

        // Normalise each word independently for wake-phrase matching only
        let normWords = originalWords.map { normWord($0, coucouAliases: isCoucou) }

        // "ok"/"hey" followed by the name, which the STT may split into up to 3 tokens
        // ("ok cou cou", "hey ae gis").
        var lastMatchEnd: Int? = nil   // word index immediately after the matched pattern
        var i = 0
        while i < normWords.count - 1 {
            guard prefixes.contains(normWords[i]) else { i += 1; continue }
            var joined = ""
            var matchedEnd: Int? = nil
            for j in (i + 1) ..< min(normWords.count, i + 4) {
                joined += normWords[j]
                if nameMatches(joined, key: key, fuzzy: !isCoucou) { matchedEnd = j + 1; break }
            }
            if let end = matchedEnd {
                lastMatchEnd = end
                i = end
            } else {
                i += 1
            }
        }

        guard let end = lastMatchEnd else { return SplitResult(matched: false, command: "") }

        let tail = Array(originalWords[end...])
        guard !tail.isEmpty else { return SplitResult(matched: true, command: "") }

        // Strip leading punctuation from the first command word
        var first = tail[0]
        while let c = first.first, !c.isLetter && !c.isNumber { first = String(first.dropFirst()) }

        let parts = ([first] + Array(tail.dropFirst())).filter { !$0.isEmpty }
        return SplitResult(matched: true, command: parts.joined(separator: " "))
    }

    /// Normalise a string for cancel-phrase comparison: lowercase + strip punctuation.
    static func normalise(_ s: String) -> String {
        s.lowercased()
         .components(separatedBy: .punctuationCharacters)
         .joined()
         .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Private

    /// The wake name Coucou ships with.
    static let defaultName = "Coucou"

    /// The name as matched: lowercase, accents, spaces and punctuation removed ("AEGIS" → "aegis").
    static func nameKey(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let key = String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return key.isEmpty ? "coucou" : key
    }

    private static let prefixes: Set<String> = ["ok", "hey"]

    /// A custom name of 5+ letters also accepts one letter off ("egis", "aegus"):
    /// the "ok"/"hey" in front already keeps false wakes rare.
    private static func nameMatches(_ heard: String, key: String, fuzzy: Bool) -> Bool {
        if heard == key { return true }
        guard fuzzy, key.count >= 5, abs(heard.count - key.count) <= 1 else { return false }
        return editDistance(heard, key) <= 1
    }

    private static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var prev = Array(0 ... b.count)
        for (i, ca) in a.enumerated() {
            var cur = [i + 1]
            for (j, cb) in b.enumerated() {
                cur.append(min(prev[j + 1] + 1, cur[j] + 1, prev[j] + (ca == cb ? 0 : 1)))
            }
            prev = cur
        }
        return prev[b.count]
    }

    /// Normalise a single word token for wake-phrase matching.
    private static func normWord(_ w: String, coucouAliases: Bool) -> String {
        var t = normalise(w)
            .folding(options: [.diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "okay", with: "ok")
        if coucouAliases {
            t = t
                .replacingOccurrences(of: "cuckoo", with: "coucou")
                .replacingOccurrences(of: "kuku",   with: "coucou")
                .replacingOccurrences(of: "kucou",  with: "coucou")
        }
        return t
    }
}
