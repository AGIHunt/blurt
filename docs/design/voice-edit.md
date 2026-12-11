# Voice edit: say what to change (2026-12-10)

Dictate, see a wrong name, and say “阿灵是王字旁那个玲” or “make the last sentence shorter”: the text in the field changes. Same idea and
same words as Blurt Keyboard's 修改 (`~/workspace/blurt-keyboard/docs/design/edit-and-talk.md`), on the Mac, Windows, Linux, and from the
iPhone and Android remotes. Built and shipped on all five together (founder, 2026-12-10).

## Decisions

| Question | Decided | Why |
|---|---|---|
| How it starts | A key of its own: ⌥E (Mac), Alt+Shift+E (Windows, Linux), 修改 on the phone. Tap to start, tap to finish; or hold it and let go | Blurt never guesses whether words are text or an instruction. A guess wrong once writes an instruction into somebody's chat |
| What it changes | The selection; with nothing selected, the text before the cursor (its last 2,000 characters), and the rest of the line when the cursor is inside one. What was dictated last is marked, so “刚才那句” means it | The keyboard's rule, from its users: several takes, then one edit over all of them |
| When it writes | Single words, names, numbers, sentences: at once, with Undo. The whole text's tone, length or language, or more than half of its words: shown first, written on Apply | The keyboard's Apply gate (its §3.6). A fix you can see in place needs no question; a rewritten message does |
| Which model | The user's cloud service: the one that polishes, else the one that translates, else the best one connected (also when polish is set to run on the computer: pressing the edit key is its own ask). None connected: the line says so, with Set Up… | Needs a model that follows instructions. The local ones were never measured for this |
| Where the phone's words go | To the computer, as dictation does. The computer recognises, edits and writes; the phone has the key, the microphone and the answer | One implementation, and the text is on the computer |
| On a field Blurt can't read | See below. Never a guess at what is there | |

## One implementation

`skills/blurt/scripts/voice_edit.py`, behind `polish.py serve`'s `edit` command, for all three computers. Request:

```json
{"cmd": "edit", "target": "…", "kind": "selection|beforeCursor|lastInsertion", "instruction": "as recognised, not polished",
 "before": "", "after": "", "just_said": "", "vocab": [{"term": "…"}], "cloud": {…}, "timeout": 10}
```

Answer: `{"ok", "kind": "replace" | "rewrite" | "none", "start", "end", "text", "result", "changes": [{"old", "new"}], "brief": [{"old", "new"}], "remember", "reason", "ms"}`.
`brief` is for the line that says what was done: the first two different changes, a long one cut down to the words that differ (16 characters at most); empty for a rewrite.
`start`/`end` count UTF-16 units of `target` and are the smallest single span that holds every change: the app selects it and pastes `text`
once, so one ⌘Z also takes it back. `result` is the whole target afterwards (for fields written whole, and for the preview). `none` has a
`reason`: `no_change`, `not_found`, `bad_answer`, `overlapping`, `empty`, `too_long`. A failure of the service is `ok: false` with `code`
`cloud_auth`, `cloud_rate_limited`, `cloud_timeout`, `cloud_network`, `cloud_server`, `cloud_config`.

