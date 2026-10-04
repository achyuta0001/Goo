import Foundation

/// Where the words of a held talk chord go.
///
/// The agent panel had a text field and nothing else, so a running agent could
/// only be told something by typing. With a panel open the chord talks to that
/// agent instead of the assistant, and what was heard is sent straight away.
public enum VoiceRoute: Equatable {
    case assistant
    case agent(UUID)

    /// - Parameters:
    ///   - panelShowing: the conversation whose panel is open, if any.
    ///   - panelCanReply: whether that run can take a reply at all. A stopped
    ///     run cannot be continued, and words sent to it would be dropped.
    ///   - offerStanding: whether Goo has just asked "shall I put one on?".
    ///     Holding the chord is how that is answered, so it wins over a panel
    ///     left open on some other agent.
    public static func of(
        panelShowing: UUID?, panelCanReply: Bool, offerStanding: Bool
    ) -> VoiceRoute {
        guard let conversation = panelShowing, panelCanReply, !offerStanding else {
            return .assistant
        }
        return .agent(conversation)
    }
}
