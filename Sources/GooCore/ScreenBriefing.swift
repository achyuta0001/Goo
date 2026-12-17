import Foundation

/// Everything the model is told about the screen besides the picture itself.
///
/// Pulled out of the app so it can be read and tested. This paragraph is where
/// most of Goo's behaviour is actually decided — whether it can point at all,
/// whether it points in the right place, whether it offers a shortcut instead —
/// and it was assembled inline where nothing could look at it and no test could
/// reach it.
public enum ScreenBriefing {
    public static func build(
        appName: String, windowTitle: String?, frame: CaptureFrame?,
        elements: [UIElement], menus: [UIElement], otherWindows: [String] = [],
        outOfView: [UIElement] = [], canReadControls: Bool = true,
        previousApp: String? = nil, pictureWithheld: Bool = false,
        repeatMenus: Bool = true, privateAppInFront: Bool = false,
        hiddenApps: [String] = [],
        pictureReused: Bool = false
    ) -> String {
        var parts = ["FRONTMOST APP: \(appName)"]

        // Said first, because it changes how everything below should be read:
        // nothing below describes this app, and that is on purpose.
        if privateAppInFront {
            parts.append("PRIVATE APP IN FRONT: the user marked \(appName) as "
                + "private, so its window was left out of the picture and its "
                + "controls and title were not read. Do not guess at what it "
                + "shows. If they asked about it, say Goo does not look at "
                + "private apps.")
        } else if !hiddenApps.isEmpty {
            parts.append("PRIVATE WINDOWS: windows of "
                + hiddenApps.joined(separator: ", ")
                + " were left out of the picture. A blank patch where one was "
                + "is not empty screen.")
        }

        // Where they were last time Goo looked. Without this the model sees a
        // screen with no history and takes the safest reading of it, which is
        // to say again what it said about the last one. A move between two
        // applications is also the single most informative thing that happens
        // between turns: it is either the step being done or the task being
        // abandoned, and both change what should be said next.
        if let previousApp, !previousApp.isEmpty, previousApp != appName {
            parts.append("THEY WERE IN \(previousApp) WHEN YOU LAST LOOKED, and "
                + "are in \(appName) now. Say what to do here — never repeat an "
                + "instruction about \(previousApp).")
        }

        if frame == nil {
            // Said outright. Without a picture the model is working from the
            // element list alone, and the standing instruction tells it that it
            // is usually looking at a screenshot — so silence here invites it
            // to describe one that was never taken.
            //
            // Which of the two it is matters to the answer. A failed capture
            // is something wrong the user may need to hear about; a withheld
            // one is Goo deciding the question did not call for a look, and
            // the only right response to getting that wrong is to say so
            // plainly so they can ask again.
            if pictureWithheld {
                parts.append("NO PICTURE this turn: the question did not look "
                    + "like it was about the screen, so none was taken. If it "
                    + "turns out you needed to see the screen, say you did not "
                    + "look and ask them to say so — do not guess at what is "
                    + "on it.")
            } else {
                parts.append("NO PICTURE this turn: screen recording is off or the "
                    + "capture failed. Do not describe what the screen looks like. "
                    + "Work from the elements below, and say you cannot see the "
                    + "screen if that is what they asked about.")
            }
        }

        if let frame {
            let subject = frame.showsWholeDisplay
                ? "the whole screen, every window on it"
                : "the window in front, and nothing else"
            if pictureReused {
                // Said, not left to silence: with no image attached the model
                // would otherwise read this as a turn with no picture at all,
                // or describe the screen from nothing. See `FrameGate` for
                // when this is allowed.
                parts.append("SAME PICTURE as the last one you were sent: the "
                    + "screen has not changed since, so it was not sent again. "
                    + "It is \(Int(frame.width))x\(Int(frame.height)), showing "
                    + subject + ". Any coordinates you give must be measured on "
                    + "that picture.")
            } else {
                parts.append("PICTURE: \(Int(frame.width))x\(Int(frame.height)), showing "
                    + subject + ". Any coordinates you give must be measured on "
                    + "this picture.")
            }
        }
        if !privateAppInFront, let windowTitle, !windowTitle.isEmpty {
            parts.append("WINDOW: \(windowTitle)")
        }

        if !canReadControls {
            // A different thing from a window with nothing in it, and the only
            // one of the two the user can fix. Worth telling them.
            parts.append("NO ACCESSIBILITY PERMISSION, so you cannot see where "
                + "anything is and must not emit a point marker. If they asked "
                + "where something is, tell them Goo needs Accessibility "
                + "granted in System Settings, Privacy and Security.")
        } else if elements.isEmpty {
            // Said plainly, because the model otherwise invents a position from
            // the image and the marker lands on nothing.
            // Marks named as well as points, because the line said "point"
            // and a mark is not one. Thirteen turns in VS Code on 2026-09-21
            // read this, offered nothing to snap to, and wrote boxes with no
            // w and no h — which fall back to bare points, the thing this
            // forbids. Obeyed to the letter and broken in effect.
            //
            // And it now says what to do rather than only what not to: with no
            // list, the model's own measurement is the only source of a size
            // there is, so a mark here has to carry one.
            parts.append("UI ELEMENTS: none readable here. Do not emit a point "
                + "marker for anything in this window — Goo cannot check where "
                + "it lands. If you mark an area, you MUST give w and h "
                + "measured off the picture: with no list there is nothing for "
                + "Goo to size it from, and a box without them is drawn as a "
                + "bare point. Otherwise describe where to look in words.")
        } else {
            parts.append("UI ELEMENTS, positioned in the picture:\n"
                + UIElementList.render(elements, in: frame))
        }

        if !outOfView.isEmpty {
            parts.append("SCROLLED OUT OF VIEW in this window. These exist but "
                + "are not visible, so do not point at them — tell the user to "
                + "scroll to find one:\n"
                + outOfView.prefix(12).map { "  \($0.label)" }.joined(separator: "\n"))
        }

        if !otherWindows.isEmpty {
            // Named but not described. Goo is looking at one window, and a
            // model that cannot find something will otherwise invent a reason
            // rather than consider that it is simply somewhere else.
            parts.append("OTHER WINDOWS of this app, which you cannot see and "
                + "must not describe — you can tell the user to switch to one:\n"
                + otherWindows.map { "  \($0)" }.joined(separator: "\n"))
        }

        if !menus.isEmpty {
            // No coordinates: the menu bar is above and outside the picture,
            // and a closed menu's items have no position at all. Naming one is
            // enough — the label is what places the marker.
            //
            // Up to ninety of them, unchanged from turn to turn, and they were
            // being written out again on every one. The conversation is a
            // single session, so a list sent earlier in it is still there to
            // be read; repeating it buys nothing and is the largest constant
            // block in the text. What the caller must guarantee, and does, is
            // that `repeatMenus` is true whenever the model cannot see the
            // earlier copy: a different application, a conversation replaced
            // out from under it, or a backend that keeps only a window of
            // history and has let the list fall off the back of it.
            // `MenuMemory` is where those four are decided together.
            if repeatMenus {
                parts.append("MENUS, above the picture. Give the label exactly as "
                    + "written to point at one. Where a shortcut is shown, saying "
                    + "it is better than walking them through the menu:\n"
                    + menus.map { "  \($0.label)" }.joined(separator: "\n"))
            } else {
                // Said rather than left out: silence reads as "this app has no
                // menus", which is the one thing that is never true, and the
                // model would stop offering shortcuts it had offered a turn
                // earlier.
                parts.append("MENUS: the same \(menus.count) as when you last "
                    + "looked at \(appName), listed earlier in this "
                    + "conversation. Use them exactly as they were written "
                    + "there.")
            }
        }

        return parts.joined(separator: "\n")
    }
}
