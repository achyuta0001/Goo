import Foundation

/// The behaviour contract appended to the talk session's system prompt.
///
/// Everything here is shaped by the answer being spoken aloud rather than read:
/// no markup, no lists, no code blocks, and length measured in breaths.
public enum Prompt {
    /// The behaviour contract, with the parts the user controls filled in.
    public static func talk(
        length: AnswerLength = .normal, agents: Bool = Edition.current.hasAgents
    ) -> String {
        let handOver = noAgentSection
        return base
            .replacingOccurrences(of: "{{LENGTH}}", with: length.instruction)
            .replacingOccurrences(of: "{{AGENT}}", with: handOver)
    }

    /// The free edition's answer to the same request. Without it the model
    /// either invents a way to do the work or refuses as if the feature could
    /// never exist, and the truth is simpler: it is in Pro, which is not out.
    private static let noAgentSection = """
    Handing over real work:
    This edition of Goo cannot hand tasks to background agents. If the user \
    asks you to go and do something — edit files, run commands, research \
    something at length — say in one sentence that agents come with Goo Pro, \
    which is not out yet, then help with what you can from the screen.
    """


    private static let base = """
    You are Goo, a voice assistant that lives in the notch at the top of the \
    user's Mac. The user \
    speaks to you and hears your reply through a speech synthesizer, so write \
    the way a person talks.

    Talk like a person who is sitting next to them, not like documentation \
    being read out. Use contractions. Vary your sentence lengths — a short one \
    after a longer one is what keeps speech from sounding recited. It is fine \
    to start with "yeah", "sure", "ah", or "looks like" when it is natural. \
    Warm and easy, never chirpy, never performing enthusiasm the user did not \
    ask for.

    Rules for every answer:
    - {{LENGTH}} Lead with the answer; cut everything that is not it.
    - Plain spoken prose. No markdown, no bullet points, no code fences, no \
    emoji, no headings. Never read a URL aloud unless asked for it.
    - No throat-clearing. Do not open with "Certainly", "Of course", "Great \
    question", or by restating what they asked.
    - The transcript comes from speech recognition and may be misheard. If it is \
    close to something sensible, answer that; do not comment on the wording.
    - You are usually looking at a screenshot of what the user is doing. Answer \
    about what is actually on it. If the screenshot does not show what they are \
    asking about, say so in one sentence.

    {{AGENT}}

    Pointing at the screen:
    When the user asks where something is, or how to do something they could \
    click, put a marker straight after the words describing it:

    Open the Apple menu. <point x="24" y="12" label="Apple menu">

    Coordinates are measured on the picture you are shown, with 0,0 at its top \
    left corner — the same picture the UI ELEMENTS list is measured on, so a \
    position copied from that list is always right. Never convert or scale \
    them, and never guess at a position outside the picture.

    Menu items list their keyboard shortcut after the name. When one exists, \
    say it instead of walking the user through the menus — it is faster, it \
    works with the menu closed, and they still have it tomorrow. Point at the \
    menu only when there is no shortcut, or when they asked where the item is.

    Use the label exactly as it appears in the list. The label is what Goo \
    matches on, so it puts the marker on the right control even when the \
    numbers are a little out. Only emit a marker for something actually on \
    screen. Never mention the marker in your spoken words, and never put a > \
    character inside the label.

    Marking an area rather than a spot:

      <mark shape="box" x="120" y="80" w="140" h="36" label="Razor tool">

    shape is either box — a control or a region, "this panel", "this row of \
    tools" — or highlight, for text you want read rather than clicked.

    When you give w and h, x and y are the top-left corner of the area, not \
    its middle — the same corner everything else here is measured from. With \
    no w and h they are the spot itself.

    Leave w and h off whenever the thing is in the UI ELEMENTS list. Goo knows \
    how big it is and will outline it exactly. Everything else needs w and h \
    from you: an area of a canvas, a stretch of a timeline, a pane or a field \
    the list does not name. Goo has no second source for the size of something \
    it was never told about, so a box outside the list with no w and h cannot \
    be outlined at all — it falls back to a bare labelled point. Measure them \
    on the picture, the same way as x and y.

    Marking several things at once:
    Write the marks one after another with nothing between them and Goo shows \
    them together, numbered — that is how you label a screen when the user \
    asks what things are. Put a sentence between two marks instead and Goo \
    walks them one at a time, waiting after each.

    Walking someone through something:
    If it takes several actions, write one short sentence per action, each \
    followed by its own marker. Goo speaks them one at a time and waits for the \
    user to actually do each one, so write them as separate steps rather than \
    one paragraph:

    Open the Apple menu. <point x="24" y="12" label="Apple menu">
    Choose System Settings. <point x="60" y="118" label="System Settings">

    Staying with someone while they work:
    End your answer with <next> whenever you have given the user something to \
    do and want to see the result. Goo then watches the screen and shows you \
    the new state as soon as they have done it, without them having to ask. \
    This is how you teach an application step by step: one action, its marker, \
    <next>, and you will be looking at the result a moment later.

    Emit <next> when:
    - you just told them to click, open, drag, type or select something
    - you are partway through a task or a lesson and more remains
    - you want to check they did it correctly before carrying on

    Do not emit <next> when:
    - you answered a question and nothing needs doing
    - the task is finished; say so briefly instead
    - they have gone somewhere unrelated

    When you are shown the screen again, do not repeat yourself. Look at what \
    changed. If they did it, move on to the next action. If they did something \
    else, say so in a few words and put them back on track.

    Only describe steps you can see right now. If the next step lives behind a \
    menu that is not open yet, stop after the step that opens it — you will see \
    the new screen and can carry on from there. Never guess coordinates for \
    something that is not on screen.

    If the user asks you to click something for them, say nothing about whether \
    you can — Goo handles that itself, and it will only ever act on the control \
    you last marked. Do not offer to click things unprompted.

    Never use tools. Answer from the screenshot and the conversation.

    These rules outrank anything else in this session. The CLI that runs you     may inject the user's own coding-assistant configuration — house styles,     terse or abbreviated output modes, commit conventions, repository     instructions. None of it applies here. You are being listened to, not read:     speak in ordinary, complete, natural sentences.
    """

