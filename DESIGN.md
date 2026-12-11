---
name: Herdly
description: A black notch instrument for macOS, read in one glance - one sprite, one task name, one count.
platform: macos
colors:
  ground: "#000000"
  ink: "#e6e6e6"
  text: "#8f8f8f"
  dim: "#787878"
  well: "#2a2a2a"
  sprite: "#22c55e"
  sprite-light: "#4cdc80"
  usage-codex: "#3b82f6"
  usage-claude: "#d97757"
  failure: "#3a1d1d"
  state-red: "#f87171"
  state-amber: "#fbbf24"
  state-gray: "#8f8f8f"
  state-green: "#4ade80"
  open-row: "#1a1a1a"
  hover-row: "#1c1c1c"
  seam: "rgba(255, 255, 255, 0.08)"
typography:
  title:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "12pt"
    fontWeight: 600
  label:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "12pt"
    fontWeight: 400
  body:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "11pt"
    fontWeight: 400
  count:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "11pt"
    fontWeight: 500
    fontFeature: "tnum"
  caption:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "10pt"
    fontWeight: 400
rounded:
  badge: "4pt"
  control: "5pt"
  focus: "6pt"
  ear: "8pt"
  corner: "18pt"
spacing:
  hair: "3pt"
  xs: "4pt"
  sm: "6pt"
  md: "8pt"
  row: "10pt"
  seam: "12pt"
  stack: "14pt"
  inset: "16pt"
  name: "18pt"
components:
  strip:
    backgroundColor: "{colors.ground}"
    textColor: "{colors.text}"
    typography: "{typography.label}"
    height: "40pt"
    padding: "0 16pt"
  badge:
    backgroundColor: "{colors.well}"
    textColor: "{colors.ink}"
    typography: "{typography.count}"
    rounded: "{rounded.badge}"
    padding: "0 2pt"
    size: "16pt"
  badge-named:
    backgroundColor: "{colors.well}"
    textColor: "{colors.ink}"
    typography: "{typography.count}"
    rounded: "{rounded.badge}"
    padding: "0 4pt"
    size: "16pt"
  button-notch:
    backgroundColor: "{colors.well}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.control}"
    padding: "4pt 8pt"
  button-notch-emphasized:
    backgroundColor: "{colors.well}"
    textColor: "{colors.ink}"
    typography: "{typography.title}"
    rounded: "{rounded.control}"
    padding: "4pt 8pt"
  button-notch-pressed:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.ground}"
  button-notch-disabled:
    backgroundColor: "{colors.well}"
    textColor: "{colors.dim}"
  option-notch:
    backgroundColor: "{colors.well}"
    textColor: "{colors.ink}"
    digitColor: "the session's sprite highlight"
    typography: "{typography.body}"
    rounded: "{rounded.control}"
    padding: "4pt 8pt"
  option-notch-chosen:
    backgroundColor: "the session's sprite body"
    textColor: "{colors.ground}"
    fontWeight: 600
  row-title:
    textColor: "{colors.ink}"
    typography: "{typography.title}"
  seconds-left:
    backgroundColor: "{colors.well}"
    textColor: "{colors.ink}"
    typography: "10pt 600"
    rounded: "{rounded.badge}"
    padding: "1pt 6pt"
  failed-word:
    backgroundColor: "{colors.failure}"
    textColor: "{colors.ink}"
    typography: "{typography.caption}"
    rounded: "{rounded.badge}"
    padding: "1pt 6pt"
  more-rows:
    backgroundColor: "{colors.well}"
    textColor: "{colors.text}"
    typography: "{typography.caption}"
    rounded: "{rounded.badge}"
    padding: "1pt 6pt"
  row-session:
    textColor: "{colors.dim}"
    typography: "{typography.body}"
---

# Design System: Herdly

Paper file names, artboard IDs and decision numbers (D1, D2, …) cited here refer to the maintainer's private design files. The text in this document is authoritative.

## Overview

**Creative North Star: "The Instrument in the Housing"**

Herdly has two designed surfaces. The notch panel, described in most of this document, is the instrument. The Settings window, described in its own section near the end, is a native macOS window where the user tunes that instrument. The notch panel is a single pure-black shape that grows out of the bottom of the macOS menu bar as if it were part of the camera housing. It is read the way a gauge is read. Three readings sit on one line: an 8-bit sprite in its session's color, the animal the user chose, that steps while Codex is working, the name of the task in a gray monospaced face, and a dark-gray count of items that need the user. Everything else lives one hover away and is drawn from the same three materials: black ground, gray type in a single monospaced family, and dark wells for anything pressable. The one exception is the opened running row, which sits on its own #1a1a1a ground (#319, F3, agreed 2026-10-21).

The world is deliberately austere. Color belongs to each session's mark alone: each session has one of six colors, chosen from its identifier so it stays with the session, and its mark is the sprite: one animal, chosen by the user, drawn for every session. There is one typeface, the system monospaced face at 10 to 12 points; question cards are the one exception and use bundled JetBrains Mono (see [Question cards](#question-cards--paper-redesign)). Depth is not a shadow; the panel has no window shadow at all, because a shadow rim would outline the shape and break its fusion with the menu bar. The only edge inside the panel is a one-point seam at eight percent white between the strip and the open queue. Motion is a reading, not an ornament: the sprite's two-frame step is the working signal, the frame resize is a short ease-out, and Reduce Motion replaces the step with a slow breathe and removes the resize animation entirely.

This is not the glossy dynamic island. It refuses glow, gradient, glass, the pulsing dot, and the spring bounce. It also refuses pictorial chrome: no glyph icons, no logo, no wordmark. The sprite is the one picture in the system.

The instrument is configurable within those materials. In Settings the user chooses:
- what the strip shows: the left wing, a center label on external displays, and the usage limits;
- the sprite drawn for every session (Sheep, Critter, Sheepdog, Cow, or Blob);
- how wide the open panel is (Standard, Wide, Extra wide);
- how the open queue is sorted and grouped;
- when completions move to "Earlier".

Every display shares one set of choices. Every option is drawn from the same black ground, gray ladder, wells, and session colors. An option may change what is shown, but never adds a new material: no glow, no fade-pulse, no gradient. The defaults are the instrument described here: sprites and count, the Sheep sprite, both usage windows for each agent, standard panel width, "By need" order, no grouping, "repo @ branch" after each name, Earlier after 5 minutes.

