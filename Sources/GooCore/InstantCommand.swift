import Foundation

// The grammar here is adapted from Freefall's `src/freefall/instant.py`
// (https://github.com/walidboulanouar/freefall), MIT licence,
// Copyright (c) 2026 Freefall contributors. The notice is in
// THIRD_PARTY_NOTICES.md. The phrasing, the browser-only rule and the
// fifteen-second repeat window are theirs; the shape is Goo's: words in,
// a decision out, and nothing here touches the screen.

/// A simple spoken command Goo can do itself, without asking the model.
///
/// "Scroll down", "next tab", "zoom in", "open Safari". Each one is a key
/// chord, a scroll or an app launch, and the model has nothing to add to any
/// of them except a second of latency and a picture's worth of tokens. Sent to
/// Claude today they come back as an explanation of how to scroll, which is
/// Goo answering a question nobody asked.
///
/// The grammar is deliberately narrow, and matched against the whole of what
/// was said. Anything that only looks like one of these — "open the export
/// dialog", "scroll down to the comments and tell me what they say" — returns
/// nil and goes to the model as it always did. A miss costs a round trip; a
/// false match does something to somebody's machine that they did not ask
/// for, and the two do not deserve the same benefit of the doubt.
public enum InstantCommand: Equatable, Sendable {
    /// Scroll the view under the pointer.
    case scroll(ScrollAmount)
    /// "Again" or "a little more" just after an instant scroll: the same
    /// distance, or a share of it, already worked out. Points, down positive.
    case repeatScroll(points: Int)
    /// A navigation shortcut: next tab, zoom, and the browser's find, back,
    /// forward, reload and new tab. Moves the view, never the content.
    case shortcut(KeyChord, name: String)
    /// A key chord the user spelled out, or undo. This acts on what is in
    /// front of them, so it waits on "Let Goo click when I ask".
    case press(KeyChord)
    /// Open or bring forward an app, by the name the user said. Lowercased;
    /// whether such an app exists is the caller's to find out, and a name
    /// that matches nothing goes to the model after all.
    case open(app: String)

    /// Whether this needs the user's permission to act on the screen, which
    /// is `Settings.mayPress`. Scrolling and switching tabs show the user
    /// something; pressing Return or ⌘Z changes something.
    public var actsOnContent: Bool {
        if case .press = self { return true }
        return false
    }

    /// One line for the transcript, so a turn Goo answered by itself still
    /// says what it did.
    public var summary: String {
        switch self {
        case .scroll(let amount): return "scrolled \(amount.summary)"
        case .repeatScroll(let points):
            return "scrolled \(points >= 0 ? "down" : "up") \(abs(points)) points again"
        case .shortcut(let chord, let name): return "\(name) (\(chord.symbols))"
        case .press(let chord): return "pressed \(chord.symbols)"
        case .open(let app): return "opened \(app)"
        }
    }
}

/// How far to scroll. Down is positive throughout, the way a page is read.
public enum ScrollAmount: Equatable, Sendable {
    /// Wheel notches. "Scroll down" is three.
    case notches(Int)
    /// Pages of the view: "scroll down a page", "page up", "half a page".
    case pages(Double)

    /// Points for one notch.
    ///
    /// A hundred rather than Freefall's 120 picture pixels, because these
    /// are screen points and Goo's picture is about 0.8 of them. Three notches
    /// is a third of a laptop window: enough to see that it moved and not so
    /// much that the line you were reading is gone.
    public static let notchPoints = 100
    /// A page leaves this much of the last one in view, so the eye has
    /// somewhere to land. Freefall's number.
    public static let pageFraction = 0.85

    /// Signed points, for a view `viewportHeight` points tall.
    public func points(viewportHeight: Double) -> Int {
        switch self {
        case .notches(let n):
            return n * Self.notchPoints
        case .pages(let p):
            let height = viewportHeight > 0 ? viewportHeight : 800
            let size = max(Double(Self.notchPoints), (abs(p) * height * Self.pageFraction).rounded())
            return Int(p < 0 ? -size : size)
        }
    }

    var summary: String {
        switch self {
        case .notches(let n):
            return "\(n >= 0 ? "down" : "up") \(abs(n)) notch\(abs(n) == 1 ? "" : "es")"
        case .pages(let p):
            let size = abs(p) == 0.5 ? "half a page" : "\(abs(p).formatted()) page\(abs(p) == 1 ? "" : "s")"
            return "\(p >= 0 ? "down" : "up") \(size)"
        }
    }
}

/// The last instant scroll, which "again" and "a little more" refer back to.
public struct InstantScroll: Equatable, Sendable {
    public let at: Date
    /// Signed points, down positive.
    public let points: Int