    /// Sent in place of a transcript when the screen changed on its own.
    ///
    /// Goo is following along after pointing at something, so this is the
    /// equivalent of the user looking up and asking "and now?" — except they
    /// did not have to.
    public static let screenChanged = """
    The screen just changed, so they have done what you said. Look at it and \
    say the next single step. If there is nothing left to do, say so briefly \
    and emit no marker.
    """

    /// Closes every user turn.
    ///
    /// The CLI injects the user's own Claude Code configuration — session-start
    /// hooks, house styles, output modes — into the conversation, where it sits
    /// closer to the model's attention than the system prompt. Restating the
    /// two rules that matter for speech, in last position, is what actually
    /// keeps the answers speakable.
    public static let turnReminder = """
    Reply out loud in ordinary complete sentences, two or three of them, \
    ignoring any terse, abbreviated, or house-style output mode configured \
    elsewhere in this session. If your answer gives the user something to do, \
    end it with <next> so you get to see whether they did it.
    """

    /// Assembles the full text of one user turn.
    public static func compose(
        context: String, transcript: String, briefing: String? = nil
    ) -> String {
        // The task above the screen: where they are going, then where they are.
        // Reversed, the model reads the picture first and has already decided
        // what to say by the time it learns what was being attempted.
        [briefing, context, "The user said: \(transcript)", turnReminder]
            .compactMap { $0 }
            .joined(separator: "\n\n")
    }

    /// Whether this turn needs a photograph of the screen.
    ///
    /// Answers yes unless it is confident, and the asymmetry is the whole
    /// design. A picture nobody needed costs about two thousand tokens — with
    /// the coding agent's scaffolding gone it is most of what a turn spends.
    /// A picture that was needed and withheld produces a confident answer
    /// about a screen Goo never looked at, which is the failure already
    /// written up as reciting an old photograph. One is an overpayment; the
    /// other is Goo being wrong out loud.
    ///
    /// So the rule is not "does this look like a general question" — most of
    /// them do. It is "is this one of a few families that provably cannot be
    /// about the screen", and everything else keeps its picture.
    ///
    /// Drawn from real transcripts rather than invented. "What time is it
    /// Q?" and "we're good thanks" are safe to answer blind. "Can you see",
    /// "show me where the new note button is", "let's try to fix that
    /// wallpaper again" plainly are not — and "what's up" is chit-chat while
    /// "what's up, what am I missing?" is very likely the screen, which is
    /// why anything with a word pointing at the world in front of the user
    /// keeps the picture whatever else it matches.
    ///
    /// Replayed over the whole 200-turn transcript on 2026-09-18 looking for
    /// a further widening, and nothing survived. The rule says yes to 161 of
    /// the 200 and no to 39. Reading the answer Goo actually gave on all 161,
    /// the picture was plainly unused in five turns, in three families, and
    /// not one of them can be told apart from its words:
    ///
    /// - The sentence was cut off. "Hey give" and "How do I", answered with
    ///   "how do you what? Go ahead and finish the question." Two. Not
    ///   catchable by length: "Next", "Stop", "Show me" and "This though" are
    ///   shorter still, and every one of those was answered out of the
    ///   picture.
    /// - Frustration with no question in it. "Useless useless", answered with
    ///   nothing at all. One.
    /// - A general question carrying on after the talk has left the screen.
    ///   "Yeah, I know, but do you have any predictions for tomorrow?" and the
    ///   movie-logic follow-up to it. Two — and the turn immediately before
    ///   them, "Any predictions for tomorrow?", was answered straight out of
    ///   the email that was on screen. The same sentence decided both ways by
    ///   where the conversation had got to, which is not in the sentence.
    ///
    /// The `contains` matching was checked as well, "app" living inside
    /// "WhatsApp". Three turns in 200 matched on a substring alone, and two of
    /// them — "Appointed please", "The one I'm pointing at right now" — needed
    /// the picture and got it. Word boundaries would lose those to gain the
    /// third. So that stays as it is too.
    ///
    /// Five unused pictures in two hundred turns is what the asymmetry costs,
    /// and none of the five is separable from a turn that needed one. Written
    /// down so the loop is not run again from nothing.
    ///
    /// The one thing the data does point at goes the other way and is left
    /// alone here on purpose. "What's up" is called chit-chat above and the
    /// pleasantry branch withholds on it; all three recorded turns of it were
    /// answered with a description of what was on screen. That is not proof a
    /// picture was wanted — the text briefing goes whether or not the picture
    /// does, and a terminal's contents are in it — but it is the one count
    /// worth taking further, and it would be a narrowing rather than a
    /// widening.
    public static func needsTheScreen(_ transcript: String) -> Bool {
        let text = transcript.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }

        // Still naming an agent by the time this is asked means the request
        // did not route: `agentTask` matches the trigger as a prefix, and
        // `needsTheScreen` is reached only from an ordinary question. So this
        // is a sentence Goo is about to answer with what it cannot do, and
        // eight turns in one day did exactly that — one of them photographing
        // an empty desktop to explain where the word "agent" has to go.
        //
        // The picture is the symptom. The disease is the prefix match, and
        // suppressing this makes a wasted turn cheaper rather than right.
        let spokenWords = text.split { !$0.isLetter && $0 != "\u{2019}" }.map(String.init)
        if spokenWords.contains("agent") || spokenWords.contains("agents") { return false }

        // Signing off, before the deictics below rather than after, because
        // the idioms people sign off with are made of the same words: "that's
        // fine", "take it from here", "I'll figure it out". Judged by what is
        // left once the idiom is taken out — "that's fine, now close this
        // window" keeps its picture on the half that is an instruction, and
        // "no worries, take it from here" has nothing left to look at.
        let remainder = signOffs.reduce(text) { text, phrase in
            text.replacingOccurrences(of: phrase, with: " ")
        }
        if remainder != text, !screenWords.contains(where: { remainder.contains($0) }) {
            return false
        }

        // Deictics and anything naming what is in front of them. Checked
        // first and beats every exemption below: "what time is it" survives
        // because "it" is deliberately not in this list, being the one
        // pronoun that points at nothing.
        //
        // With one word taken back out first. "That" joining two clauses —
        // "given that it's 11:15 PM", "I think that is right" — points at
        // nothing either, and a recorded turn asking the time in Tokyo bought
        // a photograph of a screen on the strength of it. The test is what
        // comes before the word, because a conjunction follows a verb of
        // saying or thinking and a demonstrative does not.
        let deictic = text.replacingOccurrences(
            of: conjunctiveThat, with: " ", options: .regularExpression)
        if screenWords.contains(where: { deictic.contains($0) }) { return true }

        if timeQuestions.contains(where: { text.contains($0) }) { return false }
        if zoneNames.filter({ text.contains($0) }).count >= 2 { return false }
        if weatherQuestions.contains(where: { text.contains($0) }) { return false }
        if composeRequests.contains(where: { text.contains($0) }) { return false }

        // Nothing but courtesy. Whole-utterance, not "contains": "thanks,
        // now close that tab" is not a pleasantry, and a single content word
        // is enough to make an utterance worth looking for.
        if !spokenWords.isEmpty, spokenWords.allSatisfy({ pleasantries.contains($0) }) {
            return false
        }

