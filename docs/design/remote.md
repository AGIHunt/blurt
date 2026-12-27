# Design: Blurt on the phone (trackpad, keys, microphone and the computer's screen)

2026-11-09: no longer iPhone + Mac only. Any phone (iPhone, iPad, iPhone Duo, Android phone, tablet, foldable) drives any computer
(Mac, Windows, Linux) over one protocol: [remote-protocol.md](remote-protocol.md). Per platform: [remote-hosts.md](remote-hosts.md)
(the Rust host), [remote-windows.md](remote-windows.md), [remote-linux.md](remote-linux.md), [remote-android.md](remote-android.md);
latency and data: [remote-realtime.md](remote-realtime.md). What follows was decided on iPhone + Mac and holds everywhere unless a
section says otherwise.

The app is called Blurt on the iPhone too (it was Blurt Remote while in development; the code keeps `BlurtRemote`). Until it
is on the App Store, people build it themselves: [apps/ios/README.md](../../apps/ios/README.md). Settings → Remote Control links there (renamed from iPhone on 2026-11-09, since Android phones pair with a Mac too; then 手机和电脑 / Phones and Computers, and on 2026-11-20 远程控制 / Remote Control, where the Mac lists every device on its page).

2026-11-07. Status: used on an iPhone 16 at home. The screen features and everything away from home are tested on the simulator only.

Who it's for: someone sitting 1–2 m from a mirrored big screen, phone in hand, talking to agents. Eyes are on the Mac.
That one fact decides most of this: keys must be hit without looking, and feedback belongs on the Mac.

Parts: `apps/ios` (the iPhone app, UIKit main screen + SwiftUI sheets), `Sources/BlurtRemoteKit` (wire format, crypto, key
names; builds for both), `Sources/BlurtApp/Remote` (the Mac side), `Settings/RemotePane.swift`.

## How it was decided

Independent agents reviewed this from zero, without seeing each other's work, then a second round judged the real screens
and code:

| Agent | Result that changed the design |
|---|---|
| Vibe coder walking real sessions | Numbers for agent prompts; timing gestures (Esc Esc) must run on the Mac; Cancel must never be Esc; ⌃C never repeats; the release of a held ⌘ must survive a dropped phone |
| Interaction designer | One pad, one talk bar, six keys that never move; thumb grip per orientation; hold-and-slide; fire on lift |
| Market research (11,370 App Store reviews of 15 apps) | Not connecting is the top complaint (13 % of 1–2★), then subscriptions (10 %), then reconnects (5 %). Feel (lag, cursor, scroll) 2–3 % each, but it's what the best-loved apps are praised for |
| Visual judge | Contrast too low for arm's length (6/10): lighter keys, page name instead of bare dots, talk bar as the one primary thing, words near the thumb |
| Security review | QR key must not be the lasting key; deep links must ask; unauthenticated DoS paths closed |
| Use critic (walking the code through real situations) | 16 fixes, among them: a palm firing a desktop switch, a resting thumb right-clicking, a click after using the real mouse landing at the old spot, the phone's own click ending a push-to-talk, two phones throwing each other off forever |

## Layout

The first build followed the blind-operation advice: six large keys a page, a full-width talk bar, six pages. The founder's verdict after real use:
flipping through pages is far too slow. Then came the other extreme, 48 keys eight across, all on one screen: "too dense, more than I can remember"
(founder, 2026-11-08). Now there are few enough to learn, large enough to hit without looking. No setting for the keyboard's height or width: the
sizes are chosen, and whoever wants more keys adds them and scrolls.

```
PORTRAIT (402×874)            LANDSCAPE, keys open (956×440)           LANDSCAPE, keys away
┌ Mac name ──────────┐        ⚙ ┌────────────┐ 常用 字母 符号 更多  ▦    ⚙ ┌──────────────────┐ ▦
│  pad               │        ⌖ │  picture   │ [ ][ ][ ][ ][ ][ ]  ⌘⇥    ⌖ │                  │ ⌘⇥
│                    │          │            │ [ ][ ][ ][ ][ ][ ]  esc     │     picture      │ esc
└────────────────────┘        ◐ │            │ [ ][ ][ ][ ][ ][ ]  ✣     ◐ │                  │ ✣
⚙ 常用 字母 符号 更多 ⌖ ◐ ⌨ ✣    ⌨ └────────────┘ [ ][ ][ ][ ][ ][ ]  ↩     ⌨ └──────────────────┘ ↩
[ ][ ][ ][ ][ ][ ]                             [⌃][⌥][⌘][⇧][⇥][⌫]  🎤                            🎤
[ ][ ][ ][ ][ ][ ]
[ ][ ][ ][ ][ ][ ]
[ ][ ][ ][ ][ ][ ]
[⌃][⌥][⌘][⇧][⇥] ┌ 🎤 ┐
[esc][ ␣ ][⌫] [↩] └────┘
```

- Portrait: a top row (settings, tabs, Transfer (since 2026-11-26), the screen, the system keyboard, the arrow key), six across for four rows of 44 pt,
  10 pt, and the dock in two rows of 48 pt with the talk key beside both. 357 pt in all, with the picture or without. The top row is 50 pt so the arrow
  key has 25 pt for each of up and down, and 5 pt off the keys under it. Left-Handed mirrors the dock; settings stays first in the top row and the arrow
  key comes in past it, so a slide to the left has room (founder, 2026-11-08: at the edge it had none). At the screen's edge a slide keeps repeating
  anyway. The picture sits in the middle of the pad (1.0.14 testers: at the bottom it left a big black band above it). The pad stays 8 pt clear of the
  arrow key's row.
- **The dock upright, since 2026-12-10** (`Parts.portrait`, `dockRow`). ⌃ ⌥ ⌘ ⇧ ⇥ over esc, space, ⌫ and ↩:

  | Screen | ⌃ ⌥ ⌘ ⇧ ⇥, each | esc | space | ⌫ | ↩ | Talk | Keys of the pages |
  |---|---|---|---|---|---|---|---|
  | 440 | 60 | 60 | 94 | 66 | 80 | 100×101 | 66×44 |
  | 402 | 54 | 54 | 83 | 60 | 74 | 90×101 | 60×44 |
  | 375 | 50 | 50 | 75 | 55 | 70 | 84×101 | 56×44 |
  | 320 | 42 | 42 | 58 | 46 | 64 | 69×101 | 47×44 |

  Gaps are 5 pt, and 10 in two places: between ⌫ and ↩, since a slip there sends, and between the pages and the dock, since a thumb
  slipping up off the talk key pressed the key above it. esc has the outer corner, found without looking.
  **The widths go with the keys, not the places** (`PadLayout.DockKey`): ↩ is wide, space takes what's left, the 10 pt is at ↩'s side towards ⌫, or else the
  side away from the talk key. A dock its owner rearranged keeps its order, the first five over the last four; one never touched takes this order.
  No key is under 42 pt as it ships (on a 320 pt phone, five keys in one row with ↩ among them are 41).
  - Why: in one row of nine the keys were 30 pt wide (27 at 375, 23 at 320), and they were mis-hit. The talk key's width came out of
    theirs: twice as wide as the rest (wasteful, said the founder), then a tenth like them (34 pt, and testers found it small), then 72 pt.
  - How it was chosen: two blind rounds by simulated users, then a check. In the first, 4 of 4 put the one-row dock behind every version with two rows. In the
    second each of three put a different one first: a coder the one with space, esc, ⌫, ↩ in the order they had; someone chatting and watching video
    the one with esc in the corner and a very wide space bar; a left-handed writer the one with a talk key one column wide. Their complaints fit in one
    layout, and this is it: the second's, with space giving width to ↩ and ⌫. (In the coder's, esc between space and ⌫ was hit by mistake from both
    sides.) In the check all three preferred it to their own first choice. What they still miss: esc is far for one hand, and ⇧⇥, which Claude Code
    users press often, is right above the talk key. **Nobody real has tried it yet.**
  - What it costs: 44 pt of pad without the picture (an iPhone SE has 274 pt left), 4 with it. Keys no longer grow with the picture on (they were up to
    56 pt); at 320×568 the picture is about 8 % smaller.
  - The computer keyboard keeps the dock in one row, the talk key 72 pt and the rest 30 at 402, in the deck's order.
- A pad nobody has used yet says what it's for: "Slide here to move the pointer / Tap [display] to show the screen" (在这里滑动，移动指针 /
  点 [display] 显示屏幕), in faint grey in the middle. The first touch takes it away, and it never comes back once the picture has been on
  (1.0.14 testers: the top of the pad was empty on first open). The picture comes back by itself on connecting if it was on when the app was
  last left; off, or no permission on the Mac, and it stays off.
- Landscape: the black edges are used. The Dynamic Island's end holds what's rarely needed, around the island. The other end is the thumb's, and it
  never moves: the keys' switch, ⌘Tab, esc, the arrow key, return, space and the talk key, 8 pt taller than the keys above it (44–52 pt on a 17 Pro
  to a Pro Max, clear of the round corners). It was a tall bar, 70–110 pt, and the founder called it wasted (2026-11-08). That's what a person watching the picture needs. The rest
  (⌃ ⌥ ⌘ ⇧ ⇥ ⌫ and the pages) comes out beside it, 340 wide and as tall as the screen allows while a key stays key-shaped: no taller than 1.25 times its
  width, 65 pt here (60 left a band above and below; 72 made keys twice as tall as wide, founder 2026-11-08). The ten-across pages (字母, 符号)
  keep rows no taller than 1.4 times their width, at the bottom of the page by the dock's ⇧ and ⌘, as a keyboard's are, and goes away with the keys: a modifier is no use without keys to press, so putting them away lets go of any held on the Mac. The keys start out
  for the trackpad and put away for the picture. A 16:10 screen fits whole at full height with them put away. Turn the phone round to change hands.
- The microphone: the talk key and Voice Note both listen through the iPhone when Settings → Dictation → Use iPhone Microphone is on and
  the phone has microphone access; otherwise the Mac's. A voice note started from the phone asks it for its microphone (`ToPhone.listen`)
  and lets it go when the note ends. If the phone can't have it (a call), the note starts again on the Mac's microphone, quietly; the
  next note tries the phone again. Record (the screen recording) still uses the Mac's.
- Mint means dictation (system.md §1): the talk key, and what listens now. The words go large at the bottom of the pad, with Cancel, Structured and
  Translate.

## Keys

Pages of one shape, four rows, with tabs (常用 字母 符号 更多). A tab goes to its page's top; a slide comes to rest on any row, so the end of 常用 and the start of 字母 can be in view together, and never half a key (2026-11-27, below). Every key can be moved or changed, and everything
taken off the default page is in the key picker.

What earns a place on 常用, a row each so the rows can be learned (founder, 2026-11-08):

