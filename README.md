<p align="center">
  <img src="Resources/logo/goo-logo-256.png" width="128" height="128" alt="Goo">
</p>

<h1 align="center">Goo</h1>

<p align="center">
  <b>Ask about anything on your screen. Goo answers out loud — and shows you where.</b><br>
  A voice assistant for the Mac that lives in the notch, runs on the Claude subscription you already have, and never asks for an API key.
</p>

---

## Hold a key. Ask. Look.

Hold **⌃⌥** anywhere and ask out loud — *"how do I export this as a PDF?"*,
*"where did the layers panel go?"*, *"what does this error mean?"*

Goo looks at the screen you are on, answers in a natural voice, and flies a
small ring of light to the exact button you need. Your own pointer stays where
it is unless you turn on "Move my pointer".

- **It shows, not just tells.** Goo points at the control, outlines an area,
  or numbers several things at once — and would rather tell you that Export is
  ⇧⌘E than walk you through three menus.
- **It walks you through it.** For anything that takes several steps, Goo says
  the first one, marks it, and *waits*. When the screen changes, it moves on.
  Say "next", "stop", or "say that again" whenever you like.
- **More later.** Goo Pro, a paid build that comes later, hands real work to
  background Claude Code agents. It is not part of this repository.
- **It types for you.** Hold **⌃⌥⇧** to dictate into whatever app you are in.
- **It lives in the notch.** Nothing is drawn while Goo is idle. When it is
  working, a slim strip appears beside the notch; point at it to see what Goo
  is hearing and saying, click it to open the Goo window.

## Private by design

| | |
|---|---|
| **Your voice stays on your Mac** | Speech is recognised on-device. Nothing is recorded unless you are holding the key. |
| **A natural voice, offline** | The optional Kokoro neural voice runs locally — no per-word cost, nothing sent anywhere. |
| **Pictures only when needed** | A question that cannot be about the screen is answered without a screenshot. The last forty pictures are kept, and the dashboard tells you so. |

## Free with Claude Pro

Goo's brain is the Claude Code CLI on your existing Claude account. There is no
API key anywhere in this project, and no plan to buy. Prefer to keep everything
local? Point it at Ollama, LM Studio or anything else that speaks the OpenAI
chat shape.

## One look, built on Apple's design system

One mark — two drops of goo, a big one and a small one up and to the right —
is the app icon, the menu bar item and the orb. The orb is those drops come to
life: droplets drift in while Goo listens, the small drop circles while it
thinks, buds off on each word while it speaks, and flies out to point. It
takes your Mac's accent colour, follows Reduce Motion, Increase Contrast and
Reduce Transparency, and never borrows the orange and green macOS uses for its
microphone and camera indicators. On macOS 26 and later the app icon is a
layered Icon Composer icon, so the Dark, Clear and Tinted looks work.

---

# Under the hood

Everything below is for people building Goo from source, or curious about how
it works.


## What it costs

Nothing beyond the subscription you already have.

| piece  | provider                                   | cost |
| ------ | ------------------------------------------ | ---- |
| brain  | Claude Code CLI on your Claude Pro account | included in the subscription |
| ears   | `SFSpeechRecognizer`, on-device            | free, offline, no audio leaves the Mac |
| voice  | Kokoro (local, optional) or `AVSpeechSynthesizer` | free, offline |
| eyes   | ScreenCaptureKit + the accessibility API   | free |

There is no API key anywhere in this project. Requests count against normal
Claude Code subscription usage limits.

## Requirements

- macOS 14 or later
- Xcode 26, or its command line tools, to build. The app runs on macOS 14.
- Claude Code, signed in:
  ```sh
  npm install -g @anthropic-ai/claude-code
  claude          # sign in with your Claude account
  claude auth status --text
  ```

## Build and run

```sh
./Scripts/bundle.sh
open build/Goo.app
```

Goo has no Dock icon until you open its window. On a Mac with a notch it
lives in the notch; on a Mac without one — or on a second display — it puts
its two-drop mark in the menu bar.
On first launch, setup walks through one page at a time: hearing you, seeing
the screen (then a restart, which setup resumes after), Claude, an optional
voice, and a first question to try it. It asks for four permissions:

| permission         | why |
| ------------------ | --- |
| Accessibility      | see the hotkey held anywhere, and read the buttons in the app you are using |
| Microphone         | hear you |
| Speech Recognition | transcribe on-device |
| Screen Recording   | see the screen you are asking about |

An ad-hoc signature ties those grants to the exact binary, so a rebuild asks
again. To keep them, make a self-signed code-signing certificate in Keychain
Access and build with it:

```sh
CODESIGN_IDENTITY="Goo Dev" ./Scripts/bundle.sh
```

## How a turn works

```
hold ⌃⌥ ──▶ AVAudioEngine ──▶ SFSpeechRecognizer (on-device)
release  ──▶ ScreenCaptureKit shot + accessibility element list
         ──▶ persistent `claude -p --input-format stream-json`
         ──▶ streamed deltas ─┬─ <point> / <mark> tags ──▶ overlay
                              └─ prose ──────────────────▶ speech
```

Some turns skip the picture. See **What it does not photograph**.

The Claude Code process is kept alive between questions. That is the whole
latency trick: a cold `claude -p` takes about five seconds to answer, a warm
session about one.

The screenshot is sent as an inline base64 image block rather than written to
disk for the `Read` tool, which saves a second model turn. It is JPEG at 1100
points wide — around 134KB, where the same window was 602KB as PNG, and every
one of those bytes sat between you finishing an action and Goo saying anything.

Alongside the picture, Goo sends what it can read of the screen:

- the focused window's controls, pruned to named, actionable ones, **positioned
  in the picture** rather than on the screen. One space, and it is the only one
  the model can see — told a button is at 460,340 while looking at a picture
  where it is plainly at 220,220, a model has to choose which to believe, and
  half the time it believes its eyes;
- the menu bar, and any open menu, with keyboard shortcuts. Goo would rather
  tell you that Export is ⇧⌘E than walk you through three menus;
- controls that exist but have scrolled out of view, named without positions,
  so Goo can say where to scroll instead of saying it cannot find them;
- the titles of the app's other windows, so "it's in your other window" is
  something Goo can say;
- the task, if there is one: what you asked for, and the steps already given.

The markers come back as `<point x="…" y="…" label="…">` and are stripped
before anything reaches the synthesizer. The label wins over the coordinates —
it is copied from the list Goo supplied, where the numbers are retyped, and
retyping is where digits go missing — so the marker is snapped back onto the
control the model named.

## What it does not photograph

A picture costs roughly 1,500 tokens, paid once to send and again on every
later turn of the conversation that re-reads it — with the coding agent's
scaffolding switched off, it is most of what a turn spends. So a question that
provably cannot be about the screen is answered without one: the time
somewhere, the weather, a thank-you, somebody saying they are fine.

It errs towards looking, because the two mistakes are not symmetrical. A
picture nobody needed is an overpayment; a picture that was needed and withheld
is Goo answering confidently about a screen it never saw.

The rule withheld a picture exactly **zero** times in its first two hundred
turns, and the rule was not why. One of the four guards that override it was a
constant — "following along" meant "has a budget left", and a fresh budget is a
full one — so the override was always true. `screenshotWanted` is now recorded
beside `screenshotSent`, which is what makes the two distinguishable at all: a
turn where they disagree is a guard overruling the rule, and says so.

A follow-up asked with the screen exactly as it was does not send the same
picture twice. Goo keeps a tiny gray copy of the last picture it sent and,
when the next one matches it, the controls it can read are the same, it is the
same conversation and the same window, and the question is not asking to be
shown how, the model is told it is looking at the same picture rather than sent
it again. Any doubt sends it. One picture stands in for three turns at most, or
five minutes. The change test is Freefall's. It is in Settings ▸ Model as
**Send a picture only when the screen changed**.

Goo keeps the **last forty pictures** in `~/Library/Application Support/Goo/shots`,
pruned as new ones arrive. The dashboard says so, along with what went up on
each turn.

## Marks

The model can outline an area rather than a spot — `<mark shape="box" …>` — and
label several things at once. Marks written back to back are one numbered set;
a sentence between two of them is a walkthrough, paced one step at a time.
Where a mark lands on a control the accessibility tree knows, that element's
bounds are used; only when it lands on nothing are the model's own extents
used, which is what a video editor's canvas needs.

## Layout