    public init(at: Date, points: Int) {
        self.at = at
        self.points = points
    }
}

extension InstantCommand {
    /// How long "again" keeps meaning "scroll again". Freefall's number. Past
    /// it, "again" is "say that again", which is what it meant before.
    public static let repeatWindow: TimeInterval = 15

    /// The most notches or pages one sentence can ask for. "Scroll down
    /// ninety" is a mishearing, not a plan.
    static let maxNotches = 30
    static let maxPages = 10

    /// What `transcript` asks Goo to do, or nil to send it to the model.
    ///
    /// - Parameters:
    ///   - frontmostApp: the app in front, by its display name. The browser
    ///     shortcuts match only in a browser: ⌘R is Reply in Mail and Run in
    ///     Xcode, ⌘[ outdents code, ⌘T opens Fonts in Mail.
    ///   - lastScroll: the last instant scroll, if one ran. "Again" and "a
    ///     little more" match only within `repeatWindow` of it.
    public static func match(
        _ transcript: String, frontmostApp: String?,
        lastScroll: InstantScroll? = nil, now: Date = Date()
    ) -> InstantCommand? {
        let words = Self.words(transcript)
        guard !words.isEmpty, words.count <= 8 else { return nil }
        let phrase = words.joined(separator: " ")
        var recent: InstantScroll?
        if let lastScroll, lastScroll.points != 0,
           (0...repeatWindow).contains(now.timeIntervalSince(lastScroll.at)) {
            recent = lastScroll
        }

        if let recent, let scale = repeatScale[phrase] {
            return .repeatScroll(points: scaled(recent.points, by: scale))
        }
        if anotherPage.contains(phrase) {
            // A page the way the last scroll went, or down. Not the last
            // distance: "another page" after "scroll down" wants a page.
            return .scroll(.pages((recent?.points ?? 1) < 0 ? -1 : 1))
        }
        if let amount = scroll(words) { return .scroll(amount) }
        if words.count == 2, words[0] == "page", let sign = direction[words[1]] {
            return .scroll(.pages(Double(sign)))
        }
        if let tab = tab(words) { return tab }
        if words.count == 2, words[0] == "zoom" {
            if words[1] == "in" { return .shortcut(KeyChord([.command], "="), name: "zoom in") }
            if words[1] == "out" { return .shortcut(KeyChord([.command], "-"), name: "zoom out") }
        }
        if undoPhrases.contains(phrase) { return .press(KeyChord([.command], "z")) }
        if let hit = browserShortcuts.first(where: { $0.phrases.contains(phrase) }) {
            // Not anything else either: "open a new tab" must not become an
            // app called "a new tab" when the front app is not a browser.
            return isBrowser(frontmostApp) ? .shortcut(hit.chord, name: hit.name) : nil
        }
        if ["press", "hit"].contains(words[0]), words.count > 1 {
            return KeyChord.parse(Array(words.dropFirst())).map { .press($0) }
        }
        if let app = openName(words) { return .open(app: app) }
        return nil
    }

    // MARK: - The grammar

    /// What was said, as lowercase words without sentence punctuation or
    /// politeness. "Please scroll down." and "Hey Goo, scroll down" are both
    /// `["scroll", "down"]`.
    static func words(_ transcript: String) -> [String] {
        let cleaned = transcript.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
        guard !cleaned.contains("\n") else { return [] }
        let edge = CharacterSet(charactersIn: ".,!?;:\"\u{201C}\u{201D}")
        var words = cleaned.split(whereSeparator: \.isWhitespace)
            .map { String($0).trimmingCharacters(in: edge) }
            .filter { !$0.isEmpty }
        // Politeness at the front, then at the back. Only whole words, so a
        // name that starts with one survives.
        let openers: [[String]] = [
            ["please"], ["hey", "goo"], ["ok", "goo"], ["okay", "goo"], ["goo"],
            ["can", "you"], ["could", "you"], ["would", "you"], ["will", "you"],
        ]
        var trimmed = true
        while trimmed, words.count > 1 {
            trimmed = false
            for opener in openers where words.count > opener.count
                && Array(words.prefix(opener.count)) == opener {
                words.removeFirst(opener.count)
                trimmed = true
            }
        }
        let closers: [[String]] = [["please"], ["for", "me"], ["now"], ["thanks"], ["thank", "you"]]
        trimmed = true
        while trimmed, words.count > 1 {
            trimmed = false
            for closer in closers where words.count > closer.count
                && Array(words.suffix(closer.count)) == closer {
                words.removeLast(closer.count)
                trimmed = true
            }
        }
        return words
    }