| Row | Keys |
|---|---|
| Editing | ⌘C ⌘V ⌘X ⌘Z ⇧⌘Z ⌘A |
| Between things | ⌘Tab ⌘` ⌘[ ⌘] ⌃⇧Tab ⌃Tab (hold and slide steps both ways, so ⇧⌘Tab needs no key) |
| Acting | ⌘F ⌘K ⌘Space ⌃C ⌘T ⌘W (on a Mac ⌘K and ⌃C are written out: what ⌘K does depends on the app, and an icon on ⌃C would look like ⌘W, which can close a terminal. On a PC they have pictures since 2026-12-25, §What a key looks like) |
| Blurt | Snap, Record, Voice Note, Copy Text, Translate, Cards |

Off the page: anything a tap on a modifier and a key already in view can do (⌥⌫, ⌘⌫, ⌘↩, ⇧⇥, and ⌥L with the letters); what a tap on the picture does
(⌘L); and what's rarely needed on a phone (⌘S, ⌘P, ⇧⌘P, ⌘B, ⌘J). All Windows, App Windows and the desktop keys are on 更多, and three fingers do them anyway.
Find Pointer is about the whole screen, not the Mac's keys. It was a control by the tabs until 2026-11-27; now it's a key on 更多 (below). Its ring closes on the pointer and goes after 0.9 s; asked again sooner, the old ring
goes at once (1.0.14 testers saw one left on the screen). The tabs share one font size, shrunk together when a language's names don't fit. 更多 and 字母 hold what only a computer has: F1–F12, Home, End,
Page Up and Down, and forward delete. The space bar is in the dock.

The **dock** stays put wherever the list is: ⌃ ⌥ ⌘ ⇧ ⇥ esc space ⌫ ↩, and the talk key: what a phone's keyboard has no key for, and all four modifiers
side by side, because their state has to stay in sight. Esc Esc has no key of its own: tapping Esc twice does it. A key shows an icon and the key's
name, never what it's for; a few icons are drawn here (Keys/KeyMarks.swift) because they say it better: ⌘Tab is the Mac's row of apps with one
picked out, ⌘T ⌘W ⌃Tab a window with a tab bar, so they read as one family, ⌘A selected text with a phone's handles. The screen button stays a
display and lights up while it's on, like a modifier: a crossed-out eye over a live picture reads as off. Lit is a grey patch about the size of a
 key (40×32 pt) behind the display, not the whole tall cell in white: white outshone everything on the screen (founder, 2026-11-10).

**The arrow key** is one key with four marked edges: tap towards an edge for that arrow, hold to repeat, drag for a run of them, tap then drag for ⇧
too. Where it goes matters more than how it looks: in a bottom row, down runs out of phone. So it's in the top row in portrait, and in the thumb's column in
landscape, with room every way. (Two rows of separate arrows came before this, and took too much room.)

Three changes, 2026-11-11, from the founder driving Claude Code in a terminal on an iPad, where ↑/↓ pick options and walk history and ←/→
move in the line:
- **A drag keeps to its way.** Each 24 pt step used to re-anchor only the axis it stepped on, so a thumb sliding right in its natural arc
  piled up sideways drift until it fired a Down, which in a shell swaps the line being typed for history. Now, once a drag has taken a
  step, steps come only along that axis, and the other axis follows the finger at each step, so drift never adds up. It turns only on a
  clear turn: 36 pt across since the last step, and more across than along. Then it starts again from that step like a new drag (steps
  every 24 pt, a repeat past 72 pt along the way it goes), so a turn after a far slide doesn't jump straight into a fast repeat. Lifting
  ends it. (`ArrowStroke` in `Keys/KeyCell.swift` and `keys/KeyCell.kt`, tested without a view.)
- **A tap in the very middle is nobody's.** The four zones meet at the centre, so a tap there picked an arrow by a fraction of a point. A
  touch landing within 12 % of the width and 12 % of the height of the middle sends nothing and makes no haptic as a tap or a hold, and
  doesn't arm ⇧ for a following drag; if it moves it's a drag like any other.
- **On big screens the key is 88 pt square**, so each edge is 44 pt deep. On a phone it's 82×52 pt in portrait: ↑ and ↓, the two used most
  in a terminal, were the smallest targets at 25 pt each. A phone has no height to spare, so it stays 82×50 (portrait) and 56×74
  (landscape). On an iPad and the Duo open the top row is 90 pt instead of 52: the arrow key square at the inner side of its half, the tabs
  beside it, and across from it ⌘Tab the same size, with settings, find the pointer, the screen and the system keyboard two by two at the
  edge. It costs 38 pt of height: nothing where a 16:10 picture leaves a free band (a 13" iPad either way, an 11" upright), and the picture's
  height elsewhere with the keys put away (an 11" iPad on its side and the Duo open: the picture about 7 % smaller, 695 → 657 pt tall and 848 → 787 pt wide). Partly folded like a
  laptop, where the keys must fit under the fold, the row stays 52 pt. On Android's big panel the row is 90 dp too: the arrow key square by
  the thumb, the controls along the upper half beside it and the tabs under them (left-handed, settings first at the edge, as on a phone).

**A key shows an icon and the name of the key, not what it's for** (founder, 2026-11-07): the same shortcut does different things in different apps,
and an icon says more in the room there is. What it's for lives in the key list and for VoiceOver. Any key can show text or an emoji instead; the
longer the text, the smaller it reads.

The sections: **常用** (24 keys, above), **字母** (the keyboard's own four rows, numbers on top, ten across, about the iPhone's key size), **符号**
(what ⇧ makes of them and the rest of the punctuation, the same size), **更多** (F-keys, navigation, the Mac's own moves). They're plain keys, so a
sticky ⌘ turns them into shortcuts. No key is on two pages or in the dock and a page (a test checks): 字母 had a space bar of its own and 符号 the
digits, ; and / again, until the founder asked why there were two space bars (2026-11-08). A page as it shipped is brought up to date; one its owner
changed is left alone. The one key shown twice is ⌘Tab in landscape with the keys out: on 常用, and in the thumb's column, where it has to be with
the keys put away.

On a touch landing in the list: keys that fire on lift can always be taken by the scroll. Keys that act at once (⌘⇥, ⌫, arrows) wait 120 ms or
for a slide sideways there, so a thumb meaning to scroll sends nothing. In the dock they act at once.

| Kind | Behaviour | Why |
|---|---|---|
| Plain | Fires on lift, slide off cancels, held still does nothing | A misplaced thumb costs nothing |
| Cycle (⌘⇥, ⌃⇥, ⌘\`) | Press holds the modifier and steps once; slide steps on, 22 pt per detent, left goes back; at the screen edge it keeps stepping, seven a second; lift lets go. The other keys dim and are out of play | A quick tap is "back to the last app"; holding reaches any of twenty apps |
| Arrows | One slot: drag for ticks every 24 pt; past 72 pt repeats, faster with distance; tap then drag adds ⇧ | No tiny D-pad, and text selection is one gesture |
| Sticky (⌘ ⇧ ⌥ ⌃) | Tap: next key or click. Double tap: locked. The Mac really holds it. Held while another key or the pad is touched: held for it. Held alone: pressed on its own as it lifts, and the Mac shows it (§Computer keyboard, 2026-11-24) | One thumb can't chord; ⌘-click and ⇧-arrows work everywhere. A lone ⇧ switches a Chinese or Japanese input method to English (founder, 2026-11-08: a tap only held it, so 。 kept coming out) |
| Sequence | Runs on the Mac in one go | Esc Esc's timing can't depend on Wi-Fi |
| Text | Types a string, Return if asked | `/compact` and the like |
| Repeating | ⌫ and arrows fire on press and repeat | Nothing destructive repeats: never Esc, ⌃C or Return (⌃C twice exits Claude Code) |

"Tabs" is smart: ⌘⇧] in terminals, ⌃⇥ elsewhere, from the app in front.

Deliberately not defaults: y/n keys (no longer Claude Code defaults), media keys, snippets for things you can say.

Customising is on the phone only, from the end of the list or Settings: everything laid out, dock first. Hold and drag a key: the others make way
as it passes, so what will happen shows before it's let go, and into the dock it swaps, since the dock always has its keys. Tap one to choose its
icon, text or small line, or what it does; minus to remove, plus to add. Sections can be renamed, added and removed. The picker has the whole
keyboard and about 90 actions with search, plus New Shortcut (tap modifiers, tap a key, optional hold-and-slide) and Text.

**The keys round of 2026-11-18.** The founder, on an iPhone: in landscape with the keys put away there is a space bar by the thumb and no ⌫.
Six user sketches (a terminal developer, a Chinese writer dictating, a lecturer at a projector, an iPad sofa reader, a Windows Excel analyst,
a designer) on the landscape column, the dock and 常用. Four of six (and the founder) wanted ⌫ there: by voice a slip is mended with ⌫, and
nobody presses space when dictation writes the spaces. The reader (play/pause) and the lecturer (next slide) wanted space; it's still in the
keys, and the arrow key turns slides. Decided:
- **Landscape column**: keys · ⌘Tab · esc · arrow key · ⌫ · ↩ · talk. ⌫ took space's place, so the column is no longer and the keys no smaller
  (an eighth key would have made them 35 pt). esc and ↩ never side by side (one stops an agent, the other sends a half-written prompt); ⌫ not
  against the talk key. The three are found in the dock by what they are (`Deck.thumbSlots`), so a rearranged dock keeps them by the thumb.
- **Dock**: ⌃ ⌥ ⌘ ⇧ ⇥ space esc ⌫ ↩, then talk: ↩ by the talk key, where a phone's keyboard has return, and the same esc ⌫ ↩ order in portrait,
  the landscape column and the iPad's right half (space esc ⌫ ↩ talk there; the split stays five and four). Since 2026-12-10 esc comes before
  space on an iPhone, the Duo open included (§Layout); an iPad keeps this order, in its narrow windows too (`Deck.lastFour`).
- **常用's last row**: Snap · Copy Text · Translate · Cards · ⌘R · ⇧Tab. ⇧Tab is a field back and Claude Code's next mode, two taps a time
  before; reload three of six asked for. Record and Voice Note moved to 更多: hardly anyone reached for them from the first page. The other three
  rows stay (on Windows, Snip leaves 更多 for the picker to keep it four rows; Blurt's Snap does the same): ⌘K, ⌃C and ⌘` are dead keys to the writer, designer and reader and daily ones to the developer, and no one set suits all.
- **Pages to start from** (Edit Keys → … → Add Section): Writing (⇧⌘V, ⌥⌫, ⌘S, ⌘B, ⌘I, ⌘U), Design (⌘D, ⌘G, ⇧⌘G, ⌘S, ⇧1, ⇧0), Presenting
  (⌥⌘P or F5 and ⇧F5, PgUp, PgDn, B, Home, End, zoom in, out, actual size, Win+P on Windows), Spreadsheet (F2, ⌦, save, sheet back and on,
  fill). Each computer's own keys. What the lecturer needs is a dozen keys they would never add one by one.
- Untouched decks take the new dock and 常用 (`Deck.modernise`); a dock or page its owner changed stays as it is. Since 2026-12-10 this happens once
  for each saved deck, which then carries `dockOrder: 2`: before, every start compared it with the orders that had shipped, so space dragged
  back before esc would have been undone at the next one, and Find Pointer taken off 更多 did come back.
Left for later: on an iPad with the pages put away, back / close tab / next tab are out of reach; space in full screen for a video; the arrow
key as two big ← → in landscape for slides. Not checked on a phone in the hand.

## What a key looks like

2026-12-25, both platforms. The founder chose "coloured keys" for Blurt's look, after the site's rendered keyboard and the Mac
app's key caps (system.md §2.7a). Places, sizes, gaps, corners, labels and what a key does are as they were; only the drawing changed.

A key is a face and, under its lower edge, the darker wall it stands on. The wall is the same shape moved down, 2.5 pt (2 under a key lower than 30), and
it comes out of the key's own height, so nothing moved; what's written on a key sits in the middle of the face, 1.3 pt higher than before. The hairline
around each key went: the wall marks its edge. One drawing serves every place there is a key (`Keys/KeyCap.swift`, `keys/KeyCap.kt`): the pages, the
dock, the talk key, the computer keyboard, the arrow key, the keys at both sides in landscape, the row over the phone's keyboard, voice edit's buttons
and the key editor.

| Tone | Face · pressed · wall | Words, small line (contrast at rest; pressed) | For |
|---|---|---|---|
| Plain | #2D312F · #4A4E4C · #181A19 | white 95 % (12.1; 7.8), 76 % (8.3; 5.7) | every key |
| Strong | #555A57 · #656A67 · #2D302F | white (7.0; 5.5), 86 % (5.7; 4.6) | Return; at the sides, the screen button while the picture is on |
| Blurt's own | #666E6A · #565D5A · #3A3F3D | white, both (5.2; 6.7) | Snap, Copy Text, Translate, Cards, Record, Voice Note, Edit |
| Mint | #61DBBD · #55C1A6 · #36B295 (tokens.json `key.mint`) | #04261E, both (9.5; 7.3) | the talk key; Edit while it listens |
| Latched | #E0E3E1 · #C5C8C6 · #9CA3A0 | #10201C (13.0; 10.0), 75 % (6.4; 5.5) | a modifier locked down |
| Raised | #474C4A · #5A5F5D · #181A19 | white 95 % (8.1; 6.1), 80 % (6.3; 4.9) | Undo, Cancel and Discard on voice edit's card, which is about as light as a plain key; the row over the iPhone's own keyboard, whose keys are as light as these |
| Primary | #F2F4F3 · #D5D7D6 · #A9B0AD (`key.primary`) | #10201C (15.3; 11.7) | Apply |

- **One key has a colour at rest: the talk key.** It was a dark green with a mint microphone, and among 34 dark keys the one this app is for didn't stand
  out. Colour is only ever on a key, or on what is happening now. Blurt's other keys are told apart by a lighter grey-green; in the first drawing they
  were white, and in the user test white glared. White is left for the two states that need it, a locked modifier and Apply.
- **Pressed**, the face goes down onto its wall in 60 ms and comes back in 110, and its colour changes with it: a dark face goes lighter, a light one
  darker, so the words stay at 4.5 : 1 or better either way (`KeyCapTests`, `KeyCapTest`). Nothing is scaled, no word is animated, the haptics are as
  they were. The talk key goes down as the finger lands, before the microphone opens.
- **What the computer has down stays down.** A modifier held for the next key: down, with a light outline. One locked: down and filled light. The
  talk key and Edit while they listen: down, mint, with the voice's level moving in the face. Same for the screen button at the side while its picture shows.
- **Reduce Motion, or Android's animations off**: no face moves. The colour under a finger, the outline and the fill still say it.
- The talk key when dictation is off on the computer is a plain key with grey words: mint would say it can be pressed.
- Over the picture in full screen the talk key lets 20 % through on both platforms. Android's let 41 % through, and dark words on mint that faint
  wouldn't read over a dark picture.
