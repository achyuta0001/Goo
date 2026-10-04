import Foundation

/// Accumulates streamed model text and releases it in speakable units, so the
/// synthesizer can start on the first sentence while the rest is still arriving.
public struct SentenceBuffer {
    /// Text held back because it does not yet end on a sentence boundary.
    private var pending = ""

    /// Once the pending text passes this length with no boundary in sight, it is
    /// flushed at the last word break rather than making the listener wait.
    private let softLimit: Int

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc",
        "e.g", "i.e", "fig", "no", "approx", "inc", "ltd", "co",
    ]

    public init(softLimit: Int = 220) {
        self.softLimit = softLimit
    }

    /// Appends a streamed chunk and returns any utterances that are ready to speak.
    public mutating func append(_ chunk: String) -> [String] {
        pending += chunk
        var out: [String] = []
        while let unit = takeNextUnit() {
            out.append(unit)
        }
        return out
    }

    /// Releases whatever is left, for use when the response is complete.
    public mutating func flush() -> String? {
        let rest = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        pending = ""
        return rest.isEmpty ? nil : rest
    }

    private mutating func takeNextUnit() -> String? {
        if let idx = boundaryIndex() {
            let unit = String(pending[..<idx])
            pending = String(pending[idx...])
            let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return takeNextUnit() }
            return trimmed
        }
        if pending.count > softLimit, let idx = lastWordBreak() {
            let unit = String(pending[..<idx])
            pending = String(pending[idx...])
            let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    /// Index just past a terminator that genuinely ends a sentence.
    private func boundaryIndex() -> String.Index? {
        var i = pending.startIndex
        while i < pending.endIndex {
            let ch = pending[i]
            let next = pending.index(after: i)

            if ch == "\n" {
                return next
            }
            if ch == "!" || ch == "?" || ch == "." || ch == "\u{2026}" {
                // A terminator only counts once whitespace has arrived after it,
                // which proves the sentence is over and not mid-token.
                guard next < pending.endIndex, pending[next].isWhitespace else {
                    i = next
                    continue
                }
                if ch == "." && !isRealPeriod(at: i) {
                    i = next
                    continue
                }
                return next
            }
            i = next
        }
        return nil
    }

    /// Rejects the periods inside decimals and common abbreviations.
    private func isRealPeriod(at idx: String.Index) -> Bool {
        let after = pending.index(after: idx)
        if idx > pending.startIndex {
            let before = pending[pending.index(before: idx)]
            if before.isNumber, after < pending.endIndex {
                // "3. " ends a numbered item; "3.5" does not.
                let rest = pending[after...].drop { $0.isWhitespace }
                if let first = rest.first, first.isNumber { return false }
            }
        }
        let head = pending[..<idx]
        let word = head.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
        let normalized = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "([\"'"))
        if Self.abbreviations.contains(normalized) { return false }
        // A lone initial such as the "J." in "J. Smith".
        if normalized.count == 1, normalized.first?.isLetter == true { return false }
        return true
    }

    private func lastWordBreak() -> String.Index? {
        guard let range = pending.range(of: " ", options: .backwards) else { return nil }
        return range.upperBound
    }
}