```
Sources/GooCore     8,000 lines, 61 files: stream-json codec, backends, prompt,
                      segment filter, guidance, task ledger, point snapping,
                      capture decision, menu memory, orb geometry, echo path
Sources/Goo         13,900 lines, 46 files: hotkeys, mic, screen, AX scanner,
                      orb, notch panel, dashboard, speech
Tests/GooCoreTests  604 tests, everything that needs no hardware
Scripts/bundle.sh     assembles and signs Goo.app
Scripts/check         swift build and swift test in one, so a diff to the app
                        target is not passed off as green by the tests alone
```

```sh
Scripts/check                 # swift build && swift test — see below
```
If you want to change Goo, start with [CONTRIBUTING.md](CONTRIBUTING.md).

`swift test` on its own compiles `GooCore` and `GooCoreTests` and stops
there — the `Goo` executable target, roughly 17,400 lines, is not built by
it. A change that breaks `AppDelegate`, `SpeechInput`, `AudioRoute` or a
harness therefore passes the test count clean, and the app fails to build
only when a person does. `Scripts/check` runs `swift build` first for that
reason; the test count is what it says it is and no more.

CI (`.github/workflows/check.yml`) runs it on macOS 26 for every pull
request and every push to `main`, and shellchecks `Scripts/`.

## The Goo window, and Settings

Click the notch, or choose `Open Goo…` from its right-click menu or the menu
bar (⌘D while the menu is open).

The sidebar lists the conversations themselves, grouped Today, Yesterday,
Previous 7 Days and Earlier; search sits at its top. Pick one to see it on
the right:

- **A conversation** — every turn with its screenshot, the app you were in,
  what Goo heard, what it said and what it pointed at. Select a turn and the
  inspector (⌘I) shows the record: what was sent, time to first word, tokens
  read and written, and the exact coordinates of every mark. **New
  Conversation** is ⌘N.

Select one or more in the sidebar and press Delete, or right-click, to delete
conversations.

**Settings** is the last section of the same sidebar (⌘, or `Settings…` in
the menus opens it there):

| pane | what is in it |
| ---- | ------------- |
| General | talk chord, pointer companion, moving the real pointer, "click it", walkthroughs, open at login |
| Voice | natural or macOS voice, voice and preview, speaking rate, stop when I talk |
| Model | Claude Code or an OpenAI-compatible endpoint, model, effort, answer length, what Goo sees |
| Privacy | permissions, what Goo keeps on disk and Delete History, private apps cut out of every picture |
| Advanced | session state and id, median first token, controls in view, restart |

Transcripts live in `~/Library/Application Support/Goo/transcript.json`,
capped at the newest 200 turns; thumbnails are pruned to the newest 40.

## Pointing, and walking you through

When Goo names something on screen it emits a target marker. The orb leaves
your cursor, flies to that element on a spring, and rings it once on arrival
while a label names it. **Your own pointer is not touched.** Moving the
real cursor is available in Settings ▸ General, off by default — the orb says the
same thing without taking the mouse out of your hand.

When something takes several actions, Goo does not recite them. It speaks the
first step, marks it, and then **waits**. A watcher samples the frontmost
window and its controls; when the screen actually changes, the next step is
spoken and marked. Saying "next", "okay" or "got it" advances it too, without
costing a round trip to the model.

The model is told to stop at the step that opens a menu it cannot see into,
rather than inventing coordinates for what comes after — so a walkthrough
proceeds as far as the screen allows and then picks up from the new view. Menus
are the case this was written for: their items only have real positions once
the menu is open, which is exactly when Goo looks again.

Saying **"stop"**, "never mind" or "that's all" ends it — locally, without a
round trip, so the watcher actually stops rather than Goo saying "okay,
stopping" and carrying on. **"Say that again"** repeats the last answer word
for word, because speech has no scrollback and asking the model to repeat gets
a paraphrase. And if you have turned it on in settings, **"click it"** presses
the control Goo just marked — only that one, only on those words, and it tells
you when a control will not take a press rather than claiming it did.

Interrupting is not starting over. Cutting in with "wait, which one is the
export button?" keeps the task and the steps already given; it is recorded as
an aside, not a new goal.