- What isn't a key is as it was: the tabs, the switch between the two keyboards, the cards' own buttons, the display map.

**Every key says what it is.** On a PC two keys on Main were a bare K over "Ctrl" and a C over "Ctrl+Shift" ("Ctrl K" and "Ctrl ⇧C" on Android), and nobody
could say what they were for. They have a picture over the whole shortcut now, as the keys beside them: a pencil at its line for Ctrl+K (Inline
Edit), and Copy's two pages with a terminal's prompt on the front one for Ctrl+Shift+C (Copy in Terminal). Any other shortcut without a picture shows its
key large and the whole of it under that: B over Ctrl+B, not over Ctrl. Saved decks take them too; a face someone chose themselves stays. Android's Win key
on Main has the magnifier the iPhone's has. The Transfer button was two bare arrows: it's a page with an arrow up and down on it.

## Computer keyboard

2026-11-24. The founder asked for a full keyboard, optional, on phones too: keys hard to find on the pages, the habit of a real one, and any
combination. Five role-played users (a terminal developer on a phone, a product manager on an iPad with the Mac's pinyin, an admin of Windows and
Linux on small Android phones, a low-vision one-handed writer, a lecturer with a phone on its side) read the docs, the code and renders and each
worked it through apart. They agreed on: optional, off by default, never opening by itself on a phone, never without a trackpad on a phone, held
modifiers always visible. Taps saved are few (their counts: 0–6 a task); what it gives is every key with no page turned, bigger keys on a tablet,
and real holding. A low-vision user wants fewer, larger keys instead, which this isn't.

**Where it goes** (`FullTier`, by the width there is; the tests run every room, left-handed, with and without the picture):

| Room | Keys across | Key | What gives way |
|---|---|---|---|
| A phone upright, a narrow window | 10 (symbols on the top row, then 1–0 and the letters; the dock below as it is) | 33–35×44 | the pages. Pad and picture stay, 349 pt of keys for 357 |
| A phone on its side | 13, between the two columns, which stay | 52×40 (iPhone 17 Pro) | height: the stage keeps 155 of 390 pt. The picture widens to it around the pointer (`ViewPort.fillWidth`) and goes back after |
| A tablet under 779 pt across, the Duo | 15 | 36–44 | as below; Home and the like on fn |
| A tablet | 16, with a Home–End column | 70 (11" on its side), 46 (upright) | the halves and the pad between them. Deck 351 pt, as before |

On a big screen a whole picture leaves a band: at its sides, and then the bands are the trackpad (a tap there clicks where the pointer is, a drag
moves it, `TrackpadView.bandsArePad`); or under it, and then the band is a trackpad under the keys.

Rejected: a whole keyboard upright on a phone (22 pt keys), translucent keys over the picture, halves at the ends in landscape (34 pt keys and a
picture no bigger), scrolling rows, a trackpad by holding two fingers or space (Figma pans with space), a number pad.

**Opening.** The keyboard button opens the one last used; a switch says 文字 · 电脑键盘 in both (in landscape, the keys' switch becomes the way back to
text). The same button closes it, on Android Back too. A tablet opens as it was left. No setting.

**Pressing** (`FullTyping`, `FullTyping.kt`: the same rules and tests):
- A key acts as its finger lifts, and sliding off cancels. The next key landing sends the one before at once and holds it, so fast typing keeps its
  order and two held keys are two held keys (W and A).
- Held 0.4 s it goes down on the computer and repeats (20 a second). Nothing destructive, and with ⌘ or Ctrl only zooming and moving.
- **Modifiers, here and on the pages** (`Sticky`, `HeldModifiers`): until now a modifier acted as it lifted, and held 0.45 s it was pressed alone, so
  holding ⌘ and tapping C sent a plain C, against what this page said. Now one held while another key or the pad is touched is held for it; a tap is
  still for the next key; held alone it's pressed on its own as it lifts. Landing together (60 ms) counts as held whichever the system tells of first;
  landing after doesn't (typing fast, the next letter's ⇧ lands before this letter lifts). Lifting first, ⌘ sends the key still under a finger before
  letting go.
- What's held for the next key shows over the keys with ✕, which lets go of everything; so do closing, turning and leaving the app.
- fn: the F-keys, Insert, PrtSc, Pause, Menu, and on the smaller ones Home, End, PgUp, PgDn. On a Mac ⌃Space (next input source) has Caps Lock's
  place: raw keys go through the Mac's input method, so `:wq` composes in pinyin until it's switched.
- AltGr is a key held by name on the wire ("AltGr"), no modifier bit.

**What the keys say** comes from the computer (`ToPhone.legends`, RemoteLegends; additive): the layout's characters by US position, and the input
source's name. Mac: UCKeyTranslate on the layout under the input method. Windows: ToUnicodeEx for the window in front, every 2 s. Linux and Windows'
system service don't say, and the phone shows a US keyboard. The pages' keys still press US positions: on a German computer Undo is the key where a
US keyboard has Z.

**The computer's side.** The on-screen key hint no longer shows what types a character (a password typed key by key read out on the screen).
Windows: a key sent down again while down repeats (it was dropped). On Linux the desktop repeats a held key by itself.

Checked: the iOS and Android tests; an iPhone simulator and Android emulators against `apps/android/fakehost` (it prints what it gets: ⌘ held with C,
both lifting together → ⌘ down, C, ⌘ up; S and A held together; AltGr, fn, hold-to-repeat, slide-off); the Mac's legends on this Mac;
the founder on an iPhone 16 Pro Max with a MacBook. Windows Server 2022, the backend typing into Notepad (2026-11-25): 47 legends on each layout
(German: Y shows z, Q has @ with AltGr), Y, AltGr+Q and X down three times typed `z@xxx`; on the US layout Y and X typed `yxxx`. Not checked: typing
speed, a Linux computer, Windows' system service, VoiceOver and TalkBack.

**The keyboard round of 2026-11-27.** The founder, on an iPhone 17 Pro Max (440 pt) with pinyin's nine keys, sent four screenshots; an agent
then went over every keyboard state in both languages at 402 and 440 pt. Changed:
- **The portrait top row** shared its room badly: the tabs took all the icons didn't, so on 440 pt each tab had 70 pt and each icon 28–32, and the
  screen's lit patch (40 pt) ran over its neighbours. Now the icons get what four tabs need (38 pt each) leaves, 32–44 pt: on 440 pt 44 pt icons
  and 46 pt a tab, on 402 pt 37 and 38. Find Pointer left the row: with the picture on the pointer is in view, and the Mac shows it when the pad
  is shaken. It's a key on 更多 in the slot the last row had free (Mac 23 → 24 keys, Linux 22 → 23; Windows' 更多 is full, so it's in the
  picker there), and an untouched 更多 takes it (`Deck.modernise`). In landscape and on big screens it stays a control: there's room.
- **The list rests on any row.** It came to rest only at a section's top, so a slide always went a whole page. Every row is a stop now, and the
  end is a row's top too: on 更多 the end used to leave half of F1–F6 above F7 to make room for Edit Keys. Rows are 54 pt apart in portrait on
  every page, so whole rows are always what shows.
- **The small line under a plain key** is gone where the large part already names or draws it: ⇞ under PgUp, ↖ under Home and ⌦ under ⌦ were
  10 pt smudges. Shortcuts keep theirs (⌘C under the copy icon). Key names of two to four characters share one size, 17 pt (F7 was 20 and F10
  15; Home 13 and End 15); one letter stays 20.
- **The row over the iPhone's keyboard** had eleven places. ↑ and ↓ left (the pad's arrow key is a tap on the last key away, and the computer
  keyboard has all four), leaving eight: the way to the computer keyboard, the modifiers in the dock's order (it was ⇧⌘ against the dock's
  ⌘⇧), esc, Tab, Paste from This Device and Hide Keyboard. The first was a laptop icon: it read as the screen button and switched keyboards
  by surprise. It now says 电脑键盘 / Computer, the words of the switch on the computer keyboard, in the same corner. Tab and Hide Keyboard are
  the dock's icons, and the paste icon is drawn at the letters' size (13 pt, small scale): it came out about 20 pt tall, the largest thing in
  the row. A modifier tapped for the next key is outlined and a locked one filled, as in the dock; both were filled.
- **The band between that row and pinyin's keys** is the input method's own: the letters being spelled and the candidates go there as soon as a
  key is pressed (checked with the nine-key pinyin keyboard in the simulator). An app can't remove or use it; with the English keyboard there's
  none.
Left as they are, for now: on 更多 a long name's caption shrinks on its own ("Desktop Right" smaller than "Desktop Left"); ⇥ and ␣ in small
lines (⌘⇥, ⌘␣) draw low and thin; the keyboard button isn't lit while the computer keyboard is out; with a modifier held, its ✕ chip takes the
switch's place in the top row. Android keeps its top row and paging as they were; only the small-line rule is shared (`KeySlot.detail`).
Checked: the iOS tests (232, the two Mac golden tests stale before this, as on main), the simulator at 440 pt in Chinese with nine-key pinyin.
Not checked: a phone in the hand, VoiceOver, Windows and Linux key names on the phone.

## Trackpad

Raw touches into `PadEngine`, a pure state machine with tests (no gesture recognisers: they add delay). Tap click; tap, tap
double click; tap then drag, surviving a lift for 0.45 s so a drag can cross a big screen in strokes; hold then lift right
click; hold then drag is a drag, the plain press-and-drag every mouse has (the phone taps back at the hold; iPhones since the 11 have no force
sensing, so a hard press is just this hold). That's how a screenshot area gets selected. One thumb scrolls along the edge of the pad next to it. Two
fingers scroll / tap right click / pinch zoom; three fingers change
desktop (left, right), all windows (up), app windows (down). A touch that stops a coast never clicks. A resting thumb never clicks (tap under 220 ms).

**Pinch for the computer's zoom (⌘+ / ⌘−), sized by where the fingers started (2026-11-17).** A MacBook + iPhone user: pinching in zoomed out, spreading
apart to zoom in "is very hard to trigger". Nothing treated the two directions differently; the distances were fixed, and the two gestures don't start
alike. A pinch-in starts with the fingers wide, a spread with them close and often with the thumb held still:

- A pinch was recognised after 25 pt of change and then stepped every 36 pt, counted from where it was recognised: 61 pt before the first step. From
  250 pt apart that is a quarter of the way in; from 60 pt apart it is doubling the spread, and 60 → 85 did nothing at all.
- Two fingers were a scroll as soon as their middle had moved 6 pt. With one finger still, the middle moves half as far as the fingers come apart, so a
  spread hit 6 pt (at 12 pt of spread) long before 25 pt: it became a scroll, for good — and lifted with a fling, which swallowed the next try for 2 s.

Now (`PadEngine.pinchLock`, `pinchStride`; the same in Kotlin): recognised after a fifth of the starting spread (10–25 pt), a step for every 30% wider
(18–36 pt) or the same step back, counted from the start. Two fingers are a scroll only when their middle has moved further than they have come
apart, and a scroll whose fingers come apart further than it has travelled turns into the pinch it was. The tests feed whole gestures in 12 ms moves:
thumb still and finger out, 60 ↔ 150 pt both ways (as many steps each way), 60 → 85 (one step), a spread after 8 pt of hand drift, a 300 pt scroll
with 30 pt of finger drift (no zoom), a wobbly two-finger tap (still a right click). On the old engine four of them fail, the first as a scroll.
Not checked on a phone in the hand here: the tests are the engine's, the reporter's fingers are theirs.

