import Foundation

/// One page of first-run setup. Each asks for one thing, with one prominent
/// button, instead of a long form with four "Grant" buttons competing.
public enum SetupPage: Int, CaseIterable, Codable, Sendable {
    case welcome
    /// Microphone and Speech Recognition.
    case hear
    /// Screen Recording and Accessibility.
    case see
    /// Only when Screen Recording or Accessibility was granted since launch:
    /// neither reaches the running process until Goo starts again.
    case restart
    case claude
    /// Optional, and says so.
    case voice
    /// Waits for the first real question.
    case tryIt
}

/// What setup knows about the Mac, refreshed every second while it is open.
public struct SetupState: Equatable, Sendable {
    public var hearGranted: Bool
    public var seeGranted: Bool
    public var restartNeeded: Bool
    public var claudeReady: Bool
    public var voiceReady: Bool

    public init(hearGranted: Bool = false, seeGranted: Bool = false,
                restartNeeded: Bool = false, claudeReady: Bool = false,
                voiceReady: Bool = false) {
        self.hearGranted = hearGranted
        self.seeGranted = seeGranted
        self.restartNeeded = restartNeeded
        self.claudeReady = claudeReady
        self.voiceReady = voiceReady
    }
}

public enum SetupFlow {
    /// The pages, in order, for this state. The restart page exists only
    /// while a restart would do something.
    public static func pages(for state: SetupState) -> [SetupPage] {
        SetupPage.allCases.filter { $0 != .restart || state.restartNeeded }
    }

    /// Whether a page's own job is done, so it can move on by itself.
    /// Welcome, restart and try-it are never done by polling: the first two
    /// need a press, the last needs a question.
    public static func isDone(_ page: SetupPage, in state: SetupState) -> Bool {
        switch page {
        case .hear: return state.hearGranted
        case .see: return state.seeGranted
        case .claude: return state.claudeReady
        case .voice: return state.voiceReady
        case .welcome, .restart, .tryIt: return false
        }
    }

    public static func next(after page: SetupPage, in state: SetupState) -> SetupPage? {
        let pages = pages(for: state)
        guard let index = pages.firstIndex(of: page) else {
            // Not in the list any more (the restart page, once restarted):
            // the next page that is.
            return pages.first { $0.rawValue > page.rawValue }
        }
        return index + 1 < pages.count ? pages[index + 1] : nil
    }

    public static func previous(before page: SetupPage, in state: SetupState) -> SetupPage? {
        pages(for: state).last { $0.rawValue < page.rawValue }
    }

    /// Where to open. A saved page resumes — so the pages pick up where they
    /// left off after the restart — unless it no longer applies, when the
    /// next page that does takes its place.
    public static func resume(saved: Int?, in state: SetupState) -> SetupPage {
        guard let saved, let page = SetupPage(rawValue: saved) else { return .welcome }
        if pages(for: state).contains(page) { return page }
        return next(after: page, in: state) ?? .tryIt
    }

    /// Which dot is lit, and how many dots.
    public static func position(of page: SetupPage, in state: SetupState) -> (index: Int, count: Int) {
        let pages = pages(for: state)
        return ((pages.firstIndex(of: page) ?? 0), pages.count)
    }
}