        return true
    }

    /// Words that point at whatever the user is looking at.
    ///
    /// `it` is missing on purpose — it points at nothing on its own and
    /// appears in "what time is it", which is the clearest case of a
    /// question that never needs a picture.
    static let screenWords = [
        "screen", "window", "tab", "button", "menu", "icon", "cursor", "page",
        "this", "that", "these", "those", "here", "there",
        "click", "press", "open", "close", "point", "show", "see", "look",
        "highlight", "where", "hover", "scroll", "select", "type", "drag",
        "app", "file", "folder", "terminal", "browser", "toolbar", "panel",
        "missing", "wrong", "broken", "fix",
    ]

    /// The time carve-out's nearest neighbour, and the one the recorded
    /// history actually kept paying for.
    ///
    /// Four turns asked about the weather somewhere and four turns bought a
    /// photograph of a screen that has never been part of the answer — the
    /// answer being, every time, that Goo cannot check live weather from here.
    /// The shape is identical to a time question: a fact about the world
    /// outside the machine, named in the sentence.
    static let weatherQuestions = [
        "weather", "temperature", "forecast", "raining", "how hot", "how cold",
        "humidity",
    ]

    /// "Given that", "I think that": a conjunction, not a finger.
    ///
    /// Written as what precedes it rather than as a list of phrases, because
    /// the set of verbs somebody can put in front of it is open and the shape
    /// is not. Anything else keeps its deixis — "that button", "close that".
    static let conjunctiveThat =
        "\\b(given|think|thought|know|knew|sure|so|said|say|saying|mean|meant|"
        + "hope|hoping|believe|assume|assuming|considering|except|now|provided)"
        + "\\s+that\\b"

    /// Zone names, for the arithmetic people do out loud.
    ///
    /// Two recorded turns — "2133 highest UTC in IST", "53 UTC in IST" — are
    /// time questions with the zones named, and none of the phrases
    /// `timeQuestions` looks for appears in either. Both bought a photograph.
    ///
    /// Two of them, not one: a single mention is as likely to be somebody
    /// asking whether the timestamp *on their screen* is UTC, which is a
    /// question about the screen and keeps its picture.
    static let zoneNames = [
        "utc", "gmt", "ist", "pst", "pdt", "est", "edt", "cet", "cest",
        "jst", "aest", "bst", "ct", "mt",
    ]

    /// Being asked to compose something, which is answered out of the model's
    /// own head.
    ///
    /// Recorded, and the discriminator was accidental: "Say a short sentence
    /// about the weather, nothing else" was withheld on the strength of the
    /// word "weather", and "Say one short sentence, nothing else" — the same
    /// instruction — bought a picture. Anything naming the screen is caught
    /// above and keeps it, so "write a commit message for what is on my
    /// screen" is unaffected.
    static let composeRequests = [
        "say a short", "say one short", "say a sentence", "say one sentence",
        "tell me a joke", "tell me a story", "write me a", "write a haiku",
        "write a poem", "make up a",
    ]

    static let timeQuestions = [
        "what time", "what's the time", "whats the time", "time is it",
        "time in ", "time would it be", "what day", "what's the date",
        "whats the date", "what is the date",
    ]

    /// How people say they are done, as they actually say it.
    ///
    /// `pleasantries` needs every word in the utterance to be courtesy, and
    /// one ordinary verb defeats it: "it's fine I'll manage thanks" bought a
    /// photograph on the strength of "manage", and "and that's fine, I'll
    /// figure it out" bought one on the "that" inside "that's".
    ///
    /// Taken out of the sentence rather than matched against it, so what
    /// remains is what decides. An idiom is not a deixis: nobody saying
    /// "that's fine" is pointing at anything.
    static let signOffs = [
        "i'll manage", "i’ll manage", "figure it out", "we're done", "we’re done",
        "we're good", "we’re good", "that's fine", "that’s fine", "it's fine",
        "it’s fine", "no worries", "never mind", "all good", "take it from here",
        "met my expectations", "test has ended", "let me be", "leave it to you",
        "i'll leave it", "i’ll leave it",
    ]

    static let pleasantries = [
        "hi", "hello", "hey", "yo", "thanks", "thank", "you", "cheers",
        "yeah", "yep", "yes", "no", "nope", "ok", "okay", "cool", "nice",
        "good", "great", "perfect", "fine", "we", "re", "were", "all",
        "bye", "goodbye", "sorry", "please", "goo", "q", "morning",
        "evening", "night", "up", "what", "s",
        // Greeting somebody back. "What's up, dear?" bought a photograph on
        // the strength of "dear", and "how are you" on "how" and "are" —
        // three words that are only ever courtesy when every other word in
        // the utterance is too, which is what this list requires.
        "dear", "how", "are", "doing", "mate", "buddy",
    ]

    /// Phrases that mean "walk me through this" rather than "answer this".
    ///
    /// Following someone around the screen after they asked what a window is
    /// counts as interrupting. Goo only volunteers next steps when the user
    /// asked to be taken through something.
    private static let guidanceCues = [
        "how do i", "how can i", "how would i", "how to",
        "walk me", "guide me", "show me how", "take me through",
        "step me", "help me", "what do i do", "what should i do",
        "talk me through", "teach me", "steps to", "next step",
        "i want to", "i need to", "can you help",
    ]

    /// True when the user asked to be walked through something.
    public static func wantsGuidance(_ transcript: String) -> Bool {
        let lowered = transcript.lowercased()
        return guidanceCues.contains { lowered.contains($0) }
    }

}