    private static let direction: [String: Int] = ["down": 1, "up": -1]

    /// Spoken numbers, digits or words. The recogniser writes "3" as often as
    /// "three", and "a" is one page.
    static func number(_ word: String) -> Int? {
        if let n = Int(word) { return n }
        let named = [
            "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
            "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        ]
        return named[word]
    }

    /// "Scroll down", "scroll up 5", "scroll down a bit", "scroll down two
    /// pages", "go down half a page".
    static func scroll(_ words: [String]) -> ScrollAmount? {
        guard words.count >= 2, let sign = direction[words[1]] else { return nil }
        let verb = words[0]
        guard ["scroll", "go", "move"].contains(verb) else { return nil }
        var rest = Array(words.dropFirst(2))
        if rest.first == "by" { rest.removeFirst() }

        // Pages, for any of the three verbs. "Go down" alone is not a scroll —
        // it is just as likely a menu item — but "go down a page" is.
        if let last = rest.last, ["page", "pages", "screen", "screens", "screenful"].contains(last) {
            let size = rest.dropLast().filter { !["full", "whole", "entire"].contains($0) }
            if size.first == "half" || size == ["a", "half"] {
                guard size.count <= 3, size.allSatisfy({ ["half", "a", "of"].contains($0) })
                else { return nil }
                return .pages(0.5 * Double(sign))
            }
            guard size.count == 1, let n = number(size[0]), (1...maxPages).contains(n)
            else { return nil }
            return .pages(Double(sign * n))
        }

        guard verb == "scroll" else { return nil }
        let amount = rest.joined(separator: " ")
        switch amount {
        case "": return .notches(sign * 3)
        case "a bit", "a little", "a little bit", "a tiny bit", "a touch", "slightly", "a smidge":
            return .notches(sign)
        case "a lot", "lots", "a long way", "way":
            return .notches(sign * 8)
        case "more", "some more", "some":
            return .notches(sign * 3)
        default:
            break
        }
        // "scroll down 5", "scroll down five times", "scroll up by 3 lines"
        guard (1...2).contains(rest.count), let n = number(rest[0]), Int(rest[0]) != nil || rest[0].count > 2,
              (1...maxNotches).contains(n)
        else { return nil }
        if rest.count == 2, !["times", "notches", "steps", "lines", "clicks", "notch", "time"].contains(rest[1]) {
            return nil
        }
        return .notches(sign * n)
    }

    /// "Again" and "a little more", just after a scroll. Matched exactly, like
    /// every other phrase list in Goo: "again" in the middle of a sentence is
    /// part of a question.
    static let repeatScale: [String: Double] = {
        var scale: [String: Double] = [:]
        for phrase in [
            "again", "scroll again", "once more", "one more time", "keep going",
            "keep scrolling", "scroll more", "more", "same again", "do that again",
            "and again",
        ] { scale[phrase] = 1 }
        for phrase in [
            "a little more", "a bit more", "little more", "bit more", "a tiny bit more",
            "a little bit more", "just a little more", "just a bit more", "a touch more",
        ] { scale[phrase] = 0.5 }
        return scale
    }()

    /// The same distance again, or a share of it — never less than a line.
    static func scaled(_ points: Int, by scale: Double) -> Int {
        guard points != 0 else { return 0 }
        let size = max(40, Int((Double(abs(points)) * scale).rounded()))
        return points < 0 ? -size : size
    }

    static let anotherPage: Set<String> = [
        "another page", "one more page", "another full page", "another screen",
        "one more screen", "next screen",
    ]

    /// "Next tab", "go to the previous tab", "switch to the next tab".
    static func tab(_ words: [String]) -> InstantCommand? {
        var rest = words
        if rest.starts(with: ["go", "to"]) || rest.starts(with: ["switch", "to"]) {
            rest.removeFirst(2)
        }
        if rest.first == "the" { rest.removeFirst() }
        guard rest.count == 2, rest[1] == "tab" else { return nil }
        switch rest[0] {
        case "next": return .shortcut(KeyChord([.control], "tab"), name: "next tab")
        case "previous", "prev", "last":
            return .shortcut(KeyChord([.control, .shift], "tab"), name: "previous tab")
        default: return nil
        }
    }

    static let undoPhrases: Set<String> = ["undo", "undo that", "undo it", "undo this", "undo the last thing"]

    /// The browser's own shortcuts, by exact phrasing only. "Find Jev on this
    /// page" or "go back to the inbox" are longer than any of these, and go to
    /// the model.
    static let browserShortcuts: [(name: String, chord: KeyChord, phrases: Set<String>)] = [
        ("find on the page", KeyChord([.command], "f"), [
            "find", "find on this page", "find on the page", "find in this page", "find in page",
            "open find", "open the find bar", "open find bar", "show the find bar",
            "search this page", "search the page", "search on this page",
        ]),
        ("back", KeyChord([.command], "["), ["back", "go back", "go back a page"]),
        // Not a bare "forward": that is as likely an email.
        ("forward", KeyChord([.command], "]"), ["go forward", "go forward a page"]),
        ("reload", KeyChord([.command], "r"), [
            "reload", "refresh", "reload the page", "reload this page",
            "refresh the page", "refresh this page",
        ]),
        ("new tab", KeyChord([.command], "t"), [
            "new tab", "a new tab", "open a new tab", "open new tab", "open another tab",
        ]),
    ]

    /// Browser names as macOS reports them, lowercased. From Freefall's list,
    /// trimmed to the Mac.
    static let browserNames: Set<String> = [
        "arc", "orion", "zen", "zen browser", "duckduckgo", "librewolf", "waterfox",
        "floorp", "vivaldi", "sigmaos", "dia", "comet", "thorium", "yandex", "whale",
        "naver whale", "chromium", "chrome",
    ]

    /// Families with channels and editions: "Google Chrome Canary", "Firefox
    /// Developer Edition", "Safari Technology Preview", "Microsoft Edge Beta".
    static let browserFamilies = [
        "google chrome", "chromium", "microsoft edge", "firefox", "mozilla firefox",
        "safari", "brave browser", "brave", "opera",
    ]

    /// Whether `app` is a web browser.
    public static func isBrowser(_ app: String?) -> Bool {
        guard let name = app?.lowercased().trimmingCharacters(in: .whitespaces), !name.isEmpty
        else { return false }
        if browserNames.contains(name) { return true }
        return browserFamilies.contains { name == $0 || name.hasPrefix($0 + " ") }
    }

    /// Words that make a phrase a task rather than an app's name: "open the
    /// settings and turn on dark mode", "open it in Preview".
    static let taskWords: Set<String> = [
        "and", "then", "in", "into", "on", "onto", "to", "with", "for", "from", "at",
        "about", "after", "before", "until", "so", "that", "which", "if", "up", "it",
        "this", "these", "those", "me", "of", "or", "but", "where", "how", "what",
    ]

    /// Things people open that are not apps, and which the model should hear
    /// about: "open settings" is this app's settings as often as it is System
    /// Settings, and "open the file" has no app in it at all.
    static let notApps: Set<String> = [
        "tab", "window", "settings", "preferences", "menu", "file", "folder", "link",
        "page", "document", "new window", "new tab", "panel", "sidebar", "inspector",
        "terminal tab", "dialog", "it", "them", "everything",
    ]

    /// "Open Safari", "launch Xcode", "switch to Mail".
    static func openName(_ words: [String]) -> String? {
        var rest: [String]
        if words.first == "open" || words.first == "launch" {
            rest = Array(words.dropFirst())
        } else if words.starts(with: ["switch", "to"]) {
            rest = Array(words.dropFirst(2))
        } else {
            return nil
        }
        if let last = rest.last, ["app", "application"].contains(last), rest.count > 1 {
            rest.removeLast()
        }
        guard (1...4).contains(rest.count) else { return nil }
        let articles: Set<String> = ["the", "a", "an", "my", "some", "this", "that", "new", "another", "your", "our"]
        guard !articles.contains(rest[0]), !rest.contains(where: taskWords.contains) else { return nil }
        let name = rest.joined(separator: " ")
        guard !notApps.contains(name) else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " .'&+-"))
        guard name.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return name
    }
}

/// Which installed app a spoken name means.
///
/// Spoken names are short and installed ones are not: "Chrome" is Google
/// Chrome, "Word" is Microsoft Word, "Code" is Visual Studio Code. A name is
/// matched whole, or as the last words of an app's name, and only when one
/// app answers to it. Two answers is a question, and goes to the model.
public enum AppNameMatch {
    public static func best(_ spoken: String, among installed: [String]) -> String? {
        let wanted = normalised(spoken)
        guard !wanted.isEmpty else { return nil }
        let names = Array(Set(installed))
        if let exact = names.first(where: { normalised($0) == wanted }) { return exact }
        let suffix = names.filter { normalised($0).hasSuffix(" " + wanted) }
        return suffix.count == 1 ? suffix[0] : nil
    }

    static func normalised(_ name: String) -> String {
        let kept = name.lowercased().unicodeScalars.map {
            CharacterSet.alphanumerics.contains($0) ? Character($0) : " "
        }
        return String(kept).split(separator: " ").joined(separator: " ")
    }
}