The prompt is `voice_edit_prompt.txt`, the keyboard's word for word but for “computer”. The answer comes in pieces anchored on text, not as
offsets or the whole text (the keyboard's §11.8 has the measurements). Cases: `tests/fixtures/voice_edit.jsonl`, 98 of the keyboard's, none
of them anybody's real text; `tools/voice-edit-eval.py` runs them against a real service.

## The app's side (the same on every computer)

1. **Key down.** Nothing is listening: start a take that listens like any other (same sounds, ears, Esc, 5-minute limit, live words), marked as an
   edit: no polish, no structuring, no translation, no paste. The ears and the live line say it is an edit. A dictation is listening: the key
   does nothing. An edit is listening: finish it. Key up 0.3 s or more after the key down that started it: finish it (hold to talk).
   No cloud service connected: say so with Set Up…, and don't listen.
2. **The words are in.** They are the instruction, never typed, never in the history. Nothing heard: the usual line.
3. **Find the target** in the field that has the focus now (read fresh, after the words, so typing or selecting meanwhile counts):
   selection → `selection`; else text before the cursor → `beforeCursor`, `just_said` = the last dictation when the text ends with it exactly
   and it isn't all of it. Cursor inside a line and not right after the last dictation: the rest of the line joins the target.
   Blank field: “nothing to edit”.
4. **Ask** (`edit`), with “Editing” in the island. Esc cancels.
5. **Write.** Read the field again: the target must still be there, unchanged, at the same place. Select `start…end` in it, paste `text` by the path
   dictation uses (the user's clipboard comes back after). Changed meanwhile: nothing is written, and the line says so.
   A field that still reads as before 0.6 s after the write didn't take it: the result is copied, and the line says so.
6. **Say so**, and say what: “三点 → 四点 · Undo”, for several “三点 → 四点 · 3 changes · Undo”, “Added “…””, “Removed “…””, after Apply “Applied”. Undo puts the old text back in the same span, only while the new one is still there. After an edit the last
   dictation's own text is followed (so a second “刚才那句” works) and reformat-last forgets it.
7. `rewrite`: the island shows the new text with Apply and Discard, written only on Apply, by step 5. The edit key pressed again while it shows
   starts a new instruction on the same text and drops the preview.
8. `remember`: with learning on, the names go to the word list as learning from the user's own fixes does (the same call, the same line).

### Selecting what is replaced (2026-12-10)

The founder's first real edits, in Claude's message box, all failed once or twice: “Can’t edit here”, with the words left selected. The end-to-end tests
had only a native text view. Claude, Lark, Notion and VS Code are Chromium, and there (measured in Chromium 1255, in its own process behind everything):

- **A selection is reported late.** The page has it within 60 ms (24 of 24); Accessibility never says so at the first look (0 of 48), usually 3–16 ms later, and in some
  windows more than half are not reported within 0.6 s. Asked the same again every 40 ms, 159 of 160 are. So: ask, look every 5 ms, ask again, for 0.5 s.
- **Positions leave out the breaks between paragraphs** that the text itself has: past the first paragraph “三点” selected “点开”, and the box said it did as asked.
  It can be asked what it has at a position; `FieldPositions` sets that text beside the one it reads. This also puts the cursor right for dictation's fit.
- **The end of a paragraph is also the start of the next one**, and a selection goes to the next: a paste there would join the two. The selection stops one character
  short, and one ⇧→ takes the last.
- **The words are compared, not only the place**, wherever the field can say which words it has selected.
- Not reported in time: one ⌘C, and what it copies must be those words. The field can't be asked to select at all: the arrow keys walk there (400 presses at most), then the same ⌘C.
  Neither in a code editor, where ⌘C with nothing selected copies the line. None of it works: nothing is written, the result is copied, and the cursor goes back where it was.

`tests/test_web_field_select.py` runs the app's own code on a real Chromium, whose page says what is selected: 352 of 352 at the first try, median 6 ms, longest 31 ms.

**Safari's engine (WebKit) is different** (the founder's draft in the WeChat Official Accounts editor, 2026-12-10: “Can’t edit here”). In a rich text box a position
asked for is counted from the top of the page, a position read from the box, and a picture or an empty paragraph counts differently from the text. Asked for “已经输入” in a
page like that one it selects “对于已经” and says it has “已经输入”. With words above the box it is further off: in that draft the cursor at the end read as 434 of 450.

- Its **text markers** are right. `MarkedText` sets the text between them (an object sign for a picture, “1. ” and “• ” before a list's lines) beside the text the box
  reads; the marker for a place is found by halving (0.1 ms a step), and what is selected is read back as markers, never as positions. The live transcript's place at the
  caret uses them too.
- A plain text box there keeps its positions, which are right; its markers lead nowhere, and that is how the two are told apart. Chromium has no markers by number.
- The first word of a table's second cell can't be selected: WebKit takes the cell before along. It says so, so nothing is written there.

`tests/test_webkit_field_select.py`: the same paragraphs, pictures, lists and a table in a web view of our own: 80 of 80 at the first try, median 2 ms, and writing over the
words joins no paragraphs. Not run in the real editor: that needs the founder's account.

The ⌘C and the arrow keys have not been run on a real app yet (a test build presses nothing).

### Fields that can't be read

WeChat's input box gives Accessibility no text, and a terminal's value is its whole screen. There the app only knows what it typed.

- **Terminals** (`isTerminal`, the list dictation uses): the target is the last dictation (`lastInsertion`), with the dictations right before it when nothing was typed in
  between (`beforeCursor`, the last one marked), only while nothing else was typed or clicked since
  it went in, it has no line break, and it is at most 400 characters (a long or multi-line paste is one “[Pasted text]” block in Claude
  Code and Codex, and deleting it character by character would eat what is before it). Written by that many Backspaces, then a paste.
  Where the screen can be read it must show that dictation (line breaks and drawn boxes ignored): vim in normal mode takes a paste for commands.
- **Other unreadable fields:** ⌘C first: text comes back → the user's own selection, `selection`. Nothing → ⌘A, ⌘C: the copy counts as the field only when it
  contains the last dictation; then it is the target (`beforeCursor`) and `result` is pasted over the selection that is still up. Otherwise →
  to put the cursor back, and nothing is written. The user's clipboard is held and put back as for a paste.
- Neither possible: “Can’t read the text here. Select it first.”; in a terminal “In a terminal, you can only edit what you just dictated.”, since a
  selection there is never read and selecting first was no help / with a last dictation that can't be replaced safely, the edited text is
  copied, and the line says so.

### What the island shows (decided by a blind review, 2026-12-10)

Four simulated users (subagents: a developer, an operations person, a 60-year-old consultant, an English-speaking Windows user) went through every screen.
All four said the same four things, and these are the rules that came of it:

1. **Nobody would find ⌥E.** When a dictation lands, a button **修改 ⌥E** is beside its words for 6 s (longer while the pointer is on it). It is clicked without
   the field losing the focus, and typing, clicking elsewhere or sending takes it away. Two wanted it every time, two only at first: it stops after the key was used three
   times, or after it was let pass twenty times in a row; a click starts that count again. Not shown without a cloud service.
2. **A pencil in the ear didn't say that this is an edit, and nothing said how it ends.** Under the live line: “修改” at the left, **取消 Esc** and **完成 ⌥E** as
   buttons at the right (the same words as the phone). While the answer is on its way the row says “正在修改” and has only Cancel. Shown also when live words are off.
3. **“1 change” wasn't believed.** The line says which (rule 6 above), and Undo names ⌘Z where the app's own undo does it (not in a terminal).
4. **On a rewrite's preview they would press ↩, and feared it sends the old message.** ↩ is Apply and Esc is Discard, and the buttons say so, for as long as nothing else was
   typed or clicked and the same app is in front; after that both keys are the app's again and the buttons stop naming them. Not for an edit the phone asked for.

Four fresh simulated users then read the new screens cold: all four knew how to finish, how to drop it and what ↩ does on a rewrite. What they still named, and what
became of it: the button beside the words went too soon (3 of 4: 4 s became 6), Undo too (8 s now), the lone Edit button on the phone was in the way (3 of 4: 30 s at most, was
2 minutes), Undo and Edit too close on the phone (2 of 4: 16 pt apart). Two also wanted to see the whole corrected sentence: it is in the field, which their pictures didn't show.

**⌥E and é.** On a US keyboard ⌥E types é. The default is ⌥E only for somebody with Chinese, Japanese or Korean among their languages and none that writes é; everyone else gets ⌥⇧E (as on Windows): a reviewer who writes only English still types é for colleagues' names. The key can be changed or turned off
like the others.

## The phone

`session.features` has `edit` on a host that can do this; without it the phone shows no 修改 at all. Messages (docs/design/remote-protocol.md):

- phone → computer: `editKey(down:)`, the same rule as the computer's own key (tap, or hold), heard through the phone's microphone when that is on, exactly
  as `dictationKey`. `blurt(editApply | editDiscard | editUndo)`.
- computer → phone: `edited(outcome:changes:text:)`. `outcome`: `applied` (`changes` places; `text` = “三点 → 四点” when it is one word for another), `preview` (`text` = the new text, waits for editApply /
  editDiscard), `copied`, `undone`, `nothing` (no change came of it), `failed` (the line the island shows comes as `notice`, as for every
  other failure).

### Where 修改 is on the phone (decided by a blind review, 2026-12-10)

**Not a key that is always there. It comes when a dictation lands, beside the words that landed.** Main keeps the keys it had, every one in its
place; 修改 is in the key picker for whoever wants it as a key.

Six simulated users (subagents: a developer on the sofa with a big screen, an operations person in WeChat all day, a first-time teacher, a left-handed
58-year-old with a small phone, an English-speaking Windows user, a designer who uses Cards all day) walked the same tasks over real renders, each in
another order. Sum of ranks, 6 is best: after a dictation **10** (first for four), both places 13 (first for two), always on Main over the talk
key 15, in the dock beside the talk key 22. Why:

- An idle “修改” was read as “change the keys' layout” or “type the fix by hand” by four of six. Beside the sentence, all understood it.
- Over the talk key it catches a slip of a thumb that isn't looked at, and a long dictation becomes an instruction.
- It moved keys people know blind: Cards, ⌘R, ⇧Tab.
- The two who wanted a key correct names all day, and asked what to do once the line is gone. So the button outlives the text:

1. A take lands: its newest three lines and the **Edit** button, in one card over the tabs' row. After 8 s the text goes and the button stays, alone, in
   the very same spot, until ↩ is pressed on the phone, another app comes to the front, another take starts, the session goes, or 30 s pass. Moving the
   cursor, selecting and other keys leave it: that is how one gets to the place to change.
2. The button is 44 pt or more tall and at the thumb's end of the card: right, and left for a left-handed layout. It never moves between the states below.
3. Listening: the button is mint, with the level, and says **完成 / Done**: none of the six was sure that pressing “正在听” again finishes. **取消 / Cancel** is in the
   card beside it, a real button as tall as Done (it was small text in the middle of the screen), not next to Done's edge.
4. `applied`: “3 changes”, with **Undo** and **Edit**, so three fixes in a row need no other way in. After 8 s: the Edit button alone, by rule 1.
   `undone`, `nothing`, `failed`: the line, then the button alone again. A failure is a line in the card, never an alert to dismiss.
5. `preview`: the new text with Discard and Apply, as before; afterwards rule 4 or the button alone.
6. Upright, sideways and full screen are the same; over a picture the lone button is as see-through as the full-screen talk key.
7. A deck with the Edit key from the picker: the key and the card are one thing, either finishes what the other started, both show the same state.

**Over the computer's picture (founder, 2026-12-11).** The card took 16 % of an upright phone's picture (14 % on its side) for 8 s after every change, and said what the picture
under it showed already. Three ways were drawn over the founder's own screenshots, in real time: only the buttons, one see-through line for 2–3 s (two texts over each other:
neither reads), or the buttons off the picture. With the picture on:

- A dictation lands, or a change is undone: the Edit button alone, at once. `applied`: the check, Undo and Edit, no wider than they are (5 %), for **4 s**, then the button alone.
- **A touch on the picture ends whatever is said**, except a rewrite that waits for its answer.
- What the picture doesn't show keeps its words: an instruction being said, a rewrite, why nothing changed (a card no wider than its one line).
- **On its side the buttons are off the picture altogether (founder):** Edit takes **Find Pointer's place in the rail**, and Undo, or Cancel while it listens and works, takes
  **Settings'**. Drawn first in the rail's empty middle, which is the Dynamic Island: a screenshot doesn't show it. So Find Pointer can't be reached for up to 30 s after a
  dictation, nor Settings while there's something to undo or cancel; both are rarely wanted then. Undo stays its 8 s there, and a touch on the picture leaves it. A button
  that has just come takes no touch for half a second: that one was meant for the other (`EditRail`, both phones).
- What still has words on its side (an instruction, why nothing changed, a rewrite with its own buttons) is a card at the picture's right, whichever way round the phone is: what's
  being written starts at the left.
- Full screen has no rail: the card and its buttons are over the picture, as upright.
- With the picture off nothing has changed: the words are how one knows what landed.

What it costs: a wrong change has to be seen in the picture. VoiceOver and TalkBack still say it.

(Later on 2026-12-10 the iPhone's dock became two rows with the talk key beside both, 90×101 pt at 402: [remote.md](remote.md) §Layout. What follows is
how one row got its 72 pt, which the computer keyboard still has.)
The **talk key** is 72 pt wide upright on a 402 pt phone (`talkSpan` 2.2; the dock's nine keys 30 pt), and never narrower than a grid key on any width: 72 pt 10,
two rows tall 13, 66 pt 17, 60 pt 20. The tall one divided them (three firsts, two lasts: it takes ⇧Tab's place and reads as a hole in the grid).

iPhone (`Model/EditTake.swift`, `Talk/EditCard.swift`; Android follows the same rules):

- The computer only says that something listens, so a take counts as an edit when this phone's 修改 key asked for it in the last 5 s or is still down.
- One key listens at a time. While an edit listens the talk key is dimmed and dead, and of the chips only Cancel shows; while a dictation does, 修改 is.
- The card is as wide as the stage, up to 440 pt, 8 pt off its edges, and on the talk key's side (sideways that's the end away from the island, for either hand). The
  button's place is measured from that corner, so the card grows upward and the other way.
- The Edit button is never bigger than the talk key: 72 × 44 pt, or as wide as that key where it is narrower (61 sideways, 69 at 320 pt, 52 there under the computer keyboard), where the word is there
  without its mark. On an iPad's computer keyboard, where that key is one of the top row's (from 35 pt wide, 36 or 40 tall), it is as small as the key, its word down
  to 11 pt, and still takes a touch 44 pt across. It was 112 pt, and the founder asked why it was bigger than Talk. At work it only turns, and “Editing” is in the card. Cancel and Undo are no wider than it.
- On an iPad the talk key is as wide as the page keys over it (75 pt; it was a fifth of its half, 43), and space, esc, ⌫ and ↩ share the rest of that half.
- The card covers no more of the picture than it must: three lines only where they fit under it, else the two that fit beside the button, and while listening
  one. Cut at the front, on a whole word: the newest words are always there.
- `applied` with a `text` shows that change (“三点 → 四点”) in place of the count: one line, on a row of its own where it doesn't fit beside Undo and Edit (16 pt apart), cut in the middle.
- ↩ is what sends: with ⇧ or ⌥, also held on their own, it's a new line and the button stays. The first `front` of a session is no change of app.
- Each `edited` brings the button for another 30 s, also when the edit began with a deck's key. While the edit is made the button says so and is dead.
- The words of `typed` and `applied` stay 8 s, a sentence (`copied`, `failed`) 6 s, the other results 4 s, longer under VoiceOver; the button stays on (rule 1). `preview` stays until Apply, Discard or another take, through the app
  going to the background while the session is kept, and goes with the session. Its text fades at the bottom while there is more to scroll to.
- `nothing` after the phone's own Cancel or Discard says nothing. A `notice` that comes as an edit ends is why it `failed`: a line where the words are, 6 s,
  not the alert other notices get. `failed` with no `notice` before it says “Couldn’t edit the text. Try again.” `copied` says the text
  is on the computer. A result is never cut: where it would take more than three lines beside the button (English, the largest text, 320 pt), it goes over it.

Android: `core/VoiceEdit.kt` (the rules above), `talk/TalkPress.kt` (what the talk key and 修改 share), `talk/EditLine.kt` (the text and its button, the
results, the preview). With a screen reader on, the results stay until the next take.

- The button's size is the iPhone's rule (`PadLayout.editButton`): 72 × 44 dp, or the talk key's width and height where those are smaller (64 wide at 360 dp and in full
  screen, 52 at 320, 56–63 sideways), the same in every state. The mark goes before the word is touched; with large text the word is set smaller and the button stays,
  where the iPhone's grows as far as the word needs. Beside a talk key smaller than a thumb it still takes a touch 44 dp across.
- While the edit is made the button has only the ring, and “正在修改 / Editing” is right beside it in the card, under what was said.
- The lone button over the picture is the slab's colour at 0.8, as the iPhone's. Android's full-screen talk key is at 0.59; at that the word washed out over a white page.
- `applied` has a mint check before its line, as on the iPhone; no other line has one.

## Windows and Linux

The rules are in `dictation/edit.rs` and `edit_target.rs` (no machine needed, tested on any computer), the flow in `dictation/engine/edit.rs`, what
each platform reads and presses in `insert_win.rs` / `insert_linux.rs`. Alt+Shift+E. Where it isn't as on the Mac:

- **Line breaks** go to the model as `\n`. A Windows field may hold `\r\n` or `\r`; positions come back into the field's own text.
- **Copying the selection**: Ctrl+C only in chat, mail and notes apps Blurt knows. Elsewhere Ctrl+Insert, which no terminal takes as an interrupt, and no
  Ctrl+A: an app Blurt doesn't know may be a terminal or a list of files. In a code editor that can't be read, the line says voice
  editing isn't available in this app.
- **A terminal** is known by its program, or by what has the focus (Windows: the console's window class; Linux: AT-SPI's terminal role). The last dictation is
  taken back only when the screen shows it, or where the screen can't be read, in the terminals known to take Blurt's paste.
  The dictations right before it count too when no key or click came between them (2026-12-10, as on the Mac), up to 400 characters in all.
- **Clicks** are listened for only while a take, an edit or a dictation that could still be taken back needs to know of one (Windows: a mouse hook; Linux: the
  pointer devices).
- **Linux without access to the keyboard devices** (the portal's shortcuts only) can't know of keys typed since. The last dictation is never taken back there,
  a selection is copied again and compared before it is replaced, and there is no Undo for it.
- **A field is selected by its position, then read back** before anything is pasted over it, for up to 400 ms. It can't be selected: the result is copied.
- **After the write the field is read again.** It still shows the old text: “Can’t edit here. Result copied.”
- **The island's buttons** are in the live panel of the overlay page (`livewords.ts`, `.live-foot` in `island.css`); its window takes the pointer only over
  what it reports as drawn, so each button is reported, and a click never takes the focus. 修改 is beside the words where there is room, else on a row under them.
  It comes once the paste is done: at once where the field shows the text, up to 1.5 s later where it can't be read (the clipboard is put back first). Not where
  Blurt can't tell that the text arrived.
- **Enter and Esc over a rewrite** are kept from the app by the keyboard hook on Windows (`PreviewKeys` in `edit.rs`, asked about every key: the same window in
  front, no key or click since, no modifier; the key's repeats and its release are kept with it). **Linux has neither, and its buttons name no key**: reading the
  keyboard devices can't withhold a key, and the portal has only shortcuts with modifiers. An Enter that also reached the chat would send the old text.
- **Esc while the answer is on its way** is kept from the app on Windows, as while it listens: Cancel says Esc, and in Claude Code the same Esc would stop the program. On
  Linux no Esc can be kept, here or while a take listens: it cancels, and the app gets it too.
- **“Show text as you speak”** (`record.live_text`) now holds for dictation here as well; it was ignored. Off: no live words and no 修改, only an edit's own row.
- **The phone's keys** are injected past both listeners, so the host asks the app about its Esc before it sends it (`App::escape`): one that cancels a take, a
  voice note in its first seconds, an edit or a held preview never reaches the program in front, pressed, held or leading one of the deck's keys. The same on both.
- **Linux can't say where a click landed.** One that comes while the pointer is on 修改 leaves the button up, and isn't counted once it proves to be that button's.
- A take said while an edit is at work waits for it. When everything was selected to read the text and a rewrite comes with such a take waiting, the rewrite is
  copied instead of shown: the take would be typed over all of it.

**Run on real machines, 2026-12-11** (Windows Server 2022; Ubuntu 26.04 with GNOME on Wayland; a recorded voice as the microphone, a service of our own that answers by
rule). Right at the first try, each with two dictations and three edits or the other way round: Notepad, a page's textarea and rich text in Edge, the console; GNOME's text
editor, the same two pages in GNOME Web (three runs), a textarea in Firefox, the Ptyxis terminal. What it took:

- **Edge counts a bullet and an @mention as characters that aren't in the text**, so after a list every place was off and nothing was written. Each end of the selection
  is now moved by what its text is short of, until it isn't (`settle`, `span_range`); dictation's reformat uses the same.
- **GNOME's editor has its page read-only while it loads a draft.** The focus comes at that moment, and what it said then was kept: no edit there. Asked anew each time.
- **A page in a GTK app** (GNOME Web) says nothing when its window gets the focus back: only the view around it does. The field is looked for inside it
  (`holds`, `page_field`), and the app is named, not the proxy its page speaks through (`app_of`).
- **Rich text in Firefox** (and Chromium on Linux, not run) gives each paragraph as an object of its own. The one with the cursor is read and edited (`paragraph`); words in
  another paragraph are “not found”.
- **Right Alt opened Firefox's menu bar** and the words of the dictation went nowhere: the key that should have prevented it was F24, which means nothing in Ubuntu's keymap.
  A tap of Ctrl does (14 of 14, F24 0 of 9).
- Not run: WeChat, a real model's answers there.

## Words

The Mac's strings are the standard (`dictation.edit.*` in `Dictation.strings` / `.stringsdict`, `capture.action.edit*` in `Capture.strings`);
every other end uses the same words.

## Not measured yet

Filled in as they are run: the eval on this project's path, WeChat and terminals on real machines, times at key-up.
