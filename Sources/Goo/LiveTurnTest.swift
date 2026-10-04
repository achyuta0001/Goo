import AppKit
import GooCore

/// Asks the running app a real question and reports what the mark buffer cost.
///
/// `--marktest` answers a different question — where each mark resolved — and
/// answers it by resolving them itself, which means it never runs
/// `flushPendingMarks`, never draws anything, and cannot photograph what it
/// never drew. The buffer is `AppDelegate`'s, so measuring it needs
/// `AppDelegate`.
///
/// The instrumentation has been in place since 2026-09-16 and had never once
/// fired: `marks buffered …ms` appears nowhere in seven days of the unified
/// log, because every marked turn on record predates the build that logs it.
/// The missing part was never code. It was a marked turn on an instrumented
/// binary, which is what this runs.
///
/// The design predicted 100–300ms between the first mark landing in
/// `pendingMarks` and the flush firing, and said to reopen the
/// buffer-versus-stream choice if it exceeds roughly 400ms.
enum LiveTurnTest {
    private static let answerDeadline: TimeInterval = 120

    /// How long to leave a set on screen before asking the next question.
    /// `MarkHold.seconds` clamps at twelve, and a question asked over a
    /// standing set would be measuring a turn that started mid-walkthrough.
    private static let betweenQuestions: TimeInterval = 14

    static func run(question: String, folder: String) {
        run(questions: [question], folder: folder)
    }

    /// Several questions in one run of the app, because the figure this exists
    /// to produce is n=1.
    ///
    /// 942ms for a mark paced between sentences is one observation, from one
    /// answer, on one screen, and the issue it opened says so. Relaunching the
    /// app by hand for each of the next five is the reason there have not been
    /// five. Asking them in a row costs one launch and produces rows that can
    /// be compared against each other on the same screen.
    static func run(questions: [String], folder: String) {
        guard ClaudeCLI.resolve() != nil else {
            print("FAIL: Claude Code CLI not found — the app would show the welcome window")
            exit(1)
        }
        Shutter.prepare(folder)

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)

        let started = Date()
        var asked = 0
        var shotThisTurn = false
        var turnStarted = Date()
        var drewAnything = false

        func askNext() {
            guard asked < questions.count else {
                report(drewMarks: drewAnything, since: started)
                return
            }
            let question = questions[asked]
            asked += 1
            shotThisTurn = false
            turnStarted = Date()
            print("\nyou (\(asked)/\(questions.count)): \(question)")
            delegate.ask(question)
        }

        // Said before the first question, so a report from a debug binary
        // reads its own configuration next to the answers it produced.
        // `LiveTurnTest` is the harness that runs the *app* through
        // `AppDelegate`, which is exactly the case `HarnessDisclosure` warns about: the
        // process's own defaults domain, not the installed app's, and screen
        // recording attributed to whatever launched it.
        print(HarnessConfig.disclosure())

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { askNext() }

        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            guard asked > 0 else { return }
            let elapsed = Date().timeIntervalSince(turnStarted)
            if !shotThisTurn, markOverlayWindow() != nil {
                shotThisTurn = true
                drewAnything = true
                print(String(format: "  %5.1fs  marks on screen", elapsed))
                // A beat in, so the frame shows the set rather than the first
                // frame of it blooming. One picture per question, named for
                // which one it was.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    Shutter.shoot(questions.count == 1 ? "live-marks" : "live-marks-\(asked)",
                                  into: folder)
                }
            }
            // A turn is done with when its set has been up long enough to
            // fade, or when nothing came at all inside the deadline.
            guard elapsed > answerDeadline
                || (shotThisTurn && elapsed > betweenQuestions) else { return }
            askNext()
        }
        application.run()
    }

    private static func report(drewMarks: Bool, since started: Date) {
        print("\nmarks drawn: \(drewMarks ? "yes" : "no")")
        let rows = bufferRows(since: started)
        guard !rows.isEmpty else {
            print("no `marks buffered` rows — the answers carried no marks")
            print("(a question that names several things at once is what produces one)")
            exit(drewMarks ? 0 : 1)
        }
        print("\nwhat the buffer cost, first mark to flush:")
        for row in rows {
            print("  \(row.ms)ms for \(row.count) mark\(row.count == 1 ? "" : "s")"
                  + " — flushed by \(row.by)")
        }

        // Split by what made the flush happen, because that is the whole
        // question. A set followed by more marks costs an inter-token gap; a
        // mark followed by prose costs however long the model takes to write
        // the sentence, and only the second is what a walkthrough does.
        let paced = rows.filter { $0.by == "prose" }
        let ends = rows.filter { $0.by != "prose" }
        summarise("paced — a mark, then prose", paced)
        summarise("ended — a <next> gate, or the stream finishing", ends)

        let worst = paced.map(\.ms).max() ?? 0
        // The threshold the design set for itself, quoted rather than
        // reinvented: "if it exceeds roughly 400ms, revisit".
        print(worst > 400
              ? "\nOVER the 400ms the design said to revisit buffering at"
              : "\nunder the 400ms the design said to revisit buffering at")
        exit(0)
    }

    private static func summarise(_ name: String, _ rows: [(ms: Int, count: Int, by: String)]) {
        guard !rows.isEmpty else {
            print("\n\(name): none")
            return
        }
        let times = rows.map(\.ms).sorted()
        print(String(format: "\n%@: n=%d  median=%dms  worst=%dms",
                     name, times.count, times[times.count / 2], times.last ?? 0))
    }

    /// Reads the app's own log back rather than timing anything here. The
    /// measurement belongs where the buffer is, and a harness that measured it
    /// from outside would be measuring a different thing and calling it the
    /// same name.
    private static func bufferRows(since started: Date) -> [(ms: Int, count: Int, by: String)] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        task.arguments = [
            "show", "--style", "compact",
            "--start", startFormatter.string(from: started.addingTimeInterval(-2)),
            "--predicate",
            "subsystem == \"com.goo.assistant\" AND eventMessage CONTAINS \"marks buffered\"",
        ]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .compactMap { line -> (ms: Int, count: Int, by: String)? in
                guard let range = line.range(of: "marks buffered ") else { return nil }
                let rest = line[range.upperBound...]
                guard let end = rest.firstIndex(of: "m"), let ms = Int(rest[..<end]) else {
                    return nil
                }
                let count = line.range(of: "count=").flatMap {
                    Int(line[$0.upperBound...].prefix(while: \.isNumber))
                }
                // Rows written before the reason existed say nothing rather
                // than being counted as one of the two cases.
                let by = line.range(of: "by=").map {
                    String(line[$0.upperBound...].prefix(while: { !$0.isWhitespace }))
                } ?? "unrecorded"
                return (ms, count ?? 0, by)
            }
    }

    private static let startFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    /// The mark overlay, told apart from Goo's other windows by covering a
    /// whole screen. Nothing else Goo draws does: the orbs are points and the
    /// panel hangs off the notch.
    private static func markOverlayWindow() -> NSWindow? {
        NSApplication.shared.windows.first { window in
            guard window.isVisible, window.alphaValue > 0.5 else { return false }
            return NSScreen.screens.contains { $0.frame == window.frame }
        }
    }
}
