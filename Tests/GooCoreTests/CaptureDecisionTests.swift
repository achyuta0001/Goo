import XCTest
@testable import GooCore

/// Whether a turn ends up with a picture, rule and guards together.
///
/// Split out of `AppDelegate` because of what the log showed the first time
/// the rule's own verdict was written down beside the outcome: the rule said
/// no, and a picture went up anyway, on a turn in a freshly launched process
/// with no walkthrough, no watcher and no marker. Every guard was supposed to
/// be a fact about the moment. One of them was a constant.
final class CaptureDecisionTests: XCTestCase {
    func testAnOrdinaryQuestionThatCannotBeAboutTheScreenTakesNoPicture() {
        XCTAssertFalse(
            CaptureDecision.wantsScreen(
                transcript: "we're done thanks", midTask: false,
                walkthroughOpen: false, watching: false, hasMarker: false),
            "a fresh question with nothing in flight is the rule's own call")
    }

    func testAnythingElseKeepsItsPicture() {
        XCTAssertTrue(
            CaptureDecision.wantsScreen(
                transcript: "where is the export button", midTask: false,
                walkthroughOpen: false, watching: false, hasMarker: false))
    }

    /// Each guard on its own overrides a rule that said no, and this is the
    /// whole reason they exist: mid-task speech is short, ambiguous and about
    /// the screen — "yes", "that one", "we're good" said three steps into a
    /// walkthrough is not somebody signing off.
    func testEachGuardOnItsOwnKeepsThePicture() {
        let sign = "we're done thanks"
        XCTAssertTrue(CaptureDecision.wantsScreen(
            transcript: sign, midTask: true,
            walkthroughOpen: false, watching: false, hasMarker: false))
        XCTAssertTrue(CaptureDecision.wantsScreen(
            transcript: sign, midTask: false,
            walkthroughOpen: true, watching: false, hasMarker: false))
        XCTAssertTrue(CaptureDecision.wantsScreen(
            transcript: sign, midTask: false,
            walkthroughOpen: false, watching: true, hasMarker: false))
        XCTAssertTrue(CaptureDecision.wantsScreen(
            transcript: sign, midTask: false,
            walkthroughOpen: false, watching: false, hasMarker: true))
    }

    /// The rule's verdict is reported separately from the outcome, so a turn
    /// that took a picture against the rule's advice says which one spoke.
    func testTheRulesOwnVerdictSurvivesTheGuards() {
        let decision = CaptureDecision.of(
            transcript: "we're done thanks", midTask: true,
            walkthroughOpen: false, watching: false, hasMarker: false)
        XCTAssertFalse(decision.ruleWantsScreen)
        XCTAssertTrue(decision.wantsScreen)
    }
}

/// What `isFollowing` means.
///
/// It meant "has budget left", and a fresh `Guidance` has a full one — so it
/// was true from the moment the app launched, before a question had ever been
/// asked. Two callers read it as "is following along right now": the picture
/// guard, which therefore forced a photograph onto every turn for a week, and
/// `Intent.of(midTask:)`, which was told every question arrived mid-task.
final class GuidanceFollowingTests: XCTestCase {
    func testAFreshGuidanceIsNotFollowingAnything() {
        XCTAssertFalse(Guidance().isFollowing, "nothing has been answered yet")
        XCTAssertFalse(Guidance(budget: 60).isFollowing)
    }

    func testItFollowsOnceAnAnswerHandsSomethingOver() {
        var guidance = Guidance(budget: 3)
        XCTAssertTrue(guidance.shouldFollowUp(
            modelAwaitsUser: true, answerHadTarget: false, userAskedForSteps: false))
        XCTAssertTrue(guidance.isFollowing)
    }

    func testItStopsFollowingWhenTheTaskEnds() {
        var guidance = Guidance(budget: 3)
        _ = guidance.shouldFollowUp(
            modelAwaitsUser: true, answerHadTarget: false, userAskedForSteps: false)
        guidance.stop()
        XCTAssertFalse(guidance.isFollowing)
    }

    /// A new question restores the budget without pretending the answer to it
    /// has already handed anything over.
    func testResettingTheBudgetDoesNotStartFollowing() {
        var guidance = Guidance(budget: 3)
        _ = guidance.shouldFollowUp(
            modelAwaitsUser: true, answerHadTarget: false, userAskedForSteps: false)
        guidance.reset()
        XCTAssertFalse(guidance.isFollowing)
    }

    /// The budget running out ends it whatever else is true.
    func testAnExhaustedBudgetIsNotFollowing() {
        var guidance = Guidance(budget: 1)
        _ = guidance.shouldFollowUp(
            modelAwaitsUser: true, answerHadTarget: false, userAskedForSteps: false)
        guidance.spendFollowUp()
        XCTAssertFalse(guidance.isFollowing)
    }
}