**One finger, two fingers, and the two zooms (2026-11-18).** An iPad user in Touch Mode: Settings promised one-finger scrolling and it never
worked; two fingers scrolled fine; and they wanted the computer's zoom with the picture showing as well as the picture's. The row said
「单指沿边缘滑动 → 滚动」, read as "one finger scrolls", while it is a 26 pt strip by the thumb whose mark hid whenever the picture showed. Five
user sketches (an iPad reader, an iPhone developer at a big screen, a lecturer at a projector, a low-vision armchair reader, a designer on a
13" iPad) split on one finger scrolling the picture: kept as it is, since in Touch Mode a slide of one finger is the only way to move the
pointer without a click, which is what hover needs (menus and buttons that appear under the pointer, link previews, a hidden Dock). Decided
with the founder:
- **The edge stays on over the picture** and its mark shows when it matters (changed 2026-11-24, below: it's always there): as the picture comes on (1.5 s, then it fades) and while one finger
  scrolls there. Over the picture a standing line would hide a strip of it. What it takes away is only a quick vertical slide that starts in the
  strip, which as a pointer move works as well from anywhere else (the pointer moves relatively), and a sideways slide from it is still the pointer.
- **The gesture list says what is true**: two fingers first, then 「单指沿拇指一侧边缘上下滑 → 在光标处滚动」. The first time the picture comes on, a
  line over it says two fingers scroll and ⌘ with a pinch zooms the Mac.
- **⌘ (Ctrl on Windows and Linux) held with a pinch zooms the computer**, picture or not, as ⌘ or Ctrl with a wheel does on the computer;
  a plain pinch over the picture still zooms the picture. Held means the dock's modifier (tapped once it's spent by the zoom, twice it's locked)
  or a keyboard on the iPad. No setting: an either-or setting would have taken the picture's zoom away, and it is what small targets need
  (⌘+ doesn't enlarge a menu bar). The reporter's own idea, the Find Pointer button's light as the switch, was turned down by all five: it is a
  button that acts and is done, and a light on it reads as nothing. A zoom about the fingers like a real trackpad's isn't possible from
  outside on macOS (no public way to post a magnify gesture); ⌘+ and ⌘− are what's sent.
- **Full Screen** at the foot of the display map (holding the screen button now opens the map with one display too, as just that row): the
  picture takes the whole screen, and only a see-through talk key by the thumb and an "Exit Full Screen" pill stay over it. Remembered; it
  applies only while the picture shows, never with the phone's keyboard up or across a fold in use. Going in lets go of dock modifiers, so
  nothing stays held unseen; there, only a keyboard's ⌘ or Ctrl gives the computer's zoom. For reading on an iPad what was left open on the
  computer; on a phone in portrait it gains little.
`PadEngine` (`computerZoomHeld`, `.edgeScroll`), `PadViewController` (`markEdge`, `tipOnce`, `setFullScreen`), `DisplayMap`; the same in Kotlin.
Checked: the iOS (144) and Android (168) tests, including a full-screen layout test, and the iPhone and iPad simulators (map, full screen
portrait and landscape, the tip). Not checked: a hand on a real iPad, Android on a device or emulator, the relay.

**The scroll edge, seen and easier to hit (2026-11-24).** The founder, on an iPad and a phone: the strip "is mostly invisible though it works", should
stay lit and be longer, and "doesn't feel sensitive". The strip already ran the pad's whole height; only its mark was 68 pt, and over the picture it
faded after 1.5 s. What made it miss, from the code (not measured with a hand):
- 26 pt wide, so a slide begun a little inside was the pointer. Now 9 % of the pad, between 32 and 44 pt (`PadLayout.scrollEdgeWidth`).
- A slide had to go further down than across; a thumb moves in an arc. Now it may lean half as far again sideways (`PadEngine.edgeLean`), and once
  it scrolls, only up and down counts.
- A thumb that rested 0.4 s first became a drag. On the edge an up-or-down slide still scrolls; lifting is still a right click, across still a drag.
  In Touch Mode the pointer isn't brought to the edge as the phone taps back, since the scroll is at the pointer.
- One thumb's stroke is short: it scrolls 1.5 times as far as two fingers (`edgeGain`).
- It scrolls at the pointer. Zoomed in with the pointer out of view, nothing seen moved: the pointer now comes into view as the scroll begins.
- In landscape the strip was on the right whichever way the phone was turned; it's now at the thumb's end (`scrollsLeft`).

The mark is half the strip's height (96–360 pt) and always there, on the pad between the thumbs too: 28 % white on the glass, 50 % with a dark rim
over the picture, 90 % while it scrolls. This undoes 2026-11-18's "a standing line would hide a strip of it", at the founder's asking.
Not checked with a finger on a real device.

Pointer gain rises smoothly from 1× for a slow finger to 5.5× for a fast one, because the glass is a tenth of a trackpad and
the target may be 4K; reviews of other apps single out steep curves and bad slow-speed precision. Scrolling is
continuous-phase CGEvents so apps rubber-band as with a trackpad; the coast runs on the Mac at 120 Hz.

**Turning the screen (2026-11-24).** The screen follows the phone, and with the phone's rotation lock on it couldn't be turned at all. Settings →
Orientation is Auto, Portrait or Landscape (remembered), and holding the screen button offers the other way beside Full Screen. An app that allows one
way is turned that way whatever the lock says (`ScreenTurn`; Android's `requestedOrientation`). Phones only: iPadOS and Android 16 on large screens
size and turn windows themselves. Checked: an iPhone simulator held upright turns and comes back with Auto; an Android emulator with its rotation lock on
turns both ways. Not checked: a real iPhone with its lock on.

iOS: `preferredScreenEdgesDeferringSystemGestures` the sides, all four in full screen (2026-11-26; `.all` before), status bar off, idle timer off while open, no rotation during a
touch, large contacts ignored as palms. The screen stays on while the app is open and dims only after 5 minutes idle, for a phone left on the desk
(20 s was the first value; it read as the phone misbehaving).

## Dictation

The talk bar **is** Blurt's dictation key: `Dictation.remoteKey` feeds the same `DictationTrigger` as Fn, so tap, hold,
double-tap-to-send and every edge case come along. The phone's microphone replaces the Mac's when "Use iPhone Microphone" is
on (default): at 2 m the Mac's mic hears the room. 16 kHz PCM16 pieces go over TCP from the key-down; `RemoteMicFeed` holds up
to a second until the take starts, and `NoteVoice.phoneFeed` takes them in the mic's place, so VAD, streaming, polish, the
voiceprint gate and the history work unchanged. Cancel, Structured, Translate are Blurt commands, never Esc: a late Esc would
interrupt the agent.

The permissions Blurt needs to hear Fn aren't needed for a press from the phone.

## Connection

`Link` tries the last addresses and Bonjour (`_blurt-remote._tcp`, peer-to-peer Wi-Fi included, so two devices with no shared
network still connect) at once, and takes whichever answers. It connects when the app opens and comes back, with no
prompt. Keys pressed while disconnected are dropped, never queued: a late ⌘W is worse than a missing one.

Control and audio use TCP; pointer and scroll use UDP once a probe gets through, falling back to the TCP stream.

| Measured (simulator ↔ Mac, loopback network) | |
|---|---|
| Back from another app to connected | 0.8 s |
| Mac app restarted, to connected | 2.6 s |
| Dictation from phone audio to Apple Speech | recognised 58/58 characters of a `say` clip |
| A 80 pt swipe through real CGEvents | pointer moved 79 pt at slow speed |
| ⌘⇥ through real CGEvents, twice | front app changed and came back, no modifier left down |
| Hold ⌘⇥, one slide to the screen edge, hold 2 s | ⌘ held, Tab ×30, ⌘ released, nothing else pressed |
| ⌃↑ posted plain / with the keyboard's fn + numpad flags | nothing / Mission Control opens (arrows need those flags for macOS's shortcuts) |

On a Mac with no phone paired, nothing runs: no listener or Bonjour ad until Add Phone… shows the code (opening
Settings → Remote Control alone doesn't, so it never brings up macOS's Local Network prompt), and the session watch timer only runs
while a phone is connected.

If a session goes quiet for 2 s, the Mac lets go of everything held, including the dictation key. A background phone sends
`releaseAll` first.

### Coming back (2026-11-26)

A colleague who uses Blurt every day kept another app for remote control: the phone goes to WeChat and back, says Reconnecting for long,
often fails, and only killing the app helps. Five role-played users (an iPhone developer who switches apps hundreds of times a day, an
Android + Windows business user, an iPad designer, a long-time user of other remote desktops, a non-technical teacher) and a separate audit
of the connection code used it, then argued the list out. What was measured first, on the iPhone 17 simulator and an Android 16
emulator with the Rust host (session open again, counted from the app's launch call; seconds):

| Away for | Same network | Own relay (on this machine) | Public connection service, before | Now |
|---|---|---|---|---|
| 1–3 s | 0.5 | 0.5 | 7.0–10.4, "Can't reach" at 8 | kept: no reconnect |
| 8–20 s | 0.5 | 0.5 | 4.4–4.7 | kept |
| 35–40 s (iPhone) | 0.5 | 0.5 | 4.1–4.9 | 3.8–4.6 (what TLS and the handshakes to the service take from here) |
| Relay lost and back in the 10 s search for the same network | | 1 of 3 never came back | | 8 of 8, 2.9 s |

What was wrong, and is:

- **Leaving ended the session.** Now it's kept (`Link.background`, `park`): everything held is let go of, the picture stops, only pings go.
  iOS allows about 30 s, so 25, and the end is said (a WebSocket close, before iOS stops the app); Android 3 minutes with a foreground
  service (remote-android.md). A take heard through this phone's microphone ends with
  what was said: out of sight iOS and Android give it silence. Settings →
  Stay Connected in the Background, on. Coming back asks for a pong in 1.2 s (2.5 over a relay) before believing it.
- **On the go-between the host was out of its room for 9 s.** A session that has moved to UDP ignored its WebSocket's end, and the next
  waiting connection came 6 s of silence + 0.5 s + TLS later. Now one waits again the moment the old stream ends (`onOldStreamGone`,
  `room_empty`), and a hello on a moved session's WebSocket ends that session at once instead of being dropped.
- **The phone asked the relay at 1.2 s and then at 7.2.** Now 0.4, 0.8, 1.5, 3, 5 s after each try that ended with no session
  (`RemoteReconnect`, `Reconnect.kt`), and with the local ways at once when the last session was away.
- **`lost()` could start nothing, for good** (PR #118 found it): away, the same network is looked for every 10 s, and a drop during one of
  those tries met `connect()`'s "not beside another try" guard. The tries are let go of first.
- **A session that opened and never said `session`** was waited on for ever: 5 s (10 over a relay), then again.
- **What only killing the app cleared:** the go-between's back-offs (30 s to an hour), "no direct path", the first try's time, tries let go of
  by the phone itself counted against the relay. Coming back to the app, Retry and another network (interfaces and gateways, not only
  names) put them aside; a go-between that's out of quota is asked again at most once a minute on coming back, at once on Retry.
- **One refusal was counted once per device,** so a computer with five devices paired left the go-between alone for an hour. One a wait now;
  a success, a wake and another network clear it. An abort of a connection that was up is the network's, not a refusal.
- **Computers on another network, or woken:** every waiting connection is made again at once (Mac: NWPathMonitor and didWake; Windows and
  Linux: addresses and the clock looked at every 3 s); before, its pings found it dead 30–60 s later.
- `session` never waits for the direct path however many addresses it lists (it could: the path needs what it says); at most six IPv6 ones.
- A refusal from whatever now has the computer's old address no longer ends a relay try still going, and a session after it can drop and
  come back.

What else the round changed, with the votes where they split:

- **A picture from before is never clicked.** From a drop or a leave until the next frame it's dimmed, and Touch Mode's taps, holds and drags
  on it go nowhere (`ScreenStream.blind`).
- **Connected means it carries:** on the go-between, keys stay dim and the card says Connecting directly until the stream has moved.
- **Another phone took it / the computer ended it: a button, not any touch** (5 : 0): a pocket or a wiped screen took the computer back.
- **Text typed with no session** is kept and asked about when it's back (5 : 0 against sending it by itself: it would land in another
  window). Keys are still dropped.
- **Talk key held through a drop:** the microphone goes on, and what it hears (10 s at most) goes once the computer listens again; hosts
  keep 12 s that arrive before a take (was 1).
- **Tap on the picture:** 10 pt and 0.30 s in Touch Mode (was 6 and 0.22; nothing happened between 0.22 and the 0.40 hold). The hold, the
  drag after it and the trackpad are as they were. Let go of at rest, nothing coasts.
- **Edges:** top and bottom are one swipe again, the sides still two, all four in full screen.
- **The picture comes on by itself** from the first connection until it's turned off (the founder); one that can't be had then says nothing.
- A locked computer says so; "Asleep since" and "Last online" come from the relay's `peek`; a phone with no network says that; Local Network
  and the camera turned off lead to Settings; a pairing's failure stays until OK; a call or Siri ends the take in words; a mouse, a trackpad
  or a keyboard on an iPad counts as use; the phone may sleep after two minutes of not being connected; Paste from This Phone sits over the
  keyboard.

Not done, by decision or for another round: pictures through the public service (Blurt runs no relay), a keys-and-voice-only mode through it
(all five asked; the founder to decide, it needs a byte budget), file and clipboard exchange both ways, the computer's sound, Picture in
Picture, Wake on LAN, held keys from an iPad's keyboard, pinch on an iPad's trackpad. Not tried: a real iPhone or Android phone, a real
change of Wi-Fi or to mobile data, a real call during dictation.

### A connection gone dark (2026-11-27)

A colleague's iPhone 17 Pro (Release build) reached a home Mac through the owner's relay (`tools/remote-relay/server.js`, plain ws://). On
China Mobile 5G the carrier dropped that TCP flow about 10 s and 1.2 MB in: nothing more either way, no FIN or RST to the phone, and the
relay's socket at cwnd 1 after 81 losses. For 30 s and more, in front, the pad still looked connected over a frozen picture; killing the
app was the only way back (wss:// stopped the drops: remote-relay-setup.md). What should happen: 8 s with no pong over a relay and the
session is let go, the socket cancelled, and the relay asked again at 0.4, 0.8, 1.5, 3, 5 s.

Reproduced with `tools/remote-relay/blackhole.js` between the app and a local relay (a connection's bytes stop both ways, its sockets
stay open), Android's fake host waiting at the relay as a computer with its own relay does (`fakehost --relay ws://… [--direct]`), the
iPhone 17 Pro simulator (iOS 26) with `BLURT_RELAY_ONLY` at the proxy. Seconds from the moment the connection went dark:

| iPhone simulator, dark 10 s into the session | Let go (new connection) | Session again |
|---|---|---|
| Relay only, no direct path | 6.6 | 10.3 |
| Direct path open beside it, the picture on it | 6.6 | 8.5 |
| Dark 1.2 s in, the direct path still being knocked for | 6.9 | 8.8 |
| Direct path, 40 ms each way | 6.8 | 9.2 |
| No direct path, 40 ms each way (the computer's old picture reaches the first new connection, which is let go) | 6.8 | 9.2 |
| The next seven connections dark too (a carrier still refusing): each waits out the 6 s handshake, then 0.4–5 s | 6.6 | 73.4, at the 9th |
| **Before:** the network said to change every 2 s (`BLURT_TEST_PATH_FLAP=2`) | never (46 s watched, pad still "connected") | — |
| **Now:** the same | 4.8 | 6.9 |

The phones' 8 s rule held in every plain case. What was wrong:

- **A check put the end off** (iOS and Android `Link.prove`). Coming back to the app and every network change ask for a pong within 2.5 s
  over a relay by moving the last pong to 5.5 s ago. For a session already quiet longer than that, this moved it *later*: a network that
  says it changed every second or two, as a weak mobile link may, kept a dead session for good. Now a check only ever brings the end
  sooner (`RemoteReconnect.proving`, `Reconnect.proving`): gone 2.5 s after the first check that gets no answer.
- **The computer viewer counted the picture as the host's word** (`crates/blurt-remote` viewer). Over a relay with the direct path open,
  the picture and probes come over UDP while the pongs are in the relay's stream; anything at all kept the session, so a dark relay
  connection was never let go. It was only because the Rust host itself lets a quiet session go that the viewer let go at all, 13.5–17.4 s
  in. Now only the stream counts (`Phone::stream_quiet`), and a write that hasn't gone after 8 s ends the connection instead of holding
  the viewer's loop (`phone::WRITE_STALL`).
- **…and then never came back** there: an address the session had named, taken by something that accepts every connection (a TUN-mode
  proxy on this machine took the host's public address), failed its handshake and ended the round as "offline" every 1–15 s without the
  relay ever being asked. Now the relay is asked next.
- Not changed: a relay try that never answers waits out the handshake's 6 s before the next (a carrier refusing new flows for a while is
  waited out at that pace); the first new connection through a relay whose computer still holds the old session often meets that
  session's last picture and is let go, the next one 0.4 s later gets in.

The computer viewer is checked end to end by `a_relay_connection_gone_dark_is_let_go_and_comes_back` and `…_in_its_first_second_…`
(`crates/blurt-remote/tests/viewer.rs`: the real host, `server.js`, the same blackhole in Rust; skipped without node's `ws`). Before: let go
13.5 s and 17.4 s after, never connected again in 40 s. Now: let go 9.5–10.4 s after (its 10 s), connected again at 13.4–15.0 s, frames and a
key through. The Mac's viewer (`RemoteViewerLink`) has the phones' pong rule and no check, and wasn't changed beyond sharing the number.

Not tried: a real iPhone on a real carrier, so whether the colleague's network changed that often is not known; a real Android phone.

### What the pad says (2026-11-16)

The founder, using it from the sofa: when the connection dropped, was coming back or hadn't come up, the words saying so were too small to
read. They were: "Connecting to *name*…" at 12 pt, white 42 %, in the pad's top corner (the same line that names the computer when all is
well), and "Can't reach *name*. Check…" at 15 pt regular, white 66 %, with no mark and nothing to tap. Now:

- **Connected and working, the pad says nothing**: the computer's name stays where it was, small (12 pt, "*name* · Internet" over a relay).
- **Anything else is one card in the middle of the pad**, where the thumb and the eye already are: a mark, a strong line that names the
  state (17 pt semibold; medium on Android), at most one line with the one thing to do (15 pt), at most one button for it. A slab like the
  keys (`slab` on the pad's glass, a hairline), so it reads over the computer's picture too. Contrast on the slab: the strong line 13 : 1,
  the second line 10 : 1, the amber mark 8 : 1 (`attn`, docs/design/system.md), always with its triangle, never colour alone. The app is
  dark only.
- The words follow the system's text size (Dynamic Type; Android's font scale) up to about one and a half times, where the card still
  fits a phone's pad; longer words wrap, they are never shrunk or cut. Only the card's buttons take touches: the pad under the words is
  still the pad.

| State | Mark | Strong line | Second line | Button |
|---|---|---|---|---|
| Connecting (app opened, come back to, another computer chosen) | spinner | Connecting to *name*… 正在连接 *name*… | | |
| A session went while in use | spinner | Reconnecting to *name*… 正在重新连接 *name*… | | |
| Nothing answers for 8 s, no relay | amber triangle | Can't reach *name* 连不上 *name* | Check that Blurt is running and both are on the same network. To connect from anywhere, set a relay in Blurt's Settings → Remote Control on the computer. 确认 Blurt 在运行，手机和电脑连着同一个网络。不在同一网络时，先在电脑的 设置 → 远程控制 里设置中转。 (the same network is only needed without a relay, so the line names the relay, 中转, as the way to connect from anywhere; a pairing that can't reach the computer says the same, in the same order) | Retry 重试; Try Another Computer below it when there is one |
| The same, the computer has a relay | amber triangle | Can't reach *name* | Check that the computer isn't asleep and Blurt is running. 确认电脑没有进入睡眠，Blurt 在运行。 | the same |
| The computer has forgotten this phone | amber triangle | Needs pairing again 需要重新配对 | *name* no longer knows this iPhone. | Scan Code |
| Another phone took it | phone | Another phone is connected 另一台设备已连接 | | Take Over 接管 (a button since 2026-11-26, not any touch) |
| The computer ended it | phone | *name* ended the connection. | | Reconnect 重新连接 |
| Met on the public connection service | spinner | Connecting directly to *name*… 正在与 *name* 建立直连… | | |
| The phone has no network | amber triangle | No network 无网络连接 | Turn on Wi-Fi or mobile data to reconnect. 打开 Wi‑Fi 或移动数据后会自动重新连接。 | |
| Can't reach it, its relay knows since when | amber triangle | Can't reach *name* | Asleep since *time*… / Last online *time*… | Retry |
| Connected, its screen is locked, the picture on | amber triangle | *name* is locked *name* 已锁屏 | The picture comes back once it's unlocked. 解锁后画面会自动恢复。 | |
| No computer yet | code | Pair with your computer 与电脑配对 | On your computer, open Blurt's Settings and choose Phone. | Scan Code |
| The computer is asking its owner | spinner | Waiting for your computer 等待电脑确认 | Allow this iPhone in Blurt's Settings… Check that it shows *digits*. | |
| A pairing didn't take (8 s) | amber triangle | Pairing didn't work 配对没有成功 | why, in Link's sentence | what the state under it has |
| Connected, can't control | amber triangle | Can't control *name* 无法控制 *name* | what to allow, per kind of computer | |
| Connected, the screen can't be shown | amber triangle | Can't show the screen 无法显示屏幕 | permission, or off in Settings | |

Which lines a state gets is one pure table on each phone, with the same tests: `Model/LinkStatus.swift` (`StatusBanner.of`) and Android's
`core/LinkStatus.kt`. The card is `Pad/StatusCard.swift` and `pad/StatusCard.kt`. Retry (`Link.tryAgain`) starts the same attempts over at
once and the card says "connecting" again: Link was already trying every 3 s, the button is for the moment the user has just woken the
computer. Nothing on the wire changed.

A drop is told apart from a first connection by following the states (`StatusFollower`): only a session that went while the app was in
front is one. Then the thumb feels it go (the "let go" tap) and come back (the "took hold" tap), VoiceOver and TalkBack say what the card
says when it changes, and "Connected to *name*" when it's back. Opening the app or choosing another computer taps nothing.

Settings → Computers: the computer in hand, when it isn't connected, says so at 15 pt medium with the same mark (a spinner, the amber
triangle), not as a 13 pt caption.

Seen on the iPhone 17 simulator and the `blurt_phone` emulator against the fake host (started, stopped, started again), English and
Chinese, portrait and landscape, and at an accessibility text size: promo/cases/capabilities-2026-11-16/phone-status. Not on a real phone
yet, and not with VoiceOver or TalkBack listening.

## Screen

A test build of showing the Mac's screen on the phone, off unless asked for; while off nothing is captured or sent. ScreenCaptureKit →
VideoToolbox HEVC (low-latency rate control, no reordering, 12 Mbps cap) → sealed UDP datagrams of up to 1,180 bytes → hardware
decode. A missing piece is asked for again and the frames behind it wait a few ms for it; a frame lost for good is answered with a
small refresh from a frame the phone acknowledged, not a keyframe ([remote-realtime.md](remote-realtime.md), 2026-11-09: with 1 % of
pieces lost, 59 frames a second and no keyframes, where 1.0.14 showed 24–34 with freezes of up to 1.6 s). Windows and Linux hosts: see
remote-hosts.md.

Measured 2026-11-07, iPhone 16 ↔ MacBook over home Wi-Fi, three runs of 12 s a stage, a 1512×945 window of made-up terminal text
scrolling at 30 Hz, stream 2042 px wide at most:

| Stage | fps | Mbps | Age of frame at decode, ms (p50 / p95 / max) |
|---|---|---|---|
| Whole window | 56–57 | 12.2 | 15–17 / 67–126 / 94–220 |
| 2× | 56–57 | 3.8 | 10 / 57–62 / 82–89 |
| 3× | 57 | 1.3 | 8 / 56–58 / 78 (one run hit a Wi-Fi stall: 224 / 406) |

Age is from the Mac composing the frame to the phone decoding it; the phone's panel adds up to 16 ms and the Mac's own display path isn't
counted. Encode 3 ms, decode 1.5–3 ms, no frames lost, no keyframes requested once stale frames were fixed.

Pointer path, gaps between 10 ms probes arriving at the Mac, ms:

| | p50 | p95 | p99 |
|---|---|---|---|
| Video off | 10 | 11–13 | 75–205 |
| Whole window | 10 | 14.5 | 79 |
| 2× / 3× | 10 | 13 | 74–75 |

So the video doesn't disturb the pointer. About 1 % of gaps reach 75 ms with or without it; turning peer-to-peer Wi-Fi off for these
connections didn't change that. Text stayed sharp while scrolling at every zoom, small Chinese included.

### How it works now

- The display button turns it on and off; while off nothing is captured or sent. The Mac and its display stay awake while it shows.
- **The pad is the stage, and the picture sits in it like a photo** (founder, 2026-11-07: an earlier version kept the pad to the Mac's shape, and
  zoomed in the black around it was wasted). Whole and letterboxed at first, near the thumb in portrait; zoomed, it fills all the room there is,
  whatever its shape. The Mac is sent a crop of the screen's own shape around what's in view. Portrait: everything above the keys. Landscape: the
  full height, between the two columns. Opening the keys leaves the stage beside them, so all of the picture stays in view. Corners are 6 pt: a rounded corner on a picture is a piece of the screen not seen.
  The button to turn it off is always outside the picture: it was once on top of it, white on white.
- **The phone owns the view; a pinch zooms it there and nothing on the Mac** (founder, 2026-11-07: with the screen off it stays ⌘+ / ⌘−). The first
  version scaled the picture about its centre and then the Mac cropped around the pointer, so the view jumped when the fingers lifted. Now it
  works like a photo: the point between the fingers stays under them, it stretches a little past the whole screen and springs back. The Mac is
  asked for that part of the screen up to 30 times a second while the view moves (10 over the relay; it was 7 and 3 until 2026-11-11, from when each ask went through ScreenCaptureKit and held frames), and for where the view will be when that frame arrives rather than where it is (`ViewPort.crop(ahead:)`: its speed over a twentieth of a second plus the round trip, no more than a quarter of what's in view), so with one finger moving the picture the edge coming into view is sharp as it comes instead of a strip of the last whole picture; at the same output size, so the text gets sharper the closer you look. Every
  frame says which part it shows (`RemoteCrop`, in the payload), and goes onto a plain layer in one commit with where that part belongs, so a new
  crop changes only the sharpness. A sample-buffer layer can't do that: it shows frames on its own clock, and each crop change twitched the picture. Zoomed in, the Mac captures the whole display and cuts the part in view out of each frame on the GPU, so a new crop shows on the next frame (20 ms from the phone asking, p50) and nothing waits; ScreenCaptureKit's own crop held frames 24 ms at each change (remote-realtime.md §5).
- **Two fingers scroll the Mac, zoomed in or not**, both ways, as on its own trackpad, and what's under the fingers scrolls: the pointer goes there
  first, so the session list and the conversation beside it in Claude Code each scroll on their own (founder, 2026-11-08). An earlier version made
  two fingers move the zoomed picture, as in Photos, and the article under them didn't scroll. Away from the picture (the pad between the
  thumbs, Touch Mode off) the picture moves with the pointer: one finger is the pointer, which pushes the view when it nears an edge, and a
  pinch moves it as it zooms. Two fingers moving together are never quite
  the same distance apart: a scroll stays a scroll until they come 36 pt apart or together, then it's a pinch and nothing jumps. A last sight of
  the whole screen sits under the video, so a move past what's been sent shows that until the sharp part comes. If the view has moved off the
  pointer, the next touch brings the pointer to the middle of the view: what you touch is what you're looking at. The pointer slows with the square
  root of the zoom. The arrow key is keys, not a scroll: it moves a cursor or a selection.
- **The pointer isn't in the video.** Its position goes on its own, 60 times a second and twice a second regardless (they can be lost), and the
  phone draws it, moving it ahead on its own strokes, so it's never a frame late. The Mac has the last word once that word includes every
  move the phone has sent (2026-11-11): the phone numbers its pointer instructions and the Mac says with each place how far it has got
  (remote-protocol.md §The pointer's numbers). Before that the Mac's last place counted 120 ms after a stroke, or 1.5 round trips, whether or
  not it was from before the last moves; whenever a place came later than that (Wi-Fi's jitter, and nearly always over the relay, where
  places go 15 a second behind the picture in one stream) the pointer jumped back and then forward again, and zoomed in the next stroke
  then really put the computer's pointer in the middle of the view (founder on an iPad, 2026-11-10: "光标挪过去，它又跳回来"). A move lost
  on the way never gets its number, so after max(0.5 s, 4 round trips) the Mac's place counts anyway (3 s in the relay's stream, where
  nothing is lost). An earlier version dropped what arrived during a stroke, and nothing arrives after one, so the two drifted apart stroke
  by stroke and clicks missed (founder, 2026-11-07). Its shape goes when it changes.
- **Zoomed in, one finger on the picture moves the picture** (founder on an iPad, 2026-11-10: pushing the pointer to an edge to see another
  part isn't how a hand expects a picture to move, and on glass the pointer rarely needs moving). In Touch Mode a tap already lands under the
  finger, so sliding a finger to move the pointer was the redundant gesture there: what's too small to hit is what the zoom is for, and the
  pointer by itself has the pad between the thumbs, a mouse or the Pencil. So the zoomed picture is a photo: one finger moves it, a flick
  sends it coasting (a scroll view's own slowing, 0.998 a millisecond) until the screen's edge or a touch, which stops it without clicking
  and may move it on. A hold is the computer's press only for a finger that hasn't moved yet (the mouse button going down, then the drag
  that selects: the founder uses it constantly, 2026-11-11): a finger that has begun to move the picture goes on moving it however long it
  rests on the way, and nothing is ever pressed. A second finger joining zooms it; one finger left after a pinch goes on moving it. Hold then drag is still the
  computer's drag, and held within 36 pt of the stage's edge it takes the view along (up to 700 pt a second), so a selection can run past
  what's in view. Two fingers still scroll the computer, pinch still zooms, three fingers are still the desktops. Not zoomed in there is
  nothing to move, and one finger is the pointer as before. Reading another part of the screen no longer drags the computer's pointer over
  it, with the hovers that sets off. `PadEngine` (`panView`, `.panning`, `.viewCoast`), `ScreenStream.coastView`.
- **The glass is the screen.** With the picture showing, a tap clicks what's under the finger, two fingers right-click there, a hold brings the pointer
  to the finger, and hold then drag follows it, so the pointer's position stops mattering for anything big enough to hit. Moving a finger is
  still the trackpad, for what isn't. A touch off the picture does nothing. Settings → Touch Mode (触控模式) turns it off: taps and scrolls then act
  at the pointer, as on a trackpad.

### What it costs (2026-11-08)

One choice in Settings → Mac Screen, not a frame rate, a resolution and a bitrate to work out. It sets a ceiling (ScreenPlan). Away on Wi-Fi,
Auto used to ask every device for 1800 across; on an iPad that is the picture stretched half as wide again, and text soft however long it stood
(founder on an iPad 13" over the relay, 2026-11-10). A screen 1000 pt or more the long way now gets two pixels a point, which is all an iPad has,
and the rate goes with the pixels, 4 Mbps at 1800 up to 8. A phone stays at 1800: that is two pixels a point there already. Mobile data and a
choice of Balanced or Data Saver are as they were.

| | Width | Most Mbps | fps | Most MB a minute |
|---|---|---|---|---|
| Auto, same network | the phone's | 12 | the panel's: 60, 120 on ProMotion | 90 |
| Auto, Wi-Fi elsewhere | 1800; on a big screen two pixels a point (an iPad 13": 2752) | 4; 8 at 2752 | 30 | 30; 60 |
| Auto, mobile data | 1440 | 2 | 24 | 15 |
| Auto, Low Data Mode, or Data Saver | 1280 | 1 | 15 | 8 |
| Sharp, away / Balanced | the phone's / 1800 | 8 / 4 | 30 | 60 / 30 |

Under the ceiling (RemoteRate): the phone reports every second what arrived, every five while nothing does. Away it starts at half and climbs while
the picture uses what it has. A growing round trip, a full socket, too much on the way, or 5 % of frames lost over five seconds (one lost frame on
Wi-Fi says nothing) bring it down at once, to a little under what's getting through, then it waits to see the effect. (A growing round trip only once it lasts and
less arrives than went: home Wi-Fi swings on its own, 2026-12-28, [remote-realtime.md §12](remote-realtime.md).) It doesn't climb back past 90 %
of where trouble began for 30 s. A rate that fell used to stay where it fell for as long as the screen was read, since it climbs only on a rate
in use; now a still picture's resends go half as fast again while there is room above the rate, and if all of that arrives calmly the rate
goes to nine tenths of how fast they went (2026-11-11, [remote-realtime.md §8](remote-realtime.md)). Each frame gets at least 30 kbit: with less to spend there are fewer frames, because text matters more than motion.
Over the relay's stream the Mac stops sending once more than 1.5 s of picture is on its way, because keys go the same way and mustn't wait behind it,
and doesn't answer a keyframe request while one is in that stream. If the phone gets nothing for 6 s, those bytes went down a dead path: it starts
over from a keyframe. On a direct path keyframes go in paced batches at twice the rate, since one lost piece costs the whole frame. After 45 s
untouched, away from home, it goes to 5 fps until a finger lands. A lost piece is sent again, a frame lost for good costs a small refresh, and
away from home parity pieces mend single losses without asking (2026-11-09, [remote-realtime.md](remote-realtime.md)); so losses no longer pull
the rate down, and no keyframe goes every 600 frames.

What an hour costs, from the measured rates of each kind of screen (remote-realtime.md §Data per hour), for an hour that is mostly still
(70 %), with an agent's output streaming by (25 %) and some scrolling (5 %): about 600 MB at home, 270 MB on Wi-Fi elsewhere, 160 MB on
mobile data, 90 MB on Data Saver. An hour of nothing but scrolling is the ceiling above.

A window that isn't changing still arrives from ScreenCaptureKit as complete frames at full rate, and used to cost 0.1–0.5 Mbps. Frames are now
compared byte for byte and skipped. When the picture stops the last frame goes again at real-time timestamps, each time with the encoder held
to a finer quantiser, down to the one where text is the source's equal (QP 22), each resend waiting for the one before to get through; then
nothing is sent (2026-11-11, [remote-realtime.md §7](remote-realtime.md): four resends and 0.7 s at 4 Mbps, six and 2 s at 2 Mbps). Until then
it went again at most eight times, or until a resend came out under 1.5 KB, which a sparse test window reached in two or three and a screen
full of text never did: under a few Mbps the eight ran out with the text still soft, until something moved and bought eight more (founder
on an iPad, 2026-11-10: "滚动一下就清晰了").

Measured on the made-up terminal window scrolling at 30 Hz, the worst case for a screen:

| Test | Result |
|---|---|
| Data Saver, scrolling | 0.77 Mbps, 15 fps, 12-pt English and Chinese readable |
| Still window | 2–3 frames after stopping, then 0 |
| Thin pipe, 480 kbps out of the Mac, through a local relay, scrolling | one keyframe, no reconnect, steady 300–320 kbps at 7 fps |

The microphone is 256 kbps of plain PCM while talking, about 2 MB a minute; a take is seconds long, and what the recogniser hears matters more here.

### Several displays (2026-11-09)

A Mac with a monitor or two besides its own screen. Before this, the phone saw only the display the pointer was on when the picture
started. The 左侧桌面/右侧桌面 keys and three fingers sideways are Spaces, not displays.

- **One display at a time, the one the pointer is on.** The phone's screen is small, and the pointer is where the work is. Push the pointer
  past the edge onto the next display, from the phone or the Mac's own mouse, and the picture goes with it. It goes once the pointer has
  really crossed: 150 ms on the other display or 20 pt into it, so a pointer resting on the edge doesn't flip it back and forth.
- **The screen button chooses, and nothing new takes room** (the founder's bar: space is the point). With two or more displays it draws
  them as they stand, each on a foot, the one shown filled. A tap still turns the picture on and off. Press and slide sideways steps to
  the next display or the one before, one per 36 pt, in the order they stand, as the cycle keys step; lift to show it. Hold, and a map
  stays up: the displays to scale, named, and Follow Pointer (跟随指针) under them. The settings button's hold switches computers the same way.
  A separate control was tried on paper first: the top row has no 36 pt to spare (the tabs would drop to 30 pt each, and 字母 / Letters
  already shrink to fit).
- **The map takes the keys' place, never the picture's.** In portrait and on a big screen it covers the rows of keys under the top row,
  exactly their size, so the picture stays in full view while choosing. With the keys put away (a phone on its side, an iPad with the
  keys away) there's nothing under the button, so it comes up beside it, only while choosing.
- **A display chosen stays chosen** until Follow Pointer (the map shows which; a pin on the button was dropped as ugly, founder 2026-11-10), or until it's unplugged: then it's back to following.
  Choosing moves the pointer to the middle of that display, where the eyes go next, and the Mac shows the display's name for a moment at
  the bottom of it. A switch by following shows nothing on the Mac: the person moved the pointer there and saw it go. With the chosen
  display pinned, the pointer may leave it: the picture stays, the pointer isn't drawn, and a tap on the picture brings it back there.
  Choosing with the picture off turns it on: choosing what to see is asking to see it.
- **Another display is another screen**: the view starts whole. The last picture of the display left stays up and fades (0.22 s) as the
  first frame of the new one arrives, so the change is seen and never black; frames still on their way from the old one are told apart by
  their shape and dropped.
- **No gesture on the picture for it.** Three fingers sideways are Spaces, and the founder's; giving them a second meaning by context is
  a guess the hand can't see. An edge push already works without anything new: in following, the pointer pushed past the edge is the
  switch. In Touch Mode a dragged pointer stops at the picture's edge, so a drag can't change display by accident, and pinned means stay.
- **The pointer drawn on the phone crosses as the Mac's does**: the phone knows the arrangement, so its own guess runs off the picture
  onto a neighbour and stops only at the edge of them all, instead of sticking to the edge until the Mac says otherwise.
- **Mac**: the same ScreenCaptureKit stream changes its filter and configuration to the new display (`updateContentFilter`, macOS 14;
  on 13 the stream starts again), with an encoder of the new shape and a keyframe. The phone asks for an output box that fits every
  display's shape (`PadViewController`), so a switch needs no new request. Before that, each switch restarted the whole stream 1.5 s later.
  Displays come from `CGGetActiveDisplayList` (mirrors left out), names from `NSScreen`, changes from `CGDisplayRegisterReconfigurationCallback`.

Measured 2026-11-09, simulator ↔ this Mac (MacBook Pro 1728×1117 pt + DELL P2725QE at 1920×1080 pt, side by side), loopback network, three
runs of six switches (both ways, chosen and followed):

| From | To | ms |
|---|---|---|
| The Mac starts the switch | the filter and configuration changed | 52–98 |
| The Mac starts the switch | the new display's first frame (a keyframe, 30–82 KB) sent | 91–146 |
| The phone hears `screenView` | that frame is up | 38–63 |
| A display chosen on the phone | its first frame up on the phone | 105–167 |

The follow switch takes the same, after the 150 ms the pointer has to stay. Not measured on a real phone or over Wi-Fi: add a round trip.

Test hooks (debug builds): with `BLURT_TEST_COMMANDS=1` and nothing posted, the Mac moves a pretend pointer, so following it from display to
display is tried without moving anyone's real one. On the phone, `BLURT_DISPLAY_TEST=1` walks the switcher by itself (picture on, map held,
each display chosen, a slide, back to following, strokes across and back) and logs each step on the Mac (`display_test`, `display_switch`).

## Away from home

Since 2026-11-19: with no relay of the owner's own, the phone and the computer can meet at Blurt's **go-between**
(`wss://meet.blurt.work`, free, best effort, on by default in Settings → Remote Control → Away from home) and move the whole session onto the
direct UDP path; and a host's Tailscale or ZeroTier addresses are offered like local ones. Which path wins, the wire, the stream over UDP
and what each end says: [remote-go-between.md](remote-go-between.md). What follows is the owner's own relay, unchanged.

Three routes, tried together, best one kept:

| Route | When | Carries | Feel |
|---|---|---|---|
| Local | Same network, or peer-to-peer Wi-Fi | Everything | As measured above |
| Direct | Away; a path opens to the Mac | Pointer, video (UDP); control stays on the relay | Close to local, depends on the networks |
| Relay | Away; once the Mac has a relay address | Everything, stream of sealed frames | Depends on how near the relay is |

- **Relay:** Blurt doesn't run one that carries sessions: it's an open-source project, and a shared relay would be a cost and a service to
  keep up (founder, 2026-11-07). The go-between only introduces the two ends and stays quiet once they talk directly (remote-go-between.md).
  Each owner runs their own, a Cloudflare Worker with one hibernating Durable Object per paired phone or one Node process on a server
  (tools/remote-relay, same protocol), and pastes its address into Settings → Remote Control → Relay Address. Copy Instructions there gives a prompt
  for Claude Code or Codex that does the setup. The address is in the pairing code and reaches the phone again inside each sealed session, so the phone has nothing to configure.
  `ws://` works too and needs no domain. The frames are sealed either way, so nobody on the network reads or forges them, but over `ws://`
  the address (the relay's secret), the room and the hello (the phone's device id) travel in the clear: whoever sees them can use the
  relay as a pipe, keep replacing the phone in its room (the relay closes the older socket), and recognise the pair on other networks,
  until the secret changes. `wss://` is the default; `ws://` is for a network the owner trusts. The room is an HMAC of the pair's key. The relay has no key.
- **Several Macs, one relay:** a phone keeps a list of Macs, each with its own key and so its own room: one address serves them all. Pair each Mac once
  by its code, from any network if that Mac has a relay. A Mac with no relay takes the one a phone already uses for its other Macs, unless its owner
  cleared the field, and Settings says it came from the phone. A code used over the relay needs a yes on the Mac, in Settings: otherwise a photo of the
screen would be enough from anywhere. A code only becomes a Mac on the phone once that Mac has answered it, so a stale one can't hurt a working pairing,
and a Mac paired again replaces its old entry on both ends. Tap a Mac in Settings to switch, or hold the
  settings button on the main screen; each row says whether it's connected, on this network or reachable by relay. A Mac can have several phones, one
  driving at a time. Removing on the phone tells the Mac.
- **Direct:** once a session is up on the relay, both ends trade addresses inside it (public IPv6, the IPv4 a STUN server sees, LAN
  addresses) and send each other packets to open their firewalls. The first that answers carries the pointer and video. Some networks can't
  do this (symmetric NAT, mobile carriers' CGNAT without IPv6); then it stays on the relay.
- **Over the relay** pointer messages drop to 30 a second and a frame is skipped rather than queued; the picture follows §What it costs. Back home the
  local network takes over by itself, checked every 10 s.
- With an address set, the Mac holds one idle WebSocket per paired phone. No address, nothing leaves the network. The Mac stays awake only while
  a phone is connected, so a sleeping Mac is out of reach.

Measured from this Mac through a US VPN, Cloudflare's IAD: relay round trip about 630 ms. From a Chinese network Cloudflare's free plan usually
lands on the US west coast or Hong Kong, so a server in China is much nearer: a relay on a server in mainland China measured 10 ms from
home on a direct route. A VPN that sends the relay's domain abroad undoes that: such a domain needs a direct rule.

Quota, from Cloudflare's Durable Objects pricing page: 100,000 requests a day on the free plan, incoming WebSocket messages count 20:1, outgoing
are free, reset at 00:00 UTC. A screen session on the relay is about 70 incoming messages a second (15 video frames, 30 pointer, 30 cursor), so
3.5 requests a second: about 8 hours a day, shared by every user. Direct and local traffic doesn't count.

A server has no such quota, only its bandwidth: the picture over a relay is up to 2–4 Mbps per person and follows what the link carries. A small server's
outbound (a flat 3–4 Mbps is common in China) is enough for its owner and no one else.

## Security

A key press here is a key press on the Mac, and earlier apps in this category had unauthenticated RCE over UDP.

- Pairing: QR code with a 256-bit key, good for one connection within two minutes. That connection spends it and is sent a
  new key inside the sealed session; the phone becomes a device only when it confirms keeping it. A photo of the code is
  worth nothing afterwards. The same code as text (Copy Link, good for 10 minutes once copied) pairs a phone that isn't beside the
  computer: the pairing screen always has the link field with Paste under the scanner (2026-11-27; before, only without a camera).
  iOS uses the system's PasteButton, so pasting asks nothing; Android reads the clipboard only on the tap. The link is found inside
  a pasted message too (remote-protocol.md § Pairing link), and the same yes and digits follow as for a scan.
- **Every new phone needs a yes on the Mac, on any network**, and both show the same six digits from the handshake transcript and a nonce
  the phone committed to in its hello and reveals only after the Mac has answered, so nobody in the middle can choose an answer that makes
  the digits match (as Bluetooth's numeric comparison does). The yes is for the phone showing them. A code answers at most 8 handshakes,
  and a phone gives a code up after 3 sessions that never came to a question, so the digits can't be tried for. A question nobody
  answers is a no after two minutes. One new phone at a time; another using a code meanwhile is turned away, and the answer is tied to the
  session it was asked about. Allow is not the default button. (Security review, 2026-11-08: a code used on the local network went
  straight in, so a photo of it plus any route to the port, peer-to-peer Wi-Fi included, was enough; and a yes could be given to whoever
  asked last.)
- **A session opens only with the key its id has now**, compared in constant time. The review found a hole: a handshake begun with a
  code on a waiting relay connection stayed open after the owner paired on the local network, and its first sealed frame, hours later,
  was taken as the paired phone's. Now that's refused, the relay connection in a spent code's room is closed, and a waiting relay
  connection that has answered a hello has 6 s to see a sealed frame.
- Only a phone the owner just said yes to may set this Mac's relay or drop an older entry of its own.
- Test hooks (a code on stdout, keys in a file, an automatic yes, snapshots to a folder) exist in debug builds only, so no other program
  can borrow a release build's Screen Recording or microphone through them.
- Session: X25519 ephemerals, HKDF salted with the paired key and bound to the transcript, one ChaCha20-Poly1305 key each way,
  counter nonces. A stolen paired key can't read past traffic. UDP packets are sealed too; replays and overtaken packets drop.
- Blurt doesn't listen until a phone is paired. Nothing but the handshake is acted on before a session has greeted. Before
  the handshake a frame is at most 1 KB, at most 16 handshakes at once, a refusal closes the connection, and a UDP flow that
  isn't the session's is cancelled on its first packet.
- Links from outside the app ask before pairing: a web page can open `blurtremote://`.
- The relay and direct paths use the same handshake and seals as the local network; neither can read or forge a frame. Candidates are
  only exchanged inside the sealed session, between paired devices.
- A refused handshake is unauthenticated, so it's only believed when no other way in worked.
- Keys: iOS Keychain (this device only), macOS login Keychain. Sequences are capped (32 steps, 3 s of waits), text at 64 KB; a screen
  request's numbers are clamped. The 1 MB frame limit applies only after the first sealed frame.
- Left as they are (low): the relay can see room names, timing and sizes and can drop traffic, never read or forge it; a refusal
  during pairing is unauthenticated; scanning a code that claims an already paired Mac's id replaces that entry only after a confirmation
  (from the camera or the in-app scanner alike); a phone the owner approved may still offer this Mac the relay another of its Macs uses.

Peer-to-peer means anyone in radio range can reach the handshake (no further), and sees the Bonjour name and Mac id.

## Open

- All pt and ms values above are starting points to tune by hand.
- Not tried away from home on a real phone: relay latency from China, whether a direct path opens over mobile data.
- Not tried on a real phone: tap-where-you-touch against real windows, hold-and-drag on Blurt's area selection.
- Several displays (§Several displays): not tried on a real phone or with a real finger on the button (the switcher was walked by its test
  hook and drawn by `DisplaySwitchTests`), nor with three displays, one above another, or a display unplugged mid-picture.
- macOS Local Network and firewall behaviour for the signed release app.
- Bare letters typed as keys while the Mac's input method is on (digits are fine) go into its composition.
- Tap then drag clicks once first (the click can't wait for what comes next without delaying every tap).
- App Store: the free iPhone and iPad client uses `work.blurt.remote`. Review notes list companion setup, service providers, and regional availability. Attach a real-device recording from launch through pairing, control, and transfer for the first review. See [App Store metadata](../../apps/ios/app-store/metadata.md).

## iPad and iPhone Duo

2026-11-09. Status: the iPad is tested on the iPad Pro 13" and 11" (M4) simulators. The iPhone Duo runs closed on its own simulator (Xcode
27.2, iOS 27.2), in portrait and turned both ways, and its open display, its folds and opening mid-session are tested as layouts at its sizes
(unit tests, and renders of the real main screen). The simulator couldn't be opened here: no `simctl` command moves the hinge, and Device
Hub, which has the hinge slider, needs macOS 26.6 (this Mac runs 26.5).

What UIKit reports on the Duo closed (a debug build logs it as `BLURT_ROOM`):

| | Size | Safe area | Reserved regions |
|---|---|---|---|
| Closed, portrait | 466×678 @3× | right 84, bottom 34 | occlusion: the lens 37×37 at (400, 29), and the region kept clear around it, 84×82 in the top right corner |
| Closed, turned left / right | 678×466 | right 84 / left 84, bottom 34 | the same corner: bottom right / top left |
| Open (the panel) | 669×951 natural, 951×669 held open | not read | not read |

The hinge reports `closed`, angle 0. The 84 pt band is where iOS puts its bars on this display (Apple: toolbars and the status bar move to
the side). With the status bar hidden nothing is drawn there, so only the camera's corner is avoided: the keys get the whole width (450 pt
instead of 374) and the stage starts below the corner. The picture is 398×249, larger than on an iPhone 17 Pro (386×241). The open panel is
portrait in its own coordinates, but the phone open is wider than tall (164.6×117.8 mm), so held open the UI is 951×669 with the fold
running down the middle; turned, 669×951 with the fold across. That's how the tests take it.

**The layout depends on the room, not the device.** `PadLayout` takes six inputs: the view's size, the safe area, the fold and the cameras
as UIKit reports them (`UIView.reservedRegions`, iOS 27.1), the shape of the computer's screen, and the hand. It reads no device names, no
`userInterfaceIdiom`, and no orientation (Apple's Duo guidance says the same). An iPad window dragged to any size, Split View, Slide Over,
the Duo opening and a phone turning all go through the same arithmetic, and the tests run it at every size. There are three kinds:

| Room | Kind | Where it happens |
|---|---|---|
| at least 616 pt across and 520 down | big | an iPad full screen, Split View ½ and ⅔ on a 13", Stage Manager, the Duo open either way up |
| narrower, taller than wide | portrait | a phone, Split View ⅓ and an 11"'s ½, Slide Over, the Duo closed |
| shorter than 520, wider than tall | landscape | a phone on its side, a short window, the Duo closed and turned |

The big layout needs 616 pt: two halves wide enough for the dock's keys to stay key-shaped (no taller than 1.25 times their width), plus
a trackpad of at least 140 pt between them. In a narrower window, a portrait layout keeps the phone's block of keys, at most 456 pt wide.
The keys stay phone-sized and never stretch.

### The big stage

```
┌──────────────────── stage: picture, or trackpad ────────────────────┐
│                                                                      │
└──────────────┐                                       ┌──────────────┘
 ⚙ ⌖ ◐ ⌨ [⌘⇥]  │   trackpad between the thumbs          │ [↕] 常用 字母 符号 更多
 [ ][ ][ ]     │                                       │     [ ][ ][ ]
 …four rows…   │                                       │  …four rows…
 [⌃][⌥][⌘][⇧][⇥]                                       [esc][⌫][↩][␣][🎤]
```

- **A computer's screen is wider than these displays.** It's 16:10, against an iPad's 4:3 and the Duo's 1.42. A picture as wide as the
  display leaves a band under it, and the keys go there, so they cost the picture nothing. That's why the stage is on top and the keys
  below. A phone on its side is the opposite case (2.2:1): the free room is at the ends, so its keys go beside the picture.
- **Two halves, one per thumb.** They sit in the lower corners, where a two-handed grip puts the thumbs. A thumb sweeps about 236 pt from
  the edge it holds, and that is a half's width. Each page splits three and three (the letters five and five), and the dock five and
  five. The modifiers and ⇥ go under one thumb; esc, ⌫, ↩, space and the talk key go under the other. So one thumb holds ⌘ while the other
  presses C. The talk key is in the corner. Left-Handed mirrors the halves.
- **The top row of each half.** One half starts with the rarely needed controls at the edge (settings, find the pointer, the screen, the
  system keyboard), with ⌘Tab nearest the middle so its slide can run over the trackpad. The other half has the arrow key nearest the
  middle, then the tabs. The arrow key gets room every way: never at an edge, never in the bottom row. The row is 90 pt tall so the arrow
  key is 88 pt square, 44 pt to each edge, with ⌘Tab as big across from it and the four controls two by two (2026-11-11, see "The arrow key").
- **The tabs two by two** (2026-11-24). Beside the 88 pt arrow key, one line of 13 pt names stood in an empty box; the founder could read them but
  found them small. A strip tall enough for two lines is a grid at the one size that fits every name, up to 17 pt (`PageStrip.arrange`): 72×44 pt
  a tab. A phone's strip stays one line. Android's big panel has its tabs on a line of their own: there they grow to 17.
- **A trackpad between the thumbs.** On anything this big, the stage is out of the thumbs' reach. With no picture, the stage and this pad
  are one glass with one outline, a T that reaches down to the thumbs. With the picture showing they're two things: a screen and a trackpad.
  A pinch on the trackpad zooms the view about its middle, and the pointer moves the view.
- **The keys go away only where that helps.** Sometimes the whole deck fits in the band a whole 16:10 picture leaves (an iPad upright, the
  Duo turned tall). Then the keys stay out and there's no switch. Elsewhere (an iPad on its side, the Duo open), they start out for the
  trackpad and put themselves away when the picture shows, down to two rows: the top row and the dock. A tab brings them back on its page,
  and tapping the page that's showing puts them away again. The dock never moves.
- **The output follows the stage** (`PadLayout.outputPixels`). The computer is asked for as many pixels as the stage has, at the size a
  zoomed picture fills it. A Split View window costs less, and opening the Duo asks for more. It's asked again only when that size changes
  by more than 8 %.

Measured at these sizes (points; "picture" is a whole 16:10 screen):

| Room | Stage, keys away / out | Picture, keys away / out | Keys |
|---|---|---|---|
| iPad Pro 13" landscape, 1376×1032 | 1356×893 / 1356×685 | 1356×847 / 1096×685 | page 75×48, dock 43×48 |
| iPad Pro 13" portrait, 1032×1376 | 1012×1029, keys always out | 1012×632 | the same |
| iPad Pro 11" landscape, 1210×834 | 1190×695 / 1190×487 | 1112×695 / 779×487 | the same |
| iPad 13" Split View ½, 683×1032 | 663×685, keys always out | 663×414 | the same |
| iPad 13" Split View ⅓, 438×1032 (portrait kind) | 422×687 | 422×263 | page 66×48 |
| Duo open, 951×669 | 931×530 / 931×322 | 848×530 / 515×322 | page 75×48, dock 43×48 |
| Duo open, turned tall, 669×951 | 649×604, keys always out | 649×406 | page 75×48, trackpad 161 wide |
| Duo closed, 466×678 (portrait kind, measured) | 450×249 | 398×249 | page 71×48 |
| Duo closed, turned, 678×466 (landscape kind, measured) | 514×454 keys away | 514×321 | thumb column 56 wide |
| iPhone 17 Pro portrait, for comparison | 386×475 | 386×241 | page 60×48 |

### The fold

The fold is read with `.includeInactive`. Fully open, it's still reported (an inactive line down the middle), so the keys are already
clear of it, and folding moves nothing but the stage. Apple's guidance says the same: "keep your layout from jumping when the region
becomes active." Nothing small goes on the fold: no key, no small target, and never the one-finger scroll strip. The strip moves to the
other edge, or stops short of a fold that runs across. The words, chips and messages on the stage keep to the thumb's side. The trackpads
may cross the fold, because fingers cross a crease without trouble.

- **Open flat**: the big stage, with the gap between the halves where the fold runs.
- **Partly folded like a laptop** (the fold runs across: `reservedRegions(kind: .division)` is active and wider than tall): the picture
  takes the upper half, to be viewed from a distance. The lower half lies on the table and holds the keys and the trackpad. Fingers type
  there, so the pages' keys grow into the room (75×72 at the Duo's size, still key-shaped) instead of leaving a gap under the fold.
- **Partly folded like a book** (the fold runs down the middle): the picture goes on one page. The other page, by the holding hand, is a
  phone's remote: pad, top row, pages and dock.
- **Tent and stand** get no layout of their own. If the system gives the app half the display, that's a size like any other.
- No posture is guessed from the accelerometer, only read from UIKit. `UIHingeInteraction` is used only to ask for a new layout when the
  hinge moves.

The fold and the cameras come through `Pad/Surroundings.swift`. It compiles only against UIKit 9127.0.85 or later (the iOS 27.1 SDK) and
runs only on iOS 27.1 or later. Built with Xcode 26, it returns nothing and the layout goes by size alone. Debug builds and tests can
pretend there's a fold (`Pretend.surround`).

**Opening the Duo mid-session**: the scene is resized. The connection belongs to the app, not the view, so nothing reconnects.
- Touches in flight end cleanly (`letGo`): a drag lets go, a scroll ends, a pointer's button comes up.
- Latched modifiers stay held.
- The zoomed view keeps its middle (`ViewPort.reshape`).
- The keys go back to their starting state only when the layout changes kind (closed portrait to open big), not at every step of a window
  being dragged.
- The stream asks for the new output size 1.5 s later, and the last picture stays up until the new one arrives.

On the outer display the camera sits in a corner, not in the middle of an end. With the phone on its side, the controls stack clear of the
camera (below it, or above it turned the other way) instead of around it; UIKit reports the lens and the region kept clear around it, and
the layout keeps out of both.

### Input on an iPad

- **A keyboard** (Magic Keyboard, Smart Keyboard, Bluetooth). Its keys are the computer's (`Pad/HardwareKeys.swift`).
  - Keys go by position (the HID usage), so the computer's own keyboard layout applies.
  - Modifiers are held exactly as long as they're held here, so ⌘-click on the pad and ⌘ held through Tab Tab Tab both work. Two physical
    keys can be one modifier on the computer (⌘ and Control are both Ctrl on Windows): it goes down with the first key and up with the last.
  - Other keys are pressed, and repeat while held, on the iPad side, so a lost "up" can't leave a key stuck down. As on the screen, nothing
    destructive repeats: esc, Return, ⌃C.
  - On Windows and Linux ⌘ is Ctrl by default, so ⌘C copies as a Mac user's fingers expect. Settings → "⌘ on This Keyboard" makes it the
    Windows or Super key instead. Control is Ctrl, and Option is Alt.
  - Tab, the arrows and esc are claimed ahead of iPadOS's focus movement and dismiss (`wantsPriorityOverSystemBehavior`, with every
    combination of modifiers).
  - While the system keyboard's text field is typing, the keys belong to it.
- **What iPadOS keeps**: ⌘Tab, ⌘Space, ⌘H, and the Globe key and its shortcuts never reach an app. Holding ⌘ may still show iPadOS's own
  shortcut list. For those, use the on-screen ⌘Tab key or the computer's own keys.
- **A mouse or trackpad**: with the picture showing, the iPad's pointer over the picture is the computer's pointer, at the same spot
  (absolute, at most 60 updates a second). Clicks, right-clicks (the secondary button) and drags are its buttons. With no picture, it moves
  the computer's pointer relatively, at 1.5 times its own speed and without the phone's curve, since the iPad has already accelerated it.
  Two fingers on a trackpad, or a wheel, scroll through the same scroll phases as the glass (`UIPanGestureRecognizer`,
  `allowedScrollTypesMask = .all`, no touches), and a flick coasts on the computer. The iPad's own pointer is hidden over both pads
  (`UIPointerStyle.hidden()`), because the computer's pointer is the one drawn.
- **Apple Pencil**: with the picture showing and Touch Mode on, the Pencil is the mouse button where it lands. Down presses, a stroke
  drags, up lets go: a tap is a click and a stroke selects. With hover (iPad Pro, M2 and later), the computer's pointer follows the tip
  before it touches. With no picture, the Pencil works like a finger on the trackpad.
- **An external display or Stage Manager**: nothing reads `UIScreen.main` for layout. The window's own size and scale decide. A window's
  controls along the top stay clear (`edgeInsets(for: .safeArea(cornerAdaptation: .vertical))`).

### Develop

In debug builds, `SIMCTL_CHILD_BLURT_REMOTE_PRETEND=1` lights the keys as if connected, and `=screen` also puts a made-up desktop where
the picture goes. With `TEST_RUNNER_BLURT_RENDER_DIR` set, `RenderTests` draws the real main screen to PNGs at every room above: iPad sizes
and multitasking widths, and the Duo open, closed, turned, folded like a laptop and folded like a book. A magenta band marks the fold.

### Open

- The Duo open hasn't been run: no `simctl` command moves the hinge, and Device Hub (Xcode 27.2's, with the hinge slider) won't launch on
  macOS 26.5. Unknown until it is:
  - the open display's safe area and the fold's band when partly folded (the tests take 24 pt);
  - whether the scene resigns active while the phone opens. If it does, latched modifiers are let go, as when leaving the app.
  To check: open it in Device Hub with the debug build running and read the `BLURT_ROOM` and `BLURT_HINGE` lines in its log.
- The simulator here couldn't be turned on its side. Simulator's Rotate turned the window but not the screen, for every app. iPad landscape
  and multitasking are judged from the renders, not from screenshots of the running app.
- Not tried with a real keyboard, mouse, trackpad or Pencil on an iPad. The simulator doesn't pass through hover, pointer buttons or HID
  usages faithfully.
- With no picture showing, the iPad's pointer stops at the pad's edge, and so does the computer's pointer. Pointer lock
  (`prefersPointerLocked` with GCMouse's raw movement) would fix that, but the mouse could then no longer reach the keys.

## Files and the clipboard (2026-11-26)

What the user does and why: [remote-files.md](remote-files.md); the wire: [remote-protocol.md](remote-protocol.md) §Clipboard and files.

- **Transfer** (a page with an arrow up and down on it) on the bar next to the screen button opens the Transfer sheet: Send Photos…, Send Files…, Get Copied Items from the
  computer, and the list of transfers (this run, then the last 50 finished). It's lit while something goes or waits. The bar gained a control
  everywhere: in portrait the four icons by the arrow key are 32 pt wide instead of 36 (settings keeps 36, the room a left-handed slide needs),
  so the tabs lose 16 pt (156 → 136 pt on a 402 pt phone; tab names shrink to fit, as they already did); in landscape the island's end holds
  two controls above the island and three below, each as tall as three can be between the island and the corner (35 pt on a 402 pt-tall
  phone, 42 where there's room); on a big screen the lower row of the controls is in thirds (the screen, Transfer, the keyboard).
- What Get Copied Items brings shows under its button in the sheet; with the sheet away, as a toast at the top of the stage (an image with
  **Save to Photos** on it). Nothing is written to Photos without that tap, and the add-only permission is asked on the first one.
- Received files go to the app's Documents, which Files shows under the app's home-screen name (**Blurt**).
- **Share → Blurt** (the share extension) names the computer last controlled; the app sends what was shared once it's open and connected to
  that computer. Paste from This Device sends a copied image as the clipboard's content (the computer pastes it).
- On the phone network, more than 100 MB either way asks first.
- Debug builds: `SIMCTL_CHILD_BLURT_REMOTE_PRETEND_TRANSFERS=1` (with `BLURT_REMOTE_TEST_HOST`) fills the list with each kind of row; `=sheet`
  opens the sheet, `=toast` shows the toast. Screenshots: `promo/cases/remote-files-1126/ios/`.