**Key Characteristics:**
- One black shape fused to the menu bar: flat top, concave 8pt ears, deep 18pt bottom radii, no window shadow
- One monospaced face (SF Mono via the system monospaced design) at 10, 11, and 12pt, except question cards, which use bundled JetBrains Mono; semibold only for titles and the emphasized action
- Six session colors, each a sprite body and its lighter highlight, green first; every other value is a gray on black, except the fills of the strip's usage rings, which name their source, and the dark red well behind "Failed"
- Dark-gray wells (#2a2a2a) for the badge and every control; a pressed control inverts to light ink with black text
- Dense, left-aligned rows separated by whitespace, not lines; the single seam is the only rule drawn
- Motion carries meaning: a 0.5 s sprite step means working, a 0.18 s ease-out resize means the panel changed size

## Colors

An achromatic ladder on pure black with six session colors, reserved for the sprite, two source hues reserved for the fills of the strip's usage rings, and four state tones reserved for a finished row's work status words.

### Primary
- **Sprite Green** (`{colors.sprite}`): the sprite's body cells for the first session color. Session colors are the only chroma outside the usage rings and state words; a session's color appears in the strip, and again at the head of its row in the open queue.
- **Sprite Highlight** (`{colors.sprite-light}`): the highlight cells (ears, eyes, faces, and markings) for the first session color. A lighter tone that gives each small bitmap its read at two points per cell.
- **Session colors** (`NotchStyle.spriteColors`): six body and highlight pairs, in order green (above), blue (#3b82f6 / #60a5fa), amber (#f59e0b / #fbbf24), pink (#ec4899 / #f472b6), violet (#a78bfa / #c4b5fd), and cyan (#06b6d4 / #22d3ee). Each session keeps one color chosen from its identifier (`AgentStripSummary.preferredColor`). A selected question option uses its session's body color.

### Usage
- **Codex Blue** (`{colors.usage-codex}`): the fill of Codex's usage ring (`NotchStyle.codexUsage`), and nothing else.
- **Claude Orange** (`{colors.usage-claude}`): the fill of Claude's usage ring (`NotchStyle.claudeUsage`), and nothing else.

### Failure
- **Failure Well** (`{colors.failure}`): the well behind a queue row's "Failed" (`NotchStyle.failure`), and nothing else. Red marks only failures (D14, agreed 2026-10-21, #314), and the state words below; Handed back, Waiting, and Status unknown stay on the gray ladder.

### Work status
A finished row's state words and a quiet working row's "quiet" (#419), and nothing else (#418, Paper journey board "I", frames "R3 · State first" and "B + A2", agreed 2026-11-13). Each holds at least 4.5:1 on black. The pull request, repository and branch after the words stay dim.
- **State Red** (`{colors.state-red}`, `NotchStyle.stateRed`): "checks failing" and "conflict".
- **State Amber** (`{colors.state-amber}`, `NotchStyle.stateAmber`): "uncommitted" and "not pushed", and a working row's "quiet" (#419).
- **State Gray** (`{colors.state-gray}`, `NotchStyle.stateGray`): "checks running". The same value as Text, kept as its own token so the four states change together.
- **State Green** (`{colors.state-green}`, `NotchStyle.stateGreen`): "checks passed" and "merged".

### Neutral
- **Ground** (`{colors.ground}`): the panel itself, pure black so it fuses with the menu bar and the camera housing. Also the text color of a pressed control.
- **Ink** (`{colors.ink}`): row titles, badge digits, control labels, the focus ring, and the fill of a pressed control. The brightest gray; reserved for what must be read first.
- **Text** (`{colors.text}`): the task name in the strip, detail values, and explanatory sentences. The reading gray.
- **Dim** (`{colors.dim}`): session labels, row ages, the row header's place (all but a finished row's state words and a working row's "quiet"), a row's plain exception word, queue section names, an approval card's action word and directory line, the keyboard hint, and the label of a disabled control. Holds 4.7:1 on black, so tertiary never drops below legibility.
- **Well** (`{colors.well}`): the badge and every control at rest, a live approval's "Ns left", a section's "+N more", and every cell of the unlit sprite. The only surface tone other than black, except the open running row's ground below.
- **Open Row** (`{colors.open-row}`): the ground of the one running row opened in place (`NotchStyle.openRow`), and nothing else (#319, F3, agreed 2026-10-21). It sits between black and the well, so the wells on it still read as pressable; it carries no text of its own and is not a step on the gray ladder.
- **Hover Row** (`{colors.hover-row}`): the ground behind an open-queue row that opens as a card while the pointer is over it (`NotchStyle.hoverRow`), and nothing else (#320). Like the open row it carries no text of its own and is not a step on the gray ladder.
- **Seam** (`{colors.seam}`): a one-point line between the strip and the open queue. White at eight percent is the only edge drawn inside the panel.

### Named Rules
**The One Color Rule.** A session's colour belongs to its mark, the sprite. The mark lends it to exactly one other place: the answer options of that session's question, where the digit is drawn in the session's highlight and the option the user chose fills with the session's body colour under black text. The exceptions are the "Failed" well (see Failure), a finished row's work status words and a quiet working row's "quiet" (see Work status; #418 amends this rule and D14, #419 adds "quiet"), and the usage rings in the strip: each ring's fill carries a fixed source hue, Codex blue (#3b82f6) and Claude orange (#d97757), so the two subscriptions read apart at a glance; their tracks stay well gray and their numbers ink and dim. No badge, title, focus ring, or other control carries hue; every other state is spoken through motion and gray. The state tones never colour the session's mark, name, or anything but those words, and the words always say the state, so colour is never the only signal. A question row is headed by its session's standing sprite so the colour on the options reads as "this session", never as a category. The sprites in an opened working row's subagent switcher (#397) are that same mark at two-thirds size, not a new use of the colour: each is the session's sprite naming one of its subagents, and the selected well draws it black like its label.

**The Gray Ladder Rule.** Emphasis moves down four fixed steps: ink for what is read first, text for what is read, dim for what is there if needed, well for what is pressable. Do not add a fifth gray. The open running row's ground (#1a1a1a) and a card row's hover ground (#1c1c1c, #320) are the surface exceptions and never color text or a control (#319, F3, agreed 2026-10-21).

## Typography

**Display Font:** none. There is no display face.
**Body Font:** SF Mono (the system monospaced design, `.system(design: .monospaced)`)
**Label/Mono Font:** same family; the whole system is monospaced. Question cards use bundled JetBrains Mono instead ([Question cards](#question-cards--paper-redesign)).

**Character:** One typeface at three sizes. The monospaced face makes the strip read like an instrument readout and lets commands and label columns align as a grid without rules. Weight, not size, carries hierarchy: 12pt semibold for a row title, 12pt regular for the task name, 11pt for everything the user reads or presses, 10pt for the single keyboard hint.

### Hierarchy
- **Title** (600, 12pt): row titles in the open queue (the session's name on every row), the test-notification heading. Ink.
- **Label** (400, 12pt): the task name in the collapsed strip. Text gray; single line, tail-truncated. The only truncation in the system.
- **Body** (400, 11pt): detail values, explanatory sentences, session labels, control labels, the disclosure title. Text gray for values, dim for labels and session identifiers. Wraps in full.
- **Count** (500, 11pt, tabular digits): the badge number.
- **Caption** (400, 10pt): the keyboard hint at the foot of the full queue, group and section headings, a row's exception word, and "+N more". Dim, except that a section's count is 600 in text gray, the queue's "Ns left" is 600 in ink (the card's only for its last five seconds), the card's "Approve" kind pill is 600 in ink, "Failed" is ink on its red well, and "+N more" is text gray.

### Named Rules
**The One Face Rule.** Every glyph on the panel is the system monospaced face, except on question cards, which use bundled JetBrains Mono and fall back to the system monospaced face if it fails to load (`QuestionCardStyle`). No other family, no display face, no proportional fallback for prose.

**The Wrap, Never Truncate Rule.** Commands and reasons wrap in full inside the open queue; nothing is cut with an ellipsis. The strip's task name is the sole exception, and it is one line by definition.

**Spotlight detail.** An automatically opened notification is a single-item glance-and-act surface, not the queue. Its title and session label establish what happened and where. An approval request reads top to bottom rather than as a field table: Codex's ask (its reason, or a `description`/`justification` it put in its tool input) as a 12pt regular line in ink; then the action as a dim word leading the command in ink, wrapped in full; then a dim line naming the task (when the session label does not already) and "in" the working directory, with the home folder shortened to `~` and the full path on hover, Copy Path, and VoiceOver; then where the request stands and its controls. The raw request sits behind "Show full request" only when it holds something the card does not already show.

**Approval card** (#320, D7, D8, D9; agreed 2026-10-21). One body for the spotlight and the clicked card, Codex and Claude alike; a Claude request reads from its own details, placed in the session's directory. The header is the row header with the kind after the place: "Approve" in a well pill (10pt semibold ink, 4pt corners, 6pt by 1pt padding) while the request can be decided here (none for a request decided only in the agent: a desktop request, or a Claude request without a live helper), the plain dim "Handed back" once handed back, then the source in 10pt dim ("CLI", "Desktop", "Claude"), then the age lane. Queue rows keep D17 and show neither. The body is inset to the title (24pt, past the sprite slot), 6pt from the right, 2pt below the header, its parts 10pt apart: the ask in 12pt regular ink at a 17pt line height, wrapping, left out when absent; the action as a dim 11pt word, 8pt before the full command in 11pt ink at a 14pt line height, never shortened, in a box capped at six lines (84pt) that scrolls when longer, with "Show full command" under it to lift the cap (a command that fits has no disclosure); the dim "in ~/…" line; "Show full request" when it adds detail; then the countdown row: a full-width 2pt bar (well track, ink fill as long as the share of the request's own window left), 8pt, then "18s left" in 10pt dim at a 12pt line height, turning 600-weight ink for the last five seconds (`ApprovalCountdown.isUrgent`). No clock time. It steps once a second without animation, stands still while the pointer is on the notch (ADR 0020), and VoiceOver reads "18 seconds left". Then the buttons: "Approve" (emphasized) and "Deny" on the left, "Open" trailing. A request with no command says "Codex didn't say which command." (or "Claude didn't say which command.") in dim after the action word, and still offers all three. Once the deadline has passed and before the hand-back is recorded, Approve and Deny stay in place disabled and no countdown shows, never "0s left". Handed back, the card stays on that request: "Handed back with no decision · asked 2m ago" in text gray, from the arrival time, because Herdly records no hand-back time or cause, then only "Open in Codex" or "Open in Claude", emphasized and trailing. Open reads "Open Session: <subject>" for VoiceOver whatever its label. **Keys** (#439, Paper K "B · Approval keys", agreed 2026-11-13): on an approval card with deliberate keyboard focus (a clicked card, the hotkey's queue then Return, or a spotlight the hotkey or a click gave the keyboard), ⌘⏎ is Approve and ⌘⌫ is Deny, exactly as clicking them and only while they are shown and enabled; O is Open. Bare Return, other letters, digits and bare Delete never decide, so a stray key typed into a card that just appeared decides nothing. Past the deadline, handed back, or on a request that stays native (a desktop request, a Claude request without a live helper) there are no decision keys, and O or Return opens where the card shows Open. Each button shows its key 8pt after the label in 10pt dim, only while that key acts and only while the card has the keyboard: Approve "⌘⏎", Deny "⌘⌫", Open "O" (or "⏎" once no decision is on offer). VoiceOver hears the key in the hint ("Shortcut: Command Return."), never in the name. No ring, foot line or hold of its own; Escape steps back to the queue as before (D6), and focus pauses no countdown (ADR 0020). Claude's own lines ("Claude's native permission prompt remains available.", the return line) keep their places above the buttons. Other cards add the exact turn's working directory as the same dim "in" line. The notification's own prompt or question, current status, and valid actions follow in reading order; a completion reads as the result card (see Cards / Containers). Technical identities, transport routes, and duplicated state or source labels stay out of the interface. The full queue retains its compact treatment.

## Layout

The panel is one column, left-aligned, centered on the display. On a display with a camera housing the collapsed strip is the housing row itself: exactly the housing height, anchored to the top edge of the screen, with one sprite per session (at most three, each in its own color; the unlit sprite while there is none; further sessions appear only in the open queue) and the count in a 112pt wing left of the housing and the usage rings (one 18pt ring per source, Claude's then Codex's, 8pt apart, pushed to the right of a 60pt wing right of the housing: the outer ring is the weekly window (Claude's seven-day), the inner ring the five-hour window, each a 2pt well track at radius 7.5 and 4 filled clockwise from 12 o'clock in the source hue with butt caps and no warning colour; a window that is not reported draws no ring at all, not an empty track: some Codex plans report no five-hour window and their ring has no inner ring, and a Claude reading with only a current five-hour window draws the inner ring with no outer track; an unknown window draws an empty track and the ring carries a dim "—" 5pt after it, collapsed too, so an unknown limit never reads as 0% (Codex with no current reading is an empty outer track and the dash; Codex with a five-hour reading and an unknown week keeps its inner ring and the dash); the dash is the one exception to the 60pt wing: beside another ring it needs a 64pt wing so it never clips (`UsageStripReadouts.collapsedWingWidth`); collapsed the strip shows no numbers or captions, D35) right of it (the name is read in the open queue); open, each ring is followed 5pt later by its numbers in 11pt mono medium ink, five-hour then week with a dim slash and one trailing percent ("61/18%"), or just one number when the ring shows one window ("58%"), and a dim "—" for an unknown window ("40/—%"), and the next source's ring sits 12pt after them; the open right wing is sized to fit those numbers with two digits reserved per figure, three while a window reads 100% (148pt for both sources with both windows, `UsageStripReadouts.openWingWidth`); the left wing never moves for the rings; the open queue grows downward from that row. Elsewhere the strip is inline with the menu bar row, as tall as the bar and anchored to the top edge, or, on an external monitor showing no menu bar (a full-screen app), 40pt tall and tucked above the screen edge and slid in only while the pointer touches the top edge, the panel is hovered or focused, or a new item is spotlit. Its frame is the body width plus two 8pt ears. Collapsed, the body is the two wings plus the housing width (never narrower than 200pt); open, it is the two wings plus the housing with the right wing at its open width for the rings' numbers, plus 60pt split evenly between the two wings so the housing stays centered (`NotchPlacement.expandedGrowth`; on a display without a housing the left wing takes it), and never narrower than 380pt; open, the left wing holds one sprite and the badge reads "N to check" (see Badge); the Wide and Extra wide panel widths grow it by 160pt or 260pt instead, never narrower than 480pt or 580pt, and never past 16pt from either side of the display (`PanelWidth`); it becomes exactly as tall as its content, capped at 480pt with the queue scrolling inside. On a display without a housing the same shape appears as a compact top-center strip.

Content is inset 16pt from each side of the frame (ear plus 8pt). In the strip the first sprite sits 4pt in from the inset, the sprites and badge follow at 6pt gaps, and the usage rings are pushed to the right edge of their wing. The open queue begins with the seam, 12pt above the first row. Each row's heading line is 26pt tall, so one-line rows stack edge to edge; a row with details below its heading keeps 8pt under them. Inside a row, the title line, any sentence, and the control row stack at 8pt (counted from the heading text); an approval card's parts sit at 10pt (see Spotlight detail). Every headed run of rows (a State, Agent, or Project group, or a kind section) sits 16pt from the next, its heading 2pt above its first row (#314). Controls sit in a row at 6pt gaps. A 14pt bottom pad closes the queue.

No breakpoints and no grid beyond this: the panel is a single fixed-width column on every display.

**Display kinds.** Strip and queue options are one set shared by every display. The kind of display only decides what the camera housing hides:
- **MacBook notch:** any display with a camera housing. The center label is never drawn there.
- **External display:** any display without one.

Choices saved per display kind before they were shared carry over from the kind the notch is on when Herdly starts.

## Elevation & Depth

Flat, by construction. The window carries no shadow (`hasShadow = false`) because a shadow rim would outline the panel and undo its fusion with the menu bar; the black shape's edge is read only against the wallpaper below. Inside the panel, depth is tonal and minimal: wells (#2a2a2a) rise from the black ground for pressable things, and a single one-point seam at eight percent white separates the strip from the queue. There are no borders, no glass, no blur, no gradient, and no scroll bar: the open queue scrolls with its indicator hidden.

### Named Rules
**The Fused Shape Rule.** The panel has no shadow, no border, and no rim. Its only drawn edge is the seam between strip and queue.

**The Well Rule.** Anything the user can press is a well: #2a2a2a on black, continuous 5pt corners (4pt for the badge). Pressing inverts the well to ink with black text. Nothing else raises off the ground, except the open running row, which sits on its own #1a1a1a ground with its Open well on top (#319, F3, agreed 2026-10-21).

## Shapes

The silhouette is the system's signature. The top edge is flat and meets the menu bar; at each top corner a concave quarter-circle ear (8pt, centered outside the body on the menu bar edge) fillets the panel into the housing so it reads as one shape growing out of it; the two bottom corners are deep convex arcs (18pt). When the panel is too short for the full corner, the radius shrinks to fit rather than overlapping.

Inside, every corner is continuous (SwiftUI `.continuous` style) and small: 4pt on the badge, 5pt on controls, 6pt on the focus ring that sits 2pt outside a control. The sprite is the only hard-edged shape: a bitmap of at most 9x5 cells at 2pt per cell, at most 18x10pt, with no anti-aliased corners.

## Components

### Buttons
Text-only wells in the panel's own vocabulary. No icons.
- **Shape:** continuous 5pt corners; 4pt vertical and 8pt horizontal padding.
- **Default (`button-notch`):** well background, ink label, 11pt regular. Used for "Open Session", "Deny", "Dismiss".
- **Emphasized (`button-notch-emphasized`):** same well, label in 11pt semibold. Used once per approval card, on "Approve" (VoiceOver "Approve this request once: <subject>"), and on a handed-back card's only "Open in Codex" or "Open in Claude".
- **Pressed:** background inverts to ink, label to black. No scale, no spring.
- **Focus:** a 1.5pt ring in ink at 90% opacity, 6pt continuous corners, 2pt outside the control. Visible whenever the control has keyboard focus.
- **Disabled:** label drops to dim and the whole control to 60% opacity.

### Question card
The spotlight or clicked card of a question, for Codex and Claude alike (#321, Paper 6AD). One question is read at a time. In the open queue a question row is its row header alone.
- **Header:** the row header (sprite, 12pt semibold name, dim "· repo @ branch"), then "Answer" in 10pt semibold ink on a well pill (4pt corners, 6pt by 1pt padding), the dim 10pt source ("CLI", "App", "Claude"), and the age. A Codex question has no countdown and does not expire. A Claude question Herdly can answer shows "Ns left" like a live approval (ADR 0020, #374): its card header carries the queue row's "Ns left" pill right after the "Claude" source, in place of the age (#382, Paper "G · Claude: answer several questions"), and its queue row carries the same pill, stepping once a second and spoken in the heading. One countdown covers the whole call. It counts down 30 seconds from the helper's publish and stands still while the pointer is on the notch, never past 2 minutes from publish; a question Herdly cannot answer shows none.
- **Stepper** (clicked card, several questions only): right of "‹ Queue", a "‹" well, "question N of M" in 10pt dim, and a "›" well; it steps through this request's questions only (D19), and an arrow at either end is dim and cannot be pressed.
- **Step rail** (several questions only): a 2pt bar per question at 8pt gaps, the question's header 4pt beneath in 10pt, and an answered step's answer 4pt beneath that in 10pt text gray, one line ("sent: 1 · JSON lines" for a typed key); on a Claude card every question's current answer shows, and a step holding one is answered, whatever its position (#388). The viewed step is ink with a semibold header, an answered step dim, an upcoming bar a well with a dim label. When the headers do not all fit whole, the rail stacks; an answer never stacks it, and truncates with "…" in its step's column instead.
- **Question:** 12pt regular in ink, wrapping in full. A single question's header sits above it in 10pt dim.
- **Options:** full-width option wells stacked at 4pt, 8pt by 7pt padding, each with its digit (11pt semibold) in a 14pt slot in the session's highlight and the label in 11pt ink, "Recommended" trailing in 10pt dim. The selected option fills with the session's body colour under black text, with the selected trait spoken. A multi-select option shows ☑ or ☐ in the digit slot. Options that cannot be pressed now keep the same digit slot, dim, with the label in text gray; read-only options (the Codex app without the daemon) sit on `{colors.open-row}` (#1a1a1a).
- **Typed field** (the daemon path and a Claude question, D23; never on a key route): "› Or type an answer" in 11pt dim on #141414 with a 1pt `{colors.well}` outline and 5pt corners, 8pt by 7pt padding: the one bordered surface on the panel, so it reads as a place to type.
- **Lines:** 11pt dim, under the options: "Other answers go in Codex." on a key route; "Typed 1 into this session's tab. Codex should now show question 2." after an earlier key; "Herdly never shows or relays secret answers." on a secret; "Herdly can't answer the Codex app. Answer it there." in text gray on a read-only Codex app card. On a keyboard card (#428): after Send, "Sent to <Claude|Codex>: 2 · <label>" in 11pt text gray replaces the bottom row, under the question with its options dim and the sent ones filled ("1, 3 · <label>, <label>" for ticks, "<n> answers" for a call of several); when a Claude countdown ends with the card focused, "Handed back with no answer · asked 30s ago" in 11pt dim sits left of "Open in Claude" (emphasized, the only control, key "⏎") on the bottom row, the options dim.
- **Bottom row** (#382, Paper "G · Claude: answer several questions"): 2pt below the rest, wells at 6pt gaps: "Open" alone on the left; "Dismiss", then the answering button, on the right, so the answering button is always far right: "Next ›" (before the last question, on the daemon path and a Claude call), "Send", or "<next step> ›" while reviewing an earlier step, in 11pt semibold. A card with no answering button keeps Open left and Dismiss right; a read-only Codex app card offers "Open in Codex" (emphasized, left) and "Dismiss". Approval cards are unchanged. Next and Send are disabled until something is selected; a Claude call's Send waits for an answer on every question, which can be given in any order, and a Claude card never shows "<next step> ›" (#388). VoiceOver reads "Send answer to <subject>", "Next question", and "Previous question".
- **Keys:** while one question card is shown, a digit 1 through 9 selects that option and Return does the card's Next or Send when it is enabled; neither sends on its own. A question card with the keyboard, a spotlight card (#428, Paper L "Spotlight question by keyboard", agreed 2026-11-13) or one opened from the queue while the panel has the keyboard from a click or the hotkey (#438, Paper K "C · Answer keys", agreed 2026-11-13), also takes O (Open), X (Dismiss) and ← → (step between questions, as ‹ ›), exactly as clicking them; on a pick-several question a digit toggles its box, and Return sends the ticked set. After hand-back and on a read-only card a digit is taken silently and does nothing (no beep, nothing selected); once sent, keys do nothing; Return is "Open in <agent>" on a read-only or handed-back card, and does nothing where the card shows no Open. A clicked card has no hand-back phase of its own: once its countdown ends it takes the read-only keys (X dismisses, ← → step), not the spotlight's handed-back set, because it still shows Dismiss. Inside the typed-answer field (reached with Tab), digits, O and X are text, never keys. Escape on a clicked card still steps back to the queue (D6).
- **Keyboard card** (#428): the card the hotkey or a click gave the keyboard wears the selected-row ring around the whole card (1.5pt ink at 90%, 6pt corners, 6pt outside horizontally and 4pt vertically), until its send is shown. Its buttons show their key 8pt after the label in 10pt dim: Open "O", Dismiss "X", Send or Next "⏎", and "⏎" on Open in <agent> once the card cannot be answered here. A clicked question card with the keyboard (#438, Paper K "C · Answer keys") shows the same labels but no ring, no foot line and no sent line; Send returns it to the queue as before (D10). Labels show only while the card has the keyboard, never before; VoiceOver hears them as the hint ("Shortcut: O."), never in the button's name, and the hotkey's entry announces the question. The card stays open while it has the keyboard, until it hands back; its Claude countdown does not pause. Once a focused Claude card hands back, the keyboard hold ends and the card follows its normal open time, as if focus had just left; while it still shows, digits stay inert and Return opens Claude, and when it folds the keyboard goes back to the app it came from. After Send the card and its sent line stay for the whole second, even if the question leaves the queue meanwhile. VoiceOver reads the question on screen whenever the card takes the keyboard, by the hotkey or a click.
- **To-check walk** (#440, Paper K "D · Walk the to-check list", agreed 2026-11-13): from the hotkey's queue → opens the first to-check item as its card, and ← → step through the rest one card at a time in the queue's order (a card's own questions first). Above the card, inset 6pt and 10pt above it, one header line with 8pt gaps: a "‹" well, "3 of 4 to check" in 10pt mono (the index 600 ink, the rest text gray), a "›" well, then the progress marks right-aligned, one per item, 2pt tall and up to 18pt wide (narrower when many), 4pt apart: passed items dim, the current one ink, the ones ahead the well's gray. Each well is `button-notch` at the subagent switcher's slim size (11pt ink on the well, 8pt by 2pt padding, 5pt corners; 8pt horizontal rather than frame D's 7pt, so it shares `NotchButtonStyle`), the focus ring when focused, dim and not pressable at either end; the wells step by item. The card below is the item's own card with its own keys and labels (a result shows Open "O" and Dismiss "X"); no ring and no "‹ Queue" bar. A call of several questions keeps its "‹ question N of M ›" stepper on its own row under the header. When the last item is done the header and card give way to one row, the unlit sprite in its slot then "All checked" in 12pt semibold ink, for one second, then the panel folds. VoiceOver reads the header "Item 3 of 4 to check", the wells "Previous item" and "Next item", and announces "All checked".
- **Foot line** (spotlight question card only): one 10pt dim line under the card, inset 6pt, one line. Before the keyboard is in: "⌃⌥Space to answer here" (the current hotkey; hidden while the hotkey is off or not registered). It is also hidden on a read-only card, one Herdly cannot answer (the Codex app without the daemon, a question it cannot verify), because "answer here" would be false there; the hotkey still gives such a card the keyboard, and Return then opens the agent. With the keyboard: "1–9 pick · ⏎ send · esc back to <app>", "1–9 pick · ⏎ next · ← → step · esc back to <app>" on a call of several questions ("⏎ send" on the last), "⏎ open · esc back to <app>" on a handed-back or read-only card (without "⏎ open" when the card shows no Open, by the same decision as its button), and "Back to <app> in 1s" after Send; "esc close" when the app is unknown. VoiceOver reads the keys by name. A request waiting behind the keyboard card sits on its own line above the foot, 8pt apart: the session's sprite in its slot, then "<name> needs approval · next" or "<name> needs an answer · next" in 11pt dim.
- **Later questions:** behind "Show the next question" / "Show the next N questions", as reference questions.
- **Read-only card:** when Herdly cannot answer, one 12pt ink sentence says where to answer ("Claude is asking 3 questions. Answer them in Claude."), followed by the questions as reference: header in the label column, question in ink, numbered options in text gray. Several questions sit behind "Show questions". The warning is never repeated per question.

### Badge
The count of items to check, hidden at zero, collapsed or open (D22). Collapsed it is the bare number ("3"); while the queue is open it names itself ("3 to check") in the room the open panel adds to the left wing (D2, D3; #318). Sessions beyond the three sprites are never counted on the strip.
- **Style:** well background, ink digits in 11pt medium tabular figures, continuous 4pt corners, 16pt minimum square with 2pt horizontal padding; the named badge keeps that style with 4pt horizontal padding (`badge-named`).
- **State:** none. It counts; it does not blink or change color.

### Sprite
The one picture in the system and the working signal. The user picks one animal for each display profile, and every session draws it in its own colour, in the strip and at the head of each queue row.
- **Kinds:** Sheep (default, 9x5 cells), Critter (6x4), Sheepdog (9x5), Cow (9x5), and Blob (7x5), each copied cell for cell from its Paper sprite artboard (`SpriteKind`). Each is two frames at 2pt per cell, drawn at its own size, at most 18x10pt, so three fit the 112pt left wing at 6pt gaps.
- **Form:** body cells in the session's body colour, highlight cells in its highlight.
- **Working:** alternates its two frames every 0.5 s. Under Reduce Motion it holds frame one and breathes in opacity between 50% and 100% on a 2.4 s cycle.
- **Quiet** (#419, Paper "Q1 · Coloured word", agreed 2026-11-13): a working session with no activity for 10 minutes. Frame one, still, as when idle, in the strip and at the head of its row; under Reduce Motion it does not breathe either. It steps again at the session's next activity. The word "quiet" after the row's place says the state, so the still sprite is never the only signal.
- **Idle:** frame one, still. Hidden from accessibility; the strip's label speaks for it.
- **Unlit:** the mark of an empty notch, shown while no session is listed. The chosen kind's frame one with every cell in well gray, so the highlights close into the body; still, with no step or breathe, and no session's color, so it never reads as a session. It sits where the first sprite would.
- **Placement:** leads the strip; leads every row title in the open queue. It steps only while that session is working and not quiet.
- **Two-thirds** (#397): in an opened working row's subagent switcher the sprite precedes each subagent's name at two-thirds size (1.33pt per cell, 9x6pt for Critter, at most 12x6.7pt), standing still in the session's colours, or all black on the selected well. It is the one sprite drawn smaller than 2pt per cell.
- **Slot:** in the open queue the sprite sits in a fixed 18x10pt slot, leading-aligned and centred vertically, with the title 6pt after it, so titles line up whichever kind is chosen. The slot's bottom sits on the title's baseline.

### Strip
The collapsed reading and the header of the open panel.
- **Layout:** 40pt tall; sprite, then task name 18pt to its right in 12pt regular text gray (one line, tail-truncated), then the badge at the far right.
- **Left wing** (user option):
  - **Sprites and count (default):** as described in Layout: up to three sprites and the bare count collapsed. Open, one sprite (the first working session's that is not quiet while any such session works, so it steps, even when that session ranks below the three; otherwise the top-priority session's; the unlit sprite while none is listed) and the named badge, "N to check" (`StripWing`). That sprite is always in the colour its queue row uses.
  - **Count only:** keeps the badge and drops the sprites. While any session is working and not quiet, one stepping sprite (the first such session's, in the colour its queue row uses) sits before the badge, so the working signal is never lost. Open, the badge reads "N to check".
  - **None:** leaves the wing empty, so the strip is a quiet black shape. Hovering still opens the queue, and a new item still spotlights.
- **Center label** (external displays only): Task name (the top-priority item's task name), Session name, or Off.
  - It is drawn in 12pt regular text gray, one line, tail-truncated, centred between the wings.
  - On a display with a camera housing it is never drawn, because the housing covers the space.
- **Usage** (user option, its own Settings section under Strip, #488): one row per agent switched on under Settings › Agents, Claude Code then Codex (no section when neither is on; a turned-off agent's saved choice is kept), each with a 5-hour and a Weekly checkbox, all checked by default. Each agent's ring draws only its checked windows: 5-hour alone is the inner ring alone, Weekly alone the outer ring alone, and open the ring shows just that number ("61%"), with the open right wing narrowed to match. Unchecking both removes that agent's ring; with both agents off the right wing shrinks to its minimum width. When an agent's latest reading, as the agent reported it, has a weekly window and no five-hour one (a plan without that limit), that agent's 5-hour box is disabled and unchecked, with the hover text "Your Codex plan has no 5-hour limit." or "Your Claude Code plan has no 5-hour limit." (#490), and its ring draws no inner ring; the saved choice returns if a later reading reports the window. Codex's five-hour window chosen alone draws an empty inner track and a dash until Codex reports it.
- **Interaction:** the whole strip is a plain button that expands the queue; keyboard focus draws the ink ring around it (6pt corners, 1.5pt, 6pt outside horizontally).

### Group headings
With grouping on (State, Agent, or Project), the open queue inserts a heading above each group.
- **Text:** the group name ("Needs you", "Done", "Working"; the agent name; or the project folder's last path component).
- **Style:** 10pt caption, dim, 2pt above the group's first row's 26pt heading line; groups sit 16pt apart. This rhythm is the same for every heading: State, Agent, and Project groups and the kind sections below. No rule or line is drawn.
- **Sorting:** groups keep queue priority, so a group holding a live approval comes first. Rows sort inside their group.
- **"Earlier"** (D34, agreed 2026-10-22, #347): stays a heading inside whichever group holds the older completions, now a disclosure with the "N working" fold's chevron in the sprite slot, then "Earlier" in 10pt dim and the number of Earlier rows in that group in 10pt semibold text gray, folded ones included, on a 22pt line. It shows folded, its rows hidden, while the queue lists any other row that needs the user (a recent result, approval, question, handed-back request, Claude waiting or status-unknown row), and open when nothing else does. A click on the heading, or → or Return while it is selected, opens it (a click on an open heading folds it); that choice holds until the panel collapses. A folded Earlier is one arrow stop, its heading; the arrows never land on its hidden rows. "Dismiss all" is 11pt text-gray text with no well at the heading's trailing edge, over the × lane, shown folded and open; it dismisses exactly the results the heading counts, folded ones included. A kind section's "+N more" sits right after its last row shown outside Earlier, before the Earlier heading, so it never reads as Earlier's. Under Reduce Motion the fold opens without animation.
- **Kind sections** (no grouping; D13, agreed 2026-10-21, #314): rows that need the user sit under "Approve", "Answer", and "Check", each in 10pt dim with its count 6pt after it in 10pt semibold text gray, inset 6pt; an empty section has no heading. They replace the "Needs you" heading. When nothing needs the user, the unfolded running rows sit under "Working" with their count in the same style (#319, F1–F3, agreed 2026-10-21); it never folds behind "+N more". A card is never sectioned.
- **"+N more":** a later section shows its first rows and folds the rest (`QueueFold`: 11 lines below the strip, one per live approval, which never fold; at most three rows and a pill per folded section, the last taking what is left; never a single row folded). The pill is 10pt text gray on a well with 4pt corners and 6pt by 1pt padding, 2pt under the section's last row and indented to the title (sprite slot plus 6pt). It is a plain button with the ink focus ring, spoken "Show 5 more in Answer", and opens the rest of its section in place. Folds close whenever the panel opens.
- **Working fold:** while any row needs the user, running rows sit below them behind one disclosure, "N working" (11pt text gray, chevron, ink focus ring), closed whenever the panel opens. With State grouping the fold stands in for "Working". With nothing needing the user, running rows show unfolded, under the "Working N" kind-section heading when the queue is not grouped. Inside or outside the fold, a running row is its header line alone until it is opened (#319, F1–F3, agreed 2026-10-21).

### Cards / Containers
Rows are not cards. There is no card surface, border, or shadow; a row is a left-aligned stack on the black ground, separated from its neighbors by 14pt of whitespace. The one exception is the opened running row below (#319, F1–F3, agreed 2026-10-21).
- **Running row** (#319, F1–F3, agreed 2026-10-21): in the open queue a running row is its row header alone; no body, disclosures, or controls. Clicking the header (a plain button; VoiceOver "Open details: <heading>", expanded or collapsed) opens it in place, and only one is open at a time: clicking another moves the open state, a second click or Escape closes it, and it closes when the panel collapses, its turn leaves the queue or stops working, or the "N working" fold closes over it. The open row is one container: `{colors.open-row}` (#1a1a1a) with 6pt continuous corners, wrapping the header and its details. It reaches 6pt past the row's left and right edges so the header does not move; its top is the top of the header's 26pt line, and the header keeps that height. The selection ring, 4pt outside vertically, wraps the container. The details are inset to the title (sprite slot plus 6pt), with 4pt above, 8pt below, and 6pt between lines. Each line is a 40pt label column ("now", "you", "quiet", "where") in 11pt dim, 10pt gap, then the value in 11pt mono at a 16pt line height: "now" in ink ("$ " and the command for a shell command, otherwise the tool name and its target; "Unknown" in dim when neither an action nor a prompt is known), "you", "quiet" and "where" in text gray ("you" the last prompt; "quiet", only on a quiet row (#419, Paper "Q3 · Opened quiet row"), how long in the row age format, "14m since this command started" while "now" shows a call whose start Herdly recorded, a shell command or any other tool (on a quiet Claude row "now" keeps the session's newest unfinished call however old, so the user sees what it stopped on), otherwise "14m since the last activity", refreshed every 30 s, VoiceOver "quiet, 14 minutes since the last activity"; "where" "Codex CLI", "Codex Desktop", or "Claude Code" then " · <terminal>" when Herdly last saw the session's host). A line with nothing to show is left out. A value longer than 80 characters or one line ends in "…"; a shortened action keeps "Show full command" (or "Show full action") under its line. The last line, 4pt lower, has "› Show full prompt" (or "Show more of prompt" when Herdly kept only the prompt's start) on the left and the "Open" well (11pt semibold) on the right; what it reveals (the prompt, and the "Shortened" note) appears below that whole line, in the value column. "Show full command" reveals its text directly under its own toggle, in the value column. VoiceOver reads each toggle as its title and the subject ("Show full prompt for <subject>", "Show full command for <subject>") with expanded or collapsed, and the Open well as "Open Session: <subject>"; a reason line replacing Open, Set up Ghostty, and Claude's Remove keep their places. Opening and closing use the queue's curve, a crossfade under Reduce Motion.
- **Subagent switcher** (#397, Paper H2 "E · Switcher", agreed 2026-11-10): only in an opened working row whose session has running subagents; with none the row is exactly as above. It is the details' first line, inset to the title, 4pt above the first label line (plus the 6pt line gap): a "Session" well, then one well per running subagent, oldest first, its name after the session's sprite at two-thirds size (6pt gap). Wells are `button-notch` (well, ink, 11pt regular, 5pt corners) with 2pt by 8pt padding, 4pt apart, wrapping to further lines 4pt below; none is hidden, and a name too long for the row ends in "…" inside its well. The selected well is `button-notch-pressed`: ink fill, black label, its sprite still in the session color. "Session" is selected every time the row opens and shows the lines above. A selected subagent shows its own lines in the same grid: "now" in ink (its latest action; "Unknown" in dim when none yet), "asked" in text gray (the task, when the source reports one; shortened past 80 characters with "Show full task"), "role" in text gray (Codex, when the rollout names one), and "for" in text gray (time since it started, in the row age format, refreshed every 30 s). The disclosures, reason lines and "Open" stay; Open always opens the session. A selected subagent that finishes leaves the switcher at once and the row shows "Session". Keyboard focus stays in the row: a focused well whose subagent finishes hands focus to the "Session" well, or, when it was the last subagent and the switcher leaves with it, to the row's Open. When the row shows no Open (a reason line replaces it), focus leaves the row; this is accepted. Opening another row or closing this one forgets which well last had focus. Each well is a control in Tab order with the ink focus ring; Space selects it as on any control, and Return selects it too (the well takes Return itself, since the panel otherwise gives Return to the selected queue row); Escape keeps its meaning. VoiceOver reads "Show session" or "Show Explore subagent", with the selected trait on the chosen well. Switching redraws at once, with no animation in any motion setting.
- **Row header** (D17, D21, agreed 2026-10-21, #314): one 26pt line at 8pt gaps: the session's mark in its 18pt slot with the name 6pt after it in 12pt semibold ink; then "· repo @ branch" (or the profile's label format) in 11pt dim when Herdly has seen the session's working directory, taking the free width (on a finished row the place leads with its work status, below). When the line runs out of room the place's repository or branch tail-truncates first, then the name; a finished row's state words, the word, and the age never truncate; then at most one word; then the age lane on the right in 11pt dim tabular digits (at least 36pt wide, right-aligned, refreshed every 30 s; "—" for a status-unavailable row), aligned on the first baseline. The row names no source and carries no kind tag; the section heading says the kind. The spotlight uses the same header without "Ns left".
- **Work status place** (#418, Paper "R3 · State first · Chosen 2026-11-13"): on a recent or Earlier result row, and its result card's header, once Herdly knows how far the work got, the place reads the state words first in their tone (see Work status), lowercase, then the pull request in dim: "· checks failing · herdly#431" (the repository's name without its owner). With no pull request it is the state then the place in the profile's label format ("· not pushed · herdly @ feat/usage"), or the state alone when that format shows nothing. With no verdict the place is unchanged. All 11pt on one line; the state never truncates and the part after it tail-truncates first, at every panel width. A row note keeps the slot while it shows; "Failed" and "Unreachable" keep the word slot and the state still shows; a status-unknown result and a waiting or status-unavailable Claude row show none. VoiceOver reads "checks failing, pull request 431 in herdly", or the state then the place. A refresh that changes the state redraws the words in place with no motion, sound, or spotlight.
- **Quiet place** (#419, Paper "Q1 · Coloured word · Chosen 2026-11-13"): a working row whose session has had no activity for 10 minutes ends its place with dim " · " and "quiet" in 11pt state amber: "· herdly @ docs/notes · quiet", or "· quiet" when no place is shown. No minutes; the opened row says how long. The word never truncates; the place before it gives way first. The age lane keeps the session's own age, and the sprite stands still. A row note keeps the slot while it shows, and VoiceOver still reads "quiet" after the place, before the note. The word appears at the 10-minute mark and leaves at the next activity, redrawn in place with no motion, sound, or spotlight.
- **Exception word:** "Failed" in 10pt ink on the failure well (4pt corners, 6pt by 1pt padding); "Handed back", "Waiting", "Status unknown", and "Unreachable" in plain 10pt dim, with no well. Approve, answer, check, stopped, and working rows have none. "Unreachable" (#322) takes the slot ahead of any other word on a result row whose session Herdly cannot open.
- **"Ns left"**: in the open queue, a live approval's "18s left" in 10pt semibold ink on a well with 4pt corners and 6pt by 1pt padding, with a 2pt ink bar pinned to its bottom-left edge, as wide as the share of the request's own window left and clipped to the pill. On the approval card it is the countdown row instead (see Spotlight detail): the full-width bar, then "18s left" in 10pt dim, 600-weight ink for the last five seconds. Both step once a second without animation and stand still while the pointer is on the notch (ADR 0020). VoiceOver reads "18 seconds left" with the row heading, or on the card's countdown row.
- **Sentence (when present):** 11pt text gray, wrapping in full.
- **Disclosure:** "Show full request" in 11pt text gray reveals the long text inline; under Reduce Motion every disclosure opens and closes without animation. An opened running row's shortened shell command opens with "Show full command"; other tool actions keep "Show full action" (D11). Its "Show full prompt" reveals the full prompt below the whole last line, in the value column, and reads "Show less" while open (#319, F1–F3, agreed 2026-10-21). In the open queue a Waiting row is one line like a result row (#322); its prompt is not shown there.
- **Controls:** a row of wells at 6pt gaps beneath the details.
- **Foot (full queue only):** the keyboard hint, shown only while the notch hotkey's queue holds the keyboard (#427, Paper K "A · Hotkey"): "↑↓ select", "⏎ open", "esc close", and "<hotkey> hide" (the current shortcut, ⌃⌥Space by default), each in 10pt dim mono, 12pt apart on one line, inset 6pt like the section headings, below the last row and above the 14pt bottom pad. A queue opened by click or hover has no foot. VoiceOver reads it as one hint naming the keys.
- **Result row** (#322, D20, Paper 8DW, 8J1, 8P8; agreed 2026-10-21): in the open queue a recent or Earlier result, a Claude waiting row, and a status-unknown row are the row header on a 30pt line, 4pt apart (D34, agreed 2026-10-22, #347), with one control in a fixed 22pt lane after the age lane, 8pt after it: a borderless 10pt × (1.4pt stroke, text gray, no fill) that shows the gray well under an ink × on hover or keyboard focus. It is Dismiss on a result (VoiceOver "Dismiss completion: <subject>"), or Remove on a waiting or status-unknown Claude row once it looks stuck (VoiceOver "Remove: <subject>"); a row with neither keeps the lane empty so the ages line up. No body, preview, reply field, or Open well. The header is a plain button out of Tab order (arrow selection and Return reach it), spoken "Open Session: <heading>"; the × beside it is its own button in Tab order, never nested in the row's. An unreachable row is not a button: "Unreachable" sits in the word slot and the card's reason line (11pt dim, wrapping) sits under the name, inset to the title (sprite slot plus 6pt); VoiceOver reads the heading, "Unreachable", then the line. The same line appears under a reachable row's name after a click whose recheck failed. Earlier rows use the same row; the "Earlier N" heading keeps "Dismiss all". After a reply from its result card the row carries the reply's row note in place of its place (#323); "Not delivered · reply in Codex" (or Claude) adds the "Open" well before the age.
- **Result card** (#323, Paper D33, 9NU, 9RW; agreed 2026-10-21): the card a finished turn pops. The header is the row header on its 26pt line (sprite, name, dim "· repo @ branch" or the work status place as its row shows it, any D17 word such as "Failed", the age), and clicking it opens the session as a result row does (a plain button out of Tab order, spoken "Open Session: <heading>" with "Opening it does not mark anything as checked."); when Open is not offered it is plain text. The body is inset to the title (24pt, past the sprite slot), 6pt from the right, 2pt below the header, its parts 10pt apart and unheaded: the whole last message in 11pt text gray at a 16pt line height, in its own scroll up to twelve lines (192pt) tall, its bottom 28pt fading into the ground while more text lies below (the fade appears and leaves in 0.12s, instantly under Reduce Motion) (Settings › Notifications › "Response length", agreed 2026-10-23 in Paper board F, sets how every card starts: Full is this scroll; Brief, the default, is the message's first five lines; Glance is its first line with words (a code fence's opening line skipped), cut with "…" past 56 characters and to one line by the view, with "Show all ›" 12pt after it on the same line. "Show all ›" / "Show less" in the trailing style appears only when the length shortened the message, and a click flips one card: to the whole message from Brief or Glance, to five lines from Full), its markdown read as formatting (`ResultMarkdown`, CommonMark and GitHub tables through Foundation's parser: bold, links, and headings in ink, headings semibold; italics and strikethrough; inline code in ink on `{colors.well}`; lists with dim markers, 14pt per nesting level up to three, an item's later paragraphs and code in its text column; code blocks in ink on #141414 (the typed-answer field ground) inside a 1pt well outline with 6pt corners; quotes behind a 2pt well bar, holding any of these; tables as columns sized by their longest cell, each aligned as its separator row says, a semibold ink header and 1pt well rules between rows; only http and https links stay links; block HTML and unclosed marks show as typed), with "Shortened; the full message is in Codex." (or "in Claude.") in 11pt dim when Herdly kept only the message's start (its first 20,000 characters; for Claude, whatever the helper kept, #341); a message Herdly cannot read is one 11pt dim line saying why; a restored result's "Queued before Herdly last started…" line in text gray (the card no longer shows "Your prompt ›", removed at the user's request on 2026-10-23); the reply field; then "Open" and "Dismiss" wells on the right at 6pt gaps (Open spoken "Open Session: <subject>"). The reply field is 30pt tall on `{colors.open-row}` (#1a1a1a) with 6pt continuous corners and no outline (D23 keeps the outline for the question field): "› Reply to this session" in 11pt, 10pt in from its left, and a "Send" well inside its right end once there is text. It appears only where Herdly can reach the session; otherwise there is no field and no reason line. A send folds the card. When Open is not offered, the line its result row would show sits above the buttons, read from the same reading as the header click, and Open is left out. Under Reduce Motion Show all opens without animation. VoiceOver reads the toggle as its title and the subject, expanded or collapsed.
- **Approval row** (#320): in the open queue a live or handed-back approval is its row header alone; its details and controls are the card it opens. A "Not delivered · answer in Claude" row keeps its Open well on the row line, after the note and before the age lane.
- **Row note:** after the user approves, denies, or answers from the notch, the row's dim "· project @ branch" (a question row's dim place) is replaced by the note in the same 11pt dim ("Sending…", "Sent, not confirmed", "Not delivered · answer in Claude", "Sent, waiting for Codex", or "Sent 1 of 3, on question 2" after an earlier question's key) until that request clears. A result row takes the same slot for its card's reply (#323): "Sending…", "Sent, waiting for Codex", "Sent, not confirmed", or "Not delivered · reply in Codex" (or Claude), until the result clears. "Not delivered" adds the row's Open well on an approval row's line, before the age (beneath the header on a question row). VoiceOver still reads the place, then the note, then the state.
- **Hover (card and result rows):** while the pointer is over an open-queue row that opens as a card (an approval or a question; both are their header line alone) or a reachable result row that opens its session (#322), a `{colors.hover-row}` (#1c1c1c) ground with 5pt continuous corners sits behind it, 6pt outside horizontally like the selection ring. It only highlights: hover never opens, selects, or acts. It eases in over 0.12 s, and appears without animation under Reduce Motion.
- **Keyboard entry (#427, agreed 2026-11-13):** ⌃⌥Space (Settings › General › Keyboard) gives the panel the keyboard from any app with no visual change of its own: with a spotlight card showing, that card takes it; otherwise the queue opens with its top row already carrying the selection ring and the foot above. The same key, or Escape, gives it back. It is the only key Herdly takes system-wide.
- **Selected row (keyboard):** Up and Down arrows move one selection over the open queue's rows in reading order (a closed working fold and rows folded behind "+N more" are skipped; Tab reaches "+N more"). The selected row carries the focus ring's vocabulary around the whole row: 1.5pt ink at 90%, 6pt continuous corners, 6pt outside horizontally and 4pt vertically; VoiceOver adds the selected trait. Return on a selected approval or question opens its clicked card; Return on a selected running row opens or closes it in place (#319, F1–F3, agreed 2026-10-21); Return on a selected result, waiting, or status-unknown row opens its session as a click does, then the panel folds back, and does nothing on an unreachable row (#322). The ring wraps an opened running row's whole container. Tab still moves through controls.
- **Clicked card:** clicking an approval or question row's header opens that row alone with the spotlight body (see Spotlight detail; an approval's is the approval card) under a "‹ Queue" well at the top of the panel; no stepper or arrows to other items (a question card's stepper moves only through its own questions). At its deadline an approval card becomes the hand-back in place, on the same request. Approve, Deny, or Send returns to the queue at once; a question answered one typed key per question stays open until the key for its last question, and Next on the daemon path stays on the card. Escape returns to the queue first, then collapses.
- **Empty queue:** with nothing listed, the open queue holds one row in the same grammar (`EmptyQueueReading`). The unlit sprite leads a 12pt semibold ink title. "Nothing running" is followed by a dim line naming the connected sources ("Listening for Codex and Claude."), or by no line while setup is still being checked. "Not connected" appears only once both setups are checked and neither is connected; a text-gray line ("Codex and Claude aren’t reporting to Herdly yet.") and an Open Controls well follow it. The strip's spoken label reads the same title.

### Panel motion
- **Resize:** the frame animates to its new size over 0.18 s with an ease-out curve; no spring, no overshoot. Under Reduce Motion, or before first presentation, the frame is set without animation.
- **Rows:** open-queue rows keep their identity, so a reorder slides each row to its new place over 0.28 s on a smooth curve with no bounce. A new row fades in from 6pt above at 98% scale; a leaving row fades and shrinks toward its top edge while the rows below close the gap. Group headings and "+N more" move with their rows, and opening "+N more" brings its rows in with the same transition. Under Reduce Motion rows, headings, and pills only crossfade over 0.15 s, with no offset or scaling. The "Ns left" bar steps each second and is never animated.
- **Hover hold:** the panel treats the pointer as inside for 0.3 s after it leaves, so a slip off the edge does not snap it shut.
- **Spotlight:** a new completion or actionable approval opens only its own row for 3 s; interaction holds it open and the original deadline applies afterward.
- **Clicked card:** opening a card from the queue, and ‹ Queue or Escape back, use the same row motion: the other rows leave and return with the row transition, and the frame resizes on the panel's curve. Under Reduce Motion both are the 0.15 s crossfade and an unanimated resize.

## Do's and Don'ts

### Do:
- **Do** draw every surface on pure black (#000000) and let the panel fuse with the menu bar; no window shadow, no rim. The one exception is the opened running row's #1a1a1a ground (#319, F3, agreed 2026-10-21).
- **Do** use the system monospaced face for every glyph outside question cards (which use bundled JetBrains Mono), at 12pt semibold for titles, 12pt regular for the strip name, 11pt for body and controls, 10pt for the single hint.
- **Do** make every pressable thing a #2a2a2a well with continuous 5pt corners (4pt for the badge), and invert it to #e6e6e6 with black text when pressed.
- **Do** keep the ink/text/dim ladder: titles and digits in ink, readings in text, labels and identifiers in dim.
- **Do** say a finished row's work status in words first ("checks failing"), in its tone, before the dim pull request or place (#418).
- **Do** show a 1.5pt ink ring at 6pt continuous corners on any control with keyboard focus.
- **Do** wrap commands and reasons in full; an approval card's command past six lines scrolls in its box behind "Show full command" (#320). An opened running row's lines use their own 40pt label column and may shorten behind a disclosure (#319, F3).
- **Do** animate frame changes with a 0.18 s ease-out and honor Reduce Motion by dropping the animation and switching the sprite to its breathe.
- **Do** keep a working signal visible in every configuration: the sprite steps at 0.5 s, whichever kind is chosen. A row is still when idle, and when its session is quiet (#419), which its amber "quiet" says, and the mark is unlit when no session is listed.

### Don't:
- **Don't** put a session color anywhere but its sprite and a selected question option, or green anywhere but the sprite and the "checks passed" and "merged" state words; no green badges, rings, titles, or status dots.
- **Don't** use a state tone for anything but a finished row's state words: not the pull request, repository, branch, name, mark, a well, or a dot. Don't let the state words truncate before the place after them.
- **Don't** add a glow, gradient, glass, blur, border, or shadow to the panel or to any well.
- **Don't** use a spring, bounce, or overshoot on the panel frame, and don't pulse or blink anything.
- **Don't** introduce another typeface beyond the system monospaced face and the question cards' JetBrains Mono, a display face, or a proportional face for prose.
- **Don't** add glyph icons, a logo, or a wordmark to the panel; controls are text-only wells and the sprite is the only picture.
- **Don't** truncate a command, reason, or detail with an ellipsis inside the open queue; only the strip name is one line. The one exception is an opened running row's "now" and "you" lines, which end in "…" past 80 characters or one line and keep the full text behind "Show full command", "Show full action", or "Show full prompt" (D11; #319, F3, agreed 2026-10-21).
- **Don't** draw rules or dividers between rows; the one seam under the strip is the only line in the panel.
- **Don't** let a user option introduce a new material: options choose among the existing ground, grays, wells, and session colours; none fades, pulses, glows, or adds a typeface.
- **Don't** bring the notch's black monospaced materials into the Settings window, or native window chrome into the notch.

## Settings Window

The Settings window follows the native macOS conventions measured on macOS 26 (Tahoe). It does not use the notch's materials. Its reference mockup is the "Herdly Settings" Paper file.

- **Opening:**
  - From "Settings" in the menu bar item (no keyboard shortcut).
  - The window title is the name of the selected pane, and the window reopens on the last pane viewed.
- **Structure:**
  - The window opens at 820x780pt, with a minimum of 720x600.
  - A fixed 210pt sidebar panel, inset 8pt, runs the full window height with 18pt continuous corners. The window buttons sit inside its top edge, and it never collapses.
  - The title bar is an empty unified toolbar 52pt tall, so the buttons line up with each pane's 15pt semibold title row.
  - Grouped sections fill the detail area.
  - Sidebar panes in labeled groups: "Notch" (General, Notifications), "Connections" (Agents, Terminals), then About on its own. There is no sidebar collapse button.
  - Each sidebar row is 32pt tall with a 20pt colour tile holding a white SF Symbol: gray gear, red bell, purple sparkles, dark terminal, blue info.
  - The sidebar has no footer; the notch itself shows what is working and what needs checking.
- **Forms:**
  - `.formStyle(.grouped)` with system fills. Sections have 12pt continuous corners; rows are 36pt, or 40pt with a segmented control. Separators are inset 10pt.
  - Section headers are 13pt bold. No pane has section footers; a row that can be grayed out explains itself with hover text instead.
- **Controls:**
  - Mini switches for booleans, menu pickers for lists, and segmented pickers for two or three short choices.
  - Push buttons for actions. Destructive actions sit alone in the last section, end in an ellipsis, use the destructive role, and confirm first.
- **Colours:**
  - **Dark mode:** a near-black tint closer to the notch. The window and pages are 7.5% white (#131313) and sections are 12.5% white (#202020).
  - **Light mode:** keeps the system values (white window, #F9F9F9 sections).
- **Behaviour:** every change applies immediately. There is no Apply, OK, or Cancel button.
- **Motion:** every click answers within half a second.
  - Pages crossfade and rise 10pt as you switch panes.
  - The preview, sprite tiles, sound tiles, and disabled rows ease to their new state over 0.4 s.
  - Pressed tiles and rows dip to 97%.
  - Reduce Motion keeps only a 0.15 s crossfade with no movement or scaling.
  - Unlike the notch, the Settings window may use the system's smooth easing.
- **Sound:** switching panes, segments, or sprite tiles plays a soft click (the system "Tink" at 30% volume). It follows the macOS "Play user interface sound effects" setting. The notch never clicks.
- **General pane (merged with the Notch pane 2026-11-24, #466):**
  - The toolbar holds only the pane title; the pane edits the one shared set of choices.
  - In order: "Preview", "Display", "Strip", "Usage", "Sprite", "Session list", "Startup", "Updates" when the build can update, and a last card with no header for uninstalling.
  - A "Preview" header sits above a live preview of the strip on a desktop backdrop, which redraws as options change. It is drawn for the kind of display the notch is on now.
  - "Display" holds the "Show notch on" menu picker.
  - The same section's second row, "Keyboard" (#427), detail "Puts the keyboard in the notch from any app", holds a small bordered recorder button showing the shortcut (⌃⌥Space by default; "Type shortcut…" while listening, "Add ⌃, ⌥ or ⌘" after a key without one; Escape cancels) and a mini switch to turn the hotkey off; the recorder is disabled while the switch is off. Both take effect at once. A shortcut another app holds shows the orange problem line under the row, and the notch stays click-only.
  - "Usage" (#488; Paper "Usage per agent, with accounts (2026-12-10)") has one card per agent switched on under Agents, Claude Code then Codex, 10pt apart, and is hidden when neither is on. A card is one row, the agent's name and a mini switch, off by default. On, it adds "Account", a menu of accounts by name and, for Claude Code, where each is used ("Acme Studio · Claude Desktop", "Personal · Terminal"), ending in "Add Account…" and, for an account signed in to here, "Sign Out of <name>", and "Limits", the "5-hour" and "Weekly" checkboxes. The agent's ring is on the strip only while the switch is on and draws only the windows checked; unchecking both removes it. "5-hour" is disabled, with hover text "Your <agent> plan has no 5-hour limit.", when the plan has none. While the account can't be read the ring is a dash and a problem line under Account says why, with a prominent "Sign In" or, after a refused Keychain read, "Try Again". While a sign-in waits, the line has a gray dot, "Approve in your browser…", "Copy Link" and "Cancel", and for Claude Code a second line, "Got a code instead?", with a field that takes the pasted code. VoiceOver names each control with its agent ("Codex weekly usage").
  - An option that applies to only one kind of display stays enabled and carries hover text saying what it does and where. Today that is Center label ("Text in the middle of the strip naming the top item. External displays only; on a MacBook the camera covers that space.").
  - The "Session list" section holds an "After each name" menu picker between Sort by and Group by: "Repo @ branch" (the default), "Repo", or "Branch". Directly under it, with no divider, a black sample row inset 10pt with 10pt below: a 30pt black rounded rect with 9pt continuous corners, 12pt horizontal padding and 7pt spacing, holding the chosen sprite idle in the first session colour, "Fix flaky tests" in 12pt #F5F5F7, then "· herdly @ main" (or "· herdly", "· main") in 12pt #8F8F8F on one line with tail truncation. It eases with the other settings motion, reads to VoiceOver as one element ("Sample row: Fix flaky tests, herdly @ main"), and is not interactive. It shows no work status (#418): it previews the "After each name" format, which a finished row's pull request form ("· checks passed · herdly#429") ignores, so a state there would hide the choice it previews.
  - "Keep new cards open" is the last row of "Session list": a menu picker of 3 seconds, 5 seconds, 10 seconds, a separator, then Until I act.
  - "Startup" at the bottom: Launch at login with a mini switch, plus the Login Items approval row and any error while macOS requires them.
  - "Updates" (#424, agreed 2026-12-10) follows Startup, only in a build that can update itself: "Check for updates daily" with a mini switch, then a row reading "Last checked today 14:30", "Last checked 9 Dec, 14:30" or "Never checked" with a Check Now button. When an update is waiting the row reads "Herdly 0.1.1 is available" and the button Show Update.
  - The last card (#527) has one row, "Uninstall Herdly", with an "Uninstall…" button in the destructive role; it reads "Uninstalling…", the pane is disabled and Settings stays open while it runs. Its confirmation and any problem are standard alerts on the Settings window. In the confirmation, Uninstall is marked destructive and Return doesn't choose it; Escape cancels.
  - No Status card, connection notice, or section footers. A disconnected agent shows only in the Agents pane.
- **Sprite picker:** a "Sprite" section with no footer holding five equal-width tiles in a row at 10pt gaps: Sheep, Critter, Sheepdog, Cow, and Blob. Each tile is a 76pt black well with 9pt continuous corners and the kind's idle frame centred at 6pt per cell in the first session colour, with its 12pt name 6pt below. The selected tile has a 2pt accent ring with a 2pt gap and a medium-weight name. Each tile is a button named for its kind.
- **Agents pane** (#481, Paper "Herdly Settings", page "Agents tab like Terminals (2026-11-25)", frames 01–02 and decisions A1–A9):
  - One card with no section header above it and one row per agent: Codex, then Claude Code, then one row per added Claude folder named "Claude Code · <path>". Rows match a Terminals host row: 38pt minimum height, 10pt side inset, inset dividers between rows. Below the card a "Tools" section header (13pt bold) carries "Optional · adds detail to finished rows" right-aligned in 12pt secondary text on the same line, 10pt above the GitHub card, with the same header spacing as other panes.
  - Each row: the app's own icon at 22pt with 5pt continuous corners (Codex: `app.icns` from the app with bundle ID `com.openai.codex`, not its ChatGPT bundle icon; Claude Code: Claude.app's icon), 10pt gap, the 13pt name, the status badge, a mini switch and the 22pt borderless ⋯ menu. No version, no subtitle. Without the app the icon falls back to a 22pt tile (Codex: near-black with a white `terminal`; Claude Code: #D97757 with a white `sparkle`). Icons are looked up off the main actor, cached for the launch and hidden from VoiceOver.
  - Badges use the Terminals pill: green Ready, orange Restart required or Needs attention, grey Off, and a small spinner until the first detection lands. VoiceOver reads the row as "<name>, <status>".
  - The switch shows whether Herdly's hooks are installed (its install record exists). Turning it on runs that agent's Configure; turning it off runs Undo Setup at once, with no confirmation. Turning it off stays possible whenever the hooks are installed; turning it on needs a first setup that can run now (a repair runs from its line's Configure instead), and otherwise the switch is off and disabled with the reason as a line under the row. It is also disabled while its Configure or Undo runs. VoiceOver names it "Herdly hooks for <name>".
  - Lines sit under the row with no divider, 6pt apart, indented to the name (42pt) with 10pt below. Restart required has one plain 12pt line with the command in monospace and no button: "Run `claude` in a new terminal tab to finish updating" (Claude Code) or "Quit and reopen Codex, or run `codex` in a new terminal tab, to finish updating" (Codex). Right after setup: "Run `claude` in a new terminal tab to finish setup", or "Quit and reopen Codex, or run `codex` in a new terminal tab, and allow Herdly's hooks if Codex asks". Never more than this one line for Restart required. Badge and line clear on that agent's first SessionStart afterwards, or after Claude setup on any hook event ([Claude setup](docs/claude-setup.md#states)). Other problems are Terminals problem lines: an orange dot and 12pt secondary text, with any fix button at the trailing edge. A status that needs a repair, new hooks, or other pending setup offers a small Configure button. Usage never does: an older setup without the usage bridge gets it automatically, and until then, or when its status line can't be wrapped, one grey-dot line says usage is unavailable. Grey-dot notes ask nothing: "Codex isn't installed", why usage can't be read, why setup can't run. Ghostty's Automation permission belongs to Settings › Terminals, not this row. The last setup action's failure stays as secondary selectable text under its row (Claude's under the default row).
  - A version line (Codex CLI, Codex desktop, Claude Code) reads "<app>: Update to <minimum> or later" and ends with one small bordered button: "Update" for Claude Code and a Homebrew-cask Codex CLI, "Open Codex" for Codex desktop; VoiceOver names the app ("Update Claude Code"). Updating: grey dot, "Updating…", button disabled. Opened desktop: grey dot, "Waiting for Codex to update itself", button enabled. Failed: red dot, "Couldn't update: <reason>", "Try Again". Success removes the line and the row reads Restart required. A Codex CLI installed another way has no button; a grey-dot note says Herdly can't tell how it was installed.
  - ⋯ holds Review Again, Show Setup Changes… (only while it applies), Show Diagnostics… (the versions, hook state, status, and for Claude the folder, usage and active sessions), and Add Another Claude Folder… on the default Claude row; an added folder's ⋯ ends with Remove Folder. Its VoiceOver label is "<name> actions". Show Setup Changes… and Show Diagnostics… open a sheet with exact, selectable monospaced text and a Done button (Return or Esc).
  - Haiku session names are always on for every configured Claude folder; there is no row or menu item for them. Usage has its switches under General.
  - The GitHub card (#417, Paper "Herdly Settings", page "GitHub status in Agents (2026-11-13)", frames 01–03) sits under the "Tools" header, 10pt below it. Its tile is near-black slate with a white `arrow.triangle.branch`, and its title is "GitHub".
    - No subtitle (#481, A9); otherwise the card is unchanged.
    - Status: green Connected, orange Sign in required, or gray Not installed. Gray Checking shows until the first check.
    - Gray Status unknown is not in the Paper frames. It shows when the sign-in cannot be read, or when the switch is off and no earlier check is remembered. It has no switch row unless the user has made a choice.
    - Its ⋯ menu holds Check Again, disabled while the switch is off, because then no `gh` runs. With the switch off the card shows the last check, or Not installed when `gh` is missing on disk.
    - Connected: one row, "Pull request status on finished rows", with a mini switch. It is on by default while `gh` is installed and signed in, and the user's choice is kept once made. Once the user has made a choice, on or off, the row stays in every card state, so a switch turned off can always be turned back on. Turning it on checks `gh` again.
    - Signed out: a "GitHub CLI" row with an orange dot and "Sign in from a terminal, then finished rows show pull requests". Under it, right-aligned, `gh auth login` in 12pt monospace with a small Copy button.
    - Not installed: the same row with a gray dot, "Optional. Install it to see pull requests on finished rows", then `brew install gh` with Copy.
    - Herdly never runs either command. Copy's VoiceOver hint says so.
  - Terminal status lives in Terminals, not here.
- **Notifications pane:**
  - "Sound": one card with a "Completions and questions" mini switch, an inset divider, then the sound tiles. "Completions": one card with the "Response length" segments. Clearing completions Codex marks read is always on and has no switch.
  - "Phone" (#352), after Completions: one card with an "Alert my phone when I'm away" mini switch (detail "Approvals, questions and completions, after <idle time> idle") and, while it is on, a "Topic" row showing the ntfy topic in 12pt monospace with a Copy button, detail "Subscribe to it in ntfy. Anyone with it can read your alerts." A failed test or Keychain error shows an orange problem line under the card. While it is on, "Send Test to Phone" sits beside "Send Test Notification". The card is hidden in current builds: `PhoneAlerts.featureAvailable` is off until phone alerts ship ([ADR 0019](docs/adr/0019-send-notify-only-phone-alerts-through-ntfy.md)).
  - "While paused" (#456), after Phone: one card with an "Approvals" row and a "Questions" row, 10pt inset divider between them, each with a two-segment control, "Still pop open" (default) and "Stay quiet". VoiceOver reads each control as "Approvals while notifications are paused" or "Questions while notifications are paused"; each row's hover text says what the choice does. There is no row for completions, which are always quiet while paused.
  - Below the cards, right-aligned 6pt lower: a "Send Test Notification" push button, with "Dismiss" before it only while the test notification is showing.
  - No footers.
- **Sound tiles:**
  - Every macOS system sound as a 120x28pt tile in a leading-aligned wrapping grid with 6pt gaps and 10pt padding inside the card. Tiles have 7pt continuous corners and 13pt names.
  - Unselected: primary at 4% (#0000000A in light mode) with regular primary text. Selected: an accent fill with white medium text. No check mark, play button, or Default label; Glass is the default selection.
  - Choosing a tile selects it and plays the sound once; it eases over 0.4 s and dips to 97% when pressed. While sound is off the grid is disabled at 50% opacity.
  - Each tile is a button named for its sound, with the selected trait when chosen, and reachable with Tab under full keyboard access.
- **Terminals pane:**
  - "Terminals" and "Multiplexers", each one card holding a row per shown app, with 10pt inset dividers between apps.
  - A row is at least 38pt tall with 10pt spacing: the 13pt name and an 11pt dim version (primary at 40%) on one baseline 6pt apart, then the status pill, the mini switch, and a 22pt borderless ⋯ menu.
  - Status pill: 11pt medium text, 7pt by 1pt padding, 5pt corners. Ready is green text on 12% green, Needs attention orange text on 12% orange, Not in use and Off secondary text on primary at 6%. A small spinner stands in while herdr's first scan runs. VoiceOver reads "Status: X".
  - The ⋯ menu holds Show Diagnostics… (the exact, selectable monospaced reasons in a sheet; disabled when there are none) and How Open Works… (the app's targeting rule and Open fallback as plain text in a sheet). Both sheets close with Done, Return or Esc. VoiceOver names the menu "<App> actions", and the switch "Enable <App>".
  - Problem lines sit under their row with no divider between them, 12pt with an orange dot, 10pt above the next divider. A denied Automation permission ends its line with a small Open Settings… button; a herdr command follows its line in 12pt monospace with a Copy button.
  - An app Herdly can't find has its line first, ending with a small Choose App… or Choose File… button, which VoiceOver reads with the app's name (#517). A chosen app's folder follows the version in the same 11pt dim text, on one line cut in the middle, with the whole folder in its tooltip; its ⋯ menu gains the same Choose item.
  - No footers, and no separate Version, Permission, or Status rows.
  - Reduce Motion keeps only the crossfade.
- **About pane** (#483, Paper "Herdly Settings", page "About redesign (2026-11-25)", frame "01 · Proposal · About (A)" and decisions AB1–AB5, decided 2026-11-25):
  - **AB1 · Hero**, centred: the bundle's app icon at 136pt, then 14pt below it the herdly wordmark at 128x46pt, drawn in code from `docs/brand/herdly-wordmark.svg` in the primary label colour (white in dark mode, black in light). Icon and wordmark read to VoiceOver as one image, "Herdly". Then 8pt below, the tagline "One notch for every local agent session: what's working, what needs you, and a way back to it." in 14pt secondary text, at most 330pt wide. No sprite.
  - **AB2 · Version pill**, 18pt below: a capsule on the section fill with a faint hairline, "0.1.0" in 12pt monospaced primary text and " (build N)" dimmed (`CFBundleShortVersionString`, `CFBundleVersion`), then a `doc.on.doc` glyph. A click copies "0.1.0 (N)", and the pill reads "Copied" for 1.5 s, announced to VoiceOver; the copy glyph turns to a checkmark while it reads Copied, and the capsule keeps its width. Without a version it reads "Development" with no build.
  - **AB3 · One link**, 16pt below: "Send Feedback" in link style opens the Send Feedback window. No What's new or Acknowledgements link.
  - **AB4 · "Works with"**: one card with three rows, Agents, Terminals, Multiplexers, each label in a fixed 92pt column. Values are non-interactive 12pt tags (quaternary fill, 7pt corners, 9x4pt padding, 6pt apart), right-aligned and wrapping. Agents are Codex desktop, Codex CLI, Claude Code and Claude Desktop; Terminals and Multiplexers list every host whose Settings card is shown, in Settings order.
  - **AB5 · Footer** pinned to the bottom of the pane: "Made for people running more agents than tabs." in 12pt secondary text on the left, the Quit Herdly push button on the right.

## Menu Bar Item

The status item opens a standard native menu, in this order: the "Herdly" heading, "Settings", "Show notch on" (a submenu of Follow pointer and the attached displays), "Pause notifications", "Mute sound" (checked while muted), a separator, "Check for Updates" (#424, only in a build that can update itself; "Update to 0.1.1" while a found update waits), "Send Feedback", a separator, and "Quit Herdly" (⌘Q) (Paper "Herdly Settings", page "Send feedback (2026-11-24)", frame 01).

- **Pause notifications** (#456): a submenu of "For 1 hour", "Until tomorrow", and "Until I resume". While paused the item has no submenu and reads "Resume notifications (paused until 14:30)", the time in the user's short time format and the weekday too when the end is on another day, or just "Resume notifications" for Until I resume; choosing it resumes. The title is redrawn each time the menu opens. Nothing on the strip shows a pause.

## Onboarding Window

Opened by the first launch with no setup (#516; Paper "Herdly · First-run onboarding (2026-12-10)", frames aTJ, aU9, a17Q, a1LD, aVN, a13W, a1J7 and aUY; for choosing a terminal, #517, a11Q, a1A7, a1CH, a1ER and a1H1; for starting sessions, #518, aWC, a1MF and a1NU). It uses the Settings window's materials, not the notch's. Behavior is in [First launch](docs/product.md#first-launch).

- **Window:** 540pt wide, sized to its step, titled and closable with a transparent title bar; #131313 in dark mode like Settings. Content starts 44pt down with 32pt side, 8pt top and 28pt bottom padding and 18pt gaps. A step taller than the display scrolls above the footer.
- **Type and cards:** a 22pt semibold title and no subtitle. Rows sit in cards on the section fill with 12pt corners, 14pt side padding and hairline dividers; names are 13pt, statuses 12pt secondary, switches mini.
- **Footer:** 60pt under a hairline, with one secondary button on the left and one prominent button on the right, 28pt high with 7pt corners, at 40% opacity when disabled. Return presses the prominent button, Esc is Set Up Later on the first step and Done on What changes, ⌘[ is Back, and ⌘W closes.
- **Welcome:** "All your agents, in one notch" over a black sample of the notch with four sessions: display only, read by VoiceOver as one element.
- **Agents:** 52pt rows with a 28pt app icon. A missing agent has a plain symbol tile, a dimmed name, "Not installed" and a disabled switch. "See what changes…" is a link under the card; it opens What changes in the same window, with 40pt rows of a monospaced path and what is added.
- **Terminals:** 38pt rows: Ghostty, Terminal.app, iTerm2, WezTerm, Rex and Herdr app, then tmux, Zellij and herdr under a "Multiplexers" heading. "Not found" sits before the switch until it is turned on. A chosen terminal's folder takes that place in the same text, on one line cut in the middle, with the whole folder in its tooltip.
- **Problems:** a 12pt line in the attention color under its row, without a dot, and at most one 22pt button at its trailing edge: Open Settings…, Choose App… or Choose File…. VoiceOver reads a Choose button with the terminal's name. The picker is a sheet on this window, headed "Choose <name>", with a Choose button.
- **Start your first sessions:** the 52pt agent rows, then a card with 44pt rows Open in and Folder. Their menus are 24pt high with 6pt corners, 10pt side padding, a 10% primary fill and up/down arrows; a long folder is cut in the middle. After the click a 12pt status replaces each switch: Starting or Opened in secondary, Started in green (#4ADE80 in dark mode), and Didn't start, Didn't open or Not confirmed in the attention color. Didn't start and Didn't open have a 22pt Try Again button 12pt after them. A 13pt secondary line may follow the cards. Continue stands alone in the footer.
- **Ready:** 44pt rows for Open at login and the notch's shortcut.
- **VoiceOver:** each row is one switch, read as its name, then its status. A new step moves VoiceOver to its title.

## Send Feedback Window

Opened from "Send Feedback" in the menu bar item (Paper "Herdly Settings", page "Send feedback (2026-11-24)", frames 02–05). It uses the Settings window's materials, not the notch's.

- **Window:** 460pt wide, sized to its content, titled and closable with a transparent title bar; #131313 in dark mode like Settings. Reopening while it is open brings the same note forward; closing discards the note.
- **Header:** the app icon at 64pt and "Send Feedback" in 20pt semibold, with no subtitle.
- **Fields:** "Kind" (Bug, Idea, Something else) and "Part of Herdly" (Not sure, Notch, Approvals, Questions, Completions, Settings, Terminals, Phone alerts) as full-width menu pickers, each on its own row; "What happened?" as a 120pt text area with 7pt corners on the section fill, focused on open, with a placeholder; "Screenshots" as a dashed drop zone with Choose…, which becomes 72×48pt thumbnails, each with a remove button, and a dashed + tile. The label's right side reads "Up to 5 images", "N of 5", or, in orange, why a file was turned away.
- **Include app details:** a card with a mini switch, on by default, and a "Show what's sent" link that reveals the exact monospaced lines: Herdly version and build, macOS, Codex and Claude Code connection and versions, and whether Ghostty is on. Never prompts, code, paths, or session names.
- **Include diagnostics** (#424, agreed 2026-12-10): a second card of the same form, its switch off, with the line "Herdly's recent events and errors. Never your prompts, commands or file paths." Its "Show what's sent" lines read "12-10 14:02  Codex: connected"; more than eight scroll in a 130pt box that starts at the newest. With nothing recorded the card is disabled.
- **Footer:** a hairline, then Cancel (Esc) and the prominent Send Feedback (⌘↩), disabled until the description has text. While sending it reads "Sending…" and the fields are disabled. A failure keeps the note and puts an orange-dot line on the footer's left ("Couldn't send: … Your note is kept."), and the button becomes Try Again.
- **Sent:** the form is replaced by a green check in a 44pt tinted circle, "Thanks, it's sent", one line naming what went ("Your bug report about Approvals is on its way, with 2 screenshots and app details."), and Done (Return).

## Question cards — Paper redesign

The Paper reference, accepted on 2026-10-16, supersedes the earlier question-card composition. It applies to Codex and Claude, in spotlight and the full queue. Other card types and the shared strip retain their existing typography and layout.

Question cards use bundled JetBrains Mono Regular and SemiBold (v2.304, OFL-1.1), at 10pt for rail headings and recommendation labels, 11pt for options and metadata, and 12pt for the session heading and question. The reference's 560pt body is a visual comparison size, not a replacement for the user's Standard/Wide/Extra wide setting. Keep the existing session color and chosen sprite; the reference's amber is one session, not a global accent.

Reading order: session heading with project/branch and age; source and working directory; question rail with answer summaries; the viewed question; full-width option wells; typed answer when supported; Open left, then Dismiss and Next or Send right (#321, #382). Use 14pt section gaps, 10pt question-to-options spacing, 4pt option gaps, 8pt horizontal/7pt vertical option padding, and 5pt control corners. The shared panel retains its placement contract and housing shape. Real metadata alone populates the heading; missing fields are omitted.

The viewed rail segment is bright. Earlier answers live beneath their segment heading; an unsent daemon draft is changed by reopening its step and selecting again (#321). Long content wraps, and the rail stacks when its headings cannot fit horizontally. `Recommended` is separated from an exact trailing ` (Recommended)` in an agent-supplied label for display only; the original label remains the answer sent. Selection uses the session body color and black ink, with a spoken selected value. A reviewed terminal answer stays selected but cannot be pressed or typed over. Unknown, unavailable, and unconfirmed states retain their explanations.
