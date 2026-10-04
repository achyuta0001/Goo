# Contributing to Goo

Thanks for looking. This page is what you need to make a change and get it
merged. The README explains how Goo works; this one explains how the code is
put together and what a pull request needs.

## Build it

You need a Mac with **Xcode 26** (or its command line tools) and the Claude
Code CLI signed in — see the README's *Requirements*. Then:

```sh
Scripts/check                 # swift build + swift test
./Scripts/bundle.sh && open build/Goo.app
```

`Scripts/check` is the bar. `swift test` alone stops at `GooCore` and never
compiles the app target, so a broken `AppDelegate` passes it; `Scripts/check`
builds first.

macOS ties Microphone, Speech, Screen Recording and Accessibility grants to the
app's signature. An ad-hoc build is a new app every time, and asks again. Make
a self-signed code-signing certificate in Keychain Access once and build with
`CODESIGN_IDENTITY="Goo Dev" ./Scripts/bundle.sh` to keep them.

## Where code goes

| | |
|---|---|
| `Sources/GooCore` | Pure logic, no AppKit: decisions, parsing, geometry, the prompt. Everything here is unit-tested. |
| `Sources/Goo` | The app: windows, the orb, the notch, the mic, the screen, and the harnesses in `main.swift`. |
| `Tests/GooCoreTests` | Tests for `GooCore`, everything that needs no hardware. |

The pattern most changes follow: **put the decision in `GooCore` and test it,
and keep the AppKit side thin.** When the orb should hide, `OrbPresence`
decides it and `CursorHUD` draws it. When you ask to be walked through
something, `Walkthrough` paces the steps and `AppDelegate` speaks them. A rule
the view cannot drift from is one the tests can hold.

For a bigger change (a new surface, a new state, anything a user will notice),
open an issue first and say what it is for and what is deliberately left out.

## Checking it without a microphone

`main.swift` has harnesses that drive one piece of the app on its own. Run
them from the bundle (`build/Goo.app/Contents/MacOS/Goo --flag`), not `swift
run`: an unbundled binary reads a different defaults domain and has no Screen
Recording grant. A few that are useful for checking UI work:

| flag | what it gives you |
|---|---|
| `--orbsnap` | the orb in every state, on light, dark and busy backgrounds |
| `--orbfilm <file>` | every state's motion as a contact sheet |
| `--notchshot <dir>` | the notch strip and panel in each state |
| `--dashboardshot <dir>` | the window and Settings, drawn from fixtures |
| `--welcomeshot` | the setup pages |
| `--selftest "question"` | one real turn, with timings, and what Goo would have said |

`--liveask` runs the real app: it speaks aloud and takes the hotkeys, so quit
a running Goo first. The README's *Checking it without a microphone* has the
full list.

## Style

- Match what's around you. Comments here explain **why**, often with the
  history of what was tried and what broke. A fix usually says what failed
  before it and why, so the next person doesn't undo it.
- No new dependencies without a strong reason. The package has none today,
  which is part of why a fresh clone builds with nothing but Xcode.
- Respect the privacy rules: private apps are cut out of every picture and the
  orb never sits over them, speech stays on the Mac, and there is no API key
  anywhere. A change that weakens one of these needs saying so up front.
- The orb is never orange or green (those are macOS's mic and camera
  indicators) and never shows state by colour alone.

## Pull requests

- One change per PR. Name it for what changes for the user, in a sentence:
  *"Orb shows up when you call Goo, never over videos or private apps"*, not
  *"update CursorHUD"*.
- CI runs `Scripts/check` and shellchecks `Scripts/`. It has to be green.
- Say what you checked **by hand** and what you didn't. CI can't hold a
  hotkey, hear a voice or look at the notch, so a reviewer needs to know which
  parts have been seen working on a real Mac.
- A change to anything the user sees should come with a picture from one of
  the harnesses above.