/// Whether the microphone keeps echo cancellation on between turns.
///
/// Measured 2026-09-20, from the app's own log. A barge-in session turns voice
/// processing on; the next hold turns it off; turning it off can only be done
/// by building a new engine, and that rebuild runs while the user is already
/// talking:
///
///     23:04:59.126  start mode=command
///     23:04:59.312  engine rebuilt: voice processing off
///     23:04:59.559  engine running
///
/// Four hundred and thirty-three milliseconds with nothing being captured,
/// which is the first word. `settle()` exists to pay that in dead time and
/// cannot help here: it runs when Goo reaches idle, and the chord arrived
/// while Goo was still speaking.
///
/// The same toggle is what moves the system volume. `AUVoiceProcessingIO`
/// ducks other audio while it is active, and it flipped four times in
/// twenty-four seconds.
final class VoiceProcessingPolicyTests: XCTestCase {
    func testEchoCancellationStaysOnOnceItIsOn() {
        XCTAssertTrue(
            VoiceProcessingPolicy.wanted(watching: true, keepOn: true, echoPath: true))
        XCTAssertTrue(
            VoiceProcessingPolicy.wanted(watching: false, keepOn: true, echoPath: true),
            "a hold must not pay for a rebuild it did not ask for")
    }

    /// Measured 2026-09-20: starting the voice processor writes the output
    /// device's own volume — `AudioObjectSetPropertyData` on `['volm','outp']`
    /// against the headset's UID — which is the system volume slider appearing
    /// on screen and the level moving under the user.
    ///
    /// It is paid for echo cancellation, and on headphones there is almost no
    /// echo to cancel: the speakers are on somebody's ears, not pointed at the
    /// microphone. So it is not bought.
    func testHeadphonesDoNotPayForEchoCancellation() {
        XCTAssertFalse(
            VoiceProcessingPolicy.wanted(watching: true, keepOn: true, echoPath: false),
            "nothing to cancel, and starting it moves the system volume")
        XCTAssertFalse(
            VoiceProcessingPolicy.wanted(watching: false, keepOn: false, echoPath: false))
    }

    /// Speakers keep it, because there the echo is real: the mic hears Goo and
    /// barge-in would trigger on Goo's own voice.
    func testSpeakersStillGetItWhileGooIsTalking() {
        XCTAssertTrue(
            VoiceProcessingPolicy.wanted(watching: true, keepOn: false, echoPath: true))
    }

    /// The old behaviour, kept reachable so the trade can be judged by ear
    /// rather than argued: the hold-to-talk path was written for a mono input
    /// with no gain control, and whether that matters to recognition has never
    /// been measured.
    func testItCanStillBeToggledPerModeWhenAsked() {
        XCTAssertTrue(
            VoiceProcessingPolicy.wanted(watching: true, keepOn: false, echoPath: true))
        XCTAssertFalse(
            VoiceProcessingPolicy.wanted(watching: false, keepOn: false, echoPath: true))
    }
}

/// Whether Goo's own voice can get back into the microphone.
///
/// The first version of this asked one question — is the output the built-in
/// speakers — and treated everything else as headphones. That is far too wide.
/// A Bluetooth speaker on a desk, a USB interface feeding monitors, a display's
/// speakers over HDMI: every one of them has a loud path straight back to the
/// microphone, and every one of them would have lost echo cancellation and
/// started interrupting Goo on Goo's own voice.
///
/// What actually says "headphones" is narrower: the headphone jack, or a
/// wireless device that is also the microphone — which is what a headset is,
/// and a speaker is not.
final class EchoPathTests: XCTestCase {
    func testBuiltInSpeakersEcho() {
        XCTAssertTrue(EchoPath.canReachMicrophone(
            transportIsBuiltIn: true, dataSourceIsHeadphones: false,
            outputIsAlsoTheMicrophone: false))
    }

    func testTheHeadphoneJackDoesNot() {
        XCTAssertFalse(EchoPath.canReachMicrophone(
            transportIsBuiltIn: true, dataSourceIsHeadphones: true,
            outputIsAlsoTheMicrophone: false))
    }

    /// The case that started all this: a Bluetooth headset, both ears and
    /// microphone, where cancelling an echo that barely exists cost the user
    /// their volume slider.
    func testAWirelessHeadsetDoesNot() {
        XCTAssertFalse(EchoPath.canReachMicrophone(
            transportIsBuiltIn: false, dataSourceIsHeadphones: false,
            outputIsAlsoTheMicrophone: true))
    }

    /// The defect this test exists for. A Bluetooth or USB *speaker* is not a
    /// headset: it is loud, it is pointed at the room, and the microphone is
    /// listening to it.
    func testAWirelessSpeakerStillEchoes() {
        XCTAssertTrue(
            EchoPath.canReachMicrophone(
                transportIsBuiltIn: false, dataSourceIsHeadphones: false,
                outputIsAlsoTheMicrophone: false),
            "not the microphone as well, so not a headset")
    }
}