Some things are not questions at all. **"Scroll down"**, "a little more",
"page up", "next tab", "zoom in", "open Safari" are done on the spot, with no
round trip and no picture. In a browser, "go back", "reload", "find on this
page" and "new tab" work too, and only there, because the same keys reply to
mail in Mail and run the build in Xcode. "Press command shift T" and "undo"
change things rather than move the view, so they wait on the same setting as
"click it", and Goo will not quit, close or delete anything for you whatever
the settings say. Anything longer, like "scroll down to the comments", goes to
the model as before, and so does everything while a private app is in front.
It is in Settings ▸ General as **Do simple commands without asking Claude**.
The grammar is adapted from [Freefall](https://github.com/walidboulanouar/freefall);
see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## One conversation, not a pile of questions

Holding the hotkey again continues the same conversation; Goo remembers what
you already said, because every turn feeds the same live Claude Code process.

It does start over on its own after twenty-four turns, but only in a gap —
never mid-task, never with the watcher armed. Every turn carries a screenshot
and stays in context for the rest of the session, so a long conversation costs
more, answers slower, and follows its instructions less well: in one recorded
session the `<next>` tag appeared on six of the first twenty turns and none of
the following thirty-seven. Nothing worth keeping is lost, because what you are
doing is in the picture and what you are trying to achieve is in the task
ledger sent with every turn. **New Conversation** in the menu bar (or the button
above the transcript) is the only thing that starts a fresh thread — it clears
the log grouping and restarts the session so the model forgets too.

## The pointer companion

A small orb rides just below and right of your cursor: Goo's two drops, drawn
as liquid — a soft gel shading, a highlight, and a surface that ripples
faintly while your voice or Goo's is in it. A halo in the window background
colour, light in Light Mode and dark in Dark Mode, keeps the drops off
whatever they cross. They take the Mac's accent colour, and recolour the
moment you change it in System Settings.

By default it is always there, because an orb that disappears the moment Goo
has nothing to do looks exactly like one belonging to an app that has died.
Idle is a softer wash of the accent, not a grey blob. Settings › General ›
Pointing › Show it switches to *Only when I call Goo*: then it appears on the
chord, stays through the turn and any walkthrough, and fades a couple of
seconds after.

It is one colour, and the shape says the state, so a grayscale recording of a
turn still reads:

| state | what the drops do |
|---|---|
| resting | the big drop alone, dim and still |
| following | the icon: the small drop apart from the big one, ready to leave |
| listening | droplets drift in from the lower left and are taken up; the big drop swells with your voice |
| thinking | the small drop goes round the big one, touching it twice a lap |
| speaking | droplets bud off toward the upper right, one on each word |
| pointing | the small drop flies to the target, lands with one ripple, and flies home after the hold |

It is never orange or green. On a Mac those already mean the microphone and the
camera are in use, and orange against green is the pair a deuteranope cannot
tell apart.

It keeps out of the way where a drop beside the pointer would be a problem:

- never over a **private app**, whose windows are also cut out of every
  picture — a drop hovering over a password would be a tell;
- not over **full-screen video or slides** while idle (full-screen coding is
  fine), nor over a **presenting app** — Keynote, PowerPoint, Zoom, Teams and
  Webex by default, editable in Settings › General;
- gone until you next call Goo after **⌥-click**ing it, pressing **⌃⌥⌘O**, or
  choosing *Hide the Orb* from the menu bar or the notch.

Calling Goo brings it back over full screen and presenting apps, because an
orb that vanished the moment you pressed the chord would look like Goo had not
heard. Nothing brings it over a private app.

It honours **Reduce Motion** (each state keeps its shape but holds still:
nothing drifts, orbits, buds or ripples, and the pointing drop fades out and
in at the target instead of flying), **Increase Contrast** (a fully opaque
halo and no faint states) and **Reduce Transparency** (nothing about it is
see-through). A change to any of the three applies at once. It is drawn at the
display's own refresh rate, and its motion is springs defined in seconds
(`OrbSpring`), so it feels the same at 60 and 120 Hz. `Goo --orbfilm <file>`
renders every state's motion as a contact sheet, and `--orbsnap` photographs
the orb on light, dark and busy backgrounds.

It is deliberately wordless. An earlier version carried a caption panel, which
amounted to a box of text permanently parked next to whatever you were trying
to read. State is carried by form and motion instead, so it answers "is it
listening?" at a glance and then gets out of the way. The words live in the
dashboard, and in the voice.

The menu bar item and the notch strip carry the same two drops, drawn from one
definition (`GooMark`) with the same choreography: droplets merge in while Goo
listens, the small drop orbits while it thinks, buds off while it speaks, and
the mark is otherwise still.

## The neural voice

Goo speaks through **Kokoro**, a local neural model, when it is installed.
The setup window has an **Install in Terminal…** button for it; from a
checkout, the same script runs directly:

```sh
./Scripts/install-tts.sh
```

It runs entirely offline. Nothing about the voice leaves the Mac, and there is
no per-word cost. The install lands in
`~/Library/Application Support/Goo/tts` — about 500MB, removable by deleting
that one directory — and is opt-in for that reason.

The reason it exists: `AVSpeechSynthesizer` cannot vary stress within a phrase
at any setting. Every prosody trick eventually hits that ceiling, and the flat,
evenly-weighted delivery is what reads as synthetic. Kokoro varies stress on
its own, so Goo does almost nothing to its output beyond normalizing the text
and setting a speed.

A worker process keeps the model loaded and is warmed at launch, so no question
waits for it. Sentences are synthesized while the previous one is still
playing, and the first clip of an answer is cut short at its first comma so
audio starts sooner. Measured: **1.37s to first word**, seamless after that.
Roughly 0.35s of synthesis per sentence, against 1–3s of audio.

Settings ▸ Voice switches between it and the system voice, and previews any of
the thirteen bundled voices. Default is `af_heart`.

```sh
/Applications/Goo.app/Contents/MacOS/Goo --neuraltest
```

## Sounding less like a robot

These notes apply to the system-voice engine, which is the fallback when the
neural model is not installed.

macOS ships only `super-compact` voices. They are the buzzy ones, and they are
why the default sounds synthetic. The good voices are **free**, they are just
not pre-installed:

> System Settings › Accessibility › Spoken Content › System Voice › Manage
> Voices → download an English voice marked **Premium** (Ava, Zoe, and Evan are
> the best of them), then pick it in Goo's Settings ▸ Voice.

Goo puts a "Get a natural voice (free)…" item in the menu bar until one is
installed. On top of the voice itself, answers are rewritten before they are
spoken — markup stripped, abbreviations expanded, file paths reduced to their
last component — and each sentence gets a pause sized to its punctuation, so
answers breathe instead of running together.

## Checking it without a microphone

Flags on the bundled binary exercise the halves of the loop separately:

```sh
./build/Goo.app/Contents/MacOS/Goo --selftest "what am I looking at?"
./build/Goo.app/Contents/MacOS/Goo --prompttest Obsidian
./build/Goo.app/Contents/MacOS/Goo --axtest Obsidian
./build/Goo.app/Contents/MacOS/Goo --timetest Obsidian
./build/Goo.app/Contents/MacOS/Goo --pointtest 700 450 "Save button"
./build/Goo.app/Contents/MacOS/Goo --presstest Finder "list view"
./build/Goo.app/Contents/MacOS/Goo --openaitest localhost:11434 llava
./build/Goo.app/Contents/MacOS/Goo --hudtest
```

`--liveask` runs the **real app** rather than a piece of it, which is the
distinction that matters when the question is whether something works:

```sh
./build/Goo.app/Contents/MacOS/Goo --liveask "mark the close and minimise buttons"
```

It asks one real question through the real app, photographs any marks it
draws, and reads the app's own `marks buffered` rows back out of the unified
log — a measurement nothing had ever produced until it existed.

**It speaks out loud and takes the hotkeys.** Quit a running `Goo.app` first,
or two copies answer at once. It does not run anywhere without a screen, which
rules out a cloud machine.
`--selftest` runs a real turn and prints the screenshot size, how many
accessibility elements were readable, time to first token, and what Goo would
have said.

The three that take an application name answer the questions that actually come
up. `--prompttest` prints the whole briefing the model receives, which is where
most surprising behaviour turns out to live. `--axtest` lists what Goo can point
at there, which is the answer to "why will it not point at anything" — some
windows genuinely expose nothing. `--timetest` breaks the wait into its parts,
so a latency complaint can be aimed at the right one; on this machine the
accessibility walk is 55ms, menus 27ms, and the screenshot 30ms at 134KB, which
means the wait is the round trip and not the parts Goo controls.

`--presstest` presses one control and reports whether it took, so the most
consequential thing Goo does is not first exercised by somebody asking it to.
`--openaitest` sends one turn to any endpoint speaking the OpenAI chat shape.

Run them from the bundle, not from `swift run`. Two limits are worth
stating together, because either can turn a harness quietly unlike what the
app does — with nothing on screen to say so:

- **Different settings.** An unbundled binary reads its own `UserDefaults`
  domain (usually `Goo`), not the installed app's `com.goo.assistant`, and so
  sees the registered defaults with none of what the user set — the model, the
  effort, `leanSystemPrompt`, `disableTools`, the orb scale, the
  screenshot scope, all of them. A latency or token-cost figure from that
  is a figure about a configuration nobody uses.
- **No screen.** A process launched from a terminal is attributed to that
  terminal for permissions. Screen Recording is granted to
  `/Applications/Goo.app`, so a binary spawned from a shell without the same
  grant captures nothing and reports `picture: none` — which reads like the
  screenshot rule withholding a picture, and is not.

Every harness that runs a real turn — `--selftest`, `--marktest`, `--liveask`,
`--guidetest` — now prints a `harness:` line beside its `backend:` one, saying
which domain it is reading and whether it can capture, so both limits are
visible in the output rather than costing an hour to guess at.

## Living with your own Claude Code setup

The talk session runs on the same CLI as your normal Claude Code work, so by
default it inherits everything: MCP servers, skills, and — the one that
actually ruins it — your session-start hooks. A house style meant for reading
code comes out of the speakers. Recorded from a real run before this was
fixed:

> Command N open new Finder window, works from anywhere, no menu click need.

Three flags deal with it. `--strict-mcp-config` and `--disable-slash-commands`
drop MCP servers and skills, which also cut cold start-up from about five
seconds to under three. `--setting-sources ""` loads none of your settings
files, and hooks live in settings — so the hook does not run for the talk
session at all.

That last one matters because the turn reminder was never going to win. A
hook's text arrives inside the conversation, where it sits closer to the
model's attention than any instruction of ours, and asking politely for
complete sentences at the end of every turn is bringing an argument to a
knife fight.

Subscription auth is untouched by it, which is the part worth knowing: `--bare`
also skips hooks but skips the keychain read that authentication depends on,
and a private `CLAUDE_CONFIG_DIR` fails outright. `--setting-sources` is
narrower and leaves credentials alone.


## Choosing who answers

Claude Code is the default and the reason Goo exists: it runs on a subscription
you already have, with no key to paste anywhere. Settings ▸ Model also takes any
endpoint speaking the OpenAI chat shape, which covers Ollama, LM Studio and
llama.cpp as well as the hosted ones — for anyone who would rather nothing left
their machine, or who already pays for something else. Give it an address and a
model name; a key, if the endpoint wants one, is read from a file rather than
stored in preferences.

Everything above that boundary — the guidance loop, the task ledger, the marker
protocol — is about screens and tasks and does not know which backend it got.

## Sending it to somebody

Signed builds are published at
[goo-releases](https://github.com/achyuta0001/goo-releases/releases/latest),
with a one-line install:

```sh
curl -fsSL https://github.com/achyuta0001/goo-releases/releases/latest/download/install.sh | bash
```
## Known limits

- Pointing is an inline text protocol, not a real tool call. A local MCP server
  would be sturdier.
- Goo points at things. It will press the control it just marked if you say
  "click it" and you have turned that on in settings, but it never decides to
  on its own, and plenty of controls will not take an accessibility press.
- Menu items can only be pointed at once their menu is open; until then Goo
  knows their names and shortcuts but not where they are, which is why it
  prefers to tell you the shortcut.
- One display at a time: the screenshot follows the mouse.
- A Bluetooth headset that is also the output is a rough ride. Opening its
  microphone forces the device into its hands-free profile, which moves the
  system volume and puts the slider on screen. Goo no longer enables echo
  cancellation on headphones — it is bought for speakers feeding a microphone
  and costs a volume write to start — but the profile switch happens on the
  microphone opening at all, and that is not fixed. Setting the input to the
  built-in microphone avoids it.
- Marks written back to back cost nothing to buffer — 23ms measured — but a
  mark paced between sentences waits for the next chunk of prose, which
  measured **942ms** on a real answer, past the 400ms the design set as the
  point to reconsider.

## Licence

MIT. See [LICENSE](LICENSE).
