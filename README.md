<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="assets/peep-readme-dark.png"><img src="assets/peep-readme.png" width="132" alt="Blurt"></picture></p>
<h1 align="center">Blurt</h1>
<p align="center"><b>The keyboard for the agent era.</b><br>
Tell your agents what you want by voice, screenshot and screen recording. Runs locally. Free and open source.<br>
<a href="https://blurt.work/en/">Website</a> · <a href="README.zh-CN.md">中文</a> · <a href="docs/guide.md">User guide</a> · <a href="https://github.com/AGIHunt/blurt/issues">Issues</a> · <a href="#community">WeChat group</a></p>

<p align="center"><a href="https://blurt.work/en/#film"><img src="assets/film-poster.jpg" width="720" alt="Watch the 1-minute video"></a></p>
<p align="center"><sub><a href="https://blurt.work/en/#film">Watch the 1-minute video</a> · <a href="https://github.com/AGIHunt/blurt/releases/latest/download/Blurt.dmg">Download for Mac</a></sub></p>

---

Blurt gets what you say, show and record into the agents you already use, like Claude Code, Codex, Cursor, Claude and ChatGPT.
It isn't an agent and doesn't replace yours.

## Highlights

- **Dictation that's free and runs on your Mac.** Tap `Fn` in any app, talk, and tap again. With the local speech model, the text is
  ready 0.39 s after a minute of speech. No word limit, no account. Double-tap `Fn` to send it.
- **Show it instead of describing it.** Press `⌥A`, drag over the screen and say what's wrong. Drag the card into Claude Code or a chat, and
  the picture and your words go in together.
- **A walkthrough becomes items for your agent.** Press `⌥R`, use your product and talk. Your agent writes the items, each with a
  screenshot, the steps and the related code. About $2 a session, billed to your agent.
- **Your phone controls the computer.** Use it as the trackpad, keyboard and microphone of a Mac, Windows or Linux computer, and see the screen
  on the phone, even across networks.

## Platforms

| | What it does | Get it |
|---|---|---|
| **Mac** (macOS 13 or later) | Everything below | [Download](https://github.com/AGIHunt/blurt/releases/latest/download/Blurt.dmg), signed and notarized, updates itself |
| **Windows** 10 (1903 or later) and 11 | Dictation, snaps, voice notes, copy and translate text from screen, recording, Remote Control. Polish uses a cloud model. | [Releases](https://github.com/AGIHunt/blurt/releases), updates itself. The installer isn't signed yet: when SmartScreen asks, choose More info → Run anyway. |
| **Linux** (Ubuntu 24.04 or later, Debian 13 or later) | The same as Windows | `.deb` or AppImage on [Releases](https://github.com/AGIHunt/blurt/releases), updates itself |
| **Android** 8 or later | Remote Control | APK on [Releases](https://github.com/AGIHunt/blurt/releases), updates itself |
| **iPhone, iPad** (iOS 17 or later) | Remote Control | Blurt Remote on the [App Store](https://apps.apple.com/app/blurt-remote/id6837930182), not available in mainland China |

<table align="center"><tr>
<td align="center"><a href="https://apps.apple.com/app/blurt-remote/id6837930182"><img src="site/assets/qr/ios.svg" width="132" alt="QR code: the iPhone and iPad app on the App Store"></a><br><sub>Download for iPhone and iPad</sub></td>
<td align="center"><a href="https://blurt.work/android"><img src="site/assets/qr/android.svg" width="132" alt="QR code: the Android APK"></a><br><sub>Download for Android</sub></td>
</tr></table>

On a Mac you can also install from a terminal, or ask your agent to run it:

```bash
curl -fsSL https://blurt.work/install.sh | sh
```

On macOS 26 dictation works right away with the Mac's own speech recognition. For better accuracy and offline use, download a speech model
(2.5 GB) in Settings → Models & API. On macOS 13–15, download a model or add a cloud model key first. Local models
need Apple silicon; Macs with 8 GB use a smaller speech model and don't polish locally.

## What it does

| | Key | |
|---|---|---|
| **Dictation** | `Fn` | Tap it in any app, talk, and tap again. The words are typed at the cursor, and a double tap sends them too. Filler words are removed and punctuation added; your words aren't rewritten. While talking, double-tap `⇧` for a list or `⌘` to translate. |
| **Snap** | `⌥A` | Drag over part of the screen, say what's wrong, and draw on it if you like. The snap becomes a card. Drag it into an agent, a chat or a terminal, and the picture goes in with your words. |
| **Voice Note** | `⌥V` | A snap without the picture. |
| **Copy Text from Screen** | `⌥C` | Drag over text you can't select in a screenshot, a video, a page or a terminal. In about 0.2 s it's on the clipboard and pasted into the app in front, with lists, tables and code indentation as they were. |
| **Translate Text from Screen** | `⌥T` | The same drag. The text is translated, then pasted or copied. |
| **Record** | `⌥R` | Talk while you use your product. Your agent turns the recording into items, each with a screenshot, the spot marked on it, steps to reproduce and the related code. Review them, then hand them to your agent or send a teammate a `.zip`. |
| **Remote Control** | | Use your phone as the computer's trackpad, keyboard and microphone, and see its screen. One computer can control another too. [More below](#remote-control). |

Keys shown are the Mac's. On Windows, ⌥ is Alt+Shift and dictation is Right Alt; on Linux you pick the dictation key the first time. Every
shortcut can be changed in Settings.

Dictation also has Words: a name you correct by hand can go into it right away. With “Only my voice” on, what other people nearby say isn't
typed. Blurt remembers lists and translation on or off for each app. You can dictate with macOS's own recognition, a local model, or a cloud model from about a dozen services such as OpenAI,
Anthropic, Gemini, DeepSeek and Kimi.

## With your agents

In Settings → Agents, click Connect…, and Blurt adds its skill and MCP to your agents, such as Claude Code, Codex, Cursor, Gemini CLI, Kimi Code,
OpenCode and WorkBuddy. Then start a session and say "start blurt", or ask about your items.

- Reviewed items become one instruction to paste into your agent (`⌘↩`). The agent reports progress over MCP, and an item is done when you say so.
- Organizing a recording uses your own agent, about $2 a session.
- Blurt only writes files and has no Slack, Linear or GitHub connectors. To file or post something there, ask your agent.

Without the app, the skill works on its own: `npx skills add AGIHunt/blurt -g`.

## Remote Control

On the computer you want to control, open Remote Control → Add Device…. Scan the code with your phone, or paste the pairing link on
another computer. When both show the same digits, click Allow on the computer.

- **Phone to computer**: an iPhone, iPad, or Android phone or tablet controls a Mac, Windows or Linux computer. The phone's talk key dictates on
  the computer, like Fn, and the keyboard matches the computer you control.
- **Computer to computer**: any of Mac, Windows and Linux, with one window per computer.
- **Clipboard and files** go both ways. Received files go to Downloads/Blurt.
- **Locked screens**: unlock a locked Mac by typing its password on the phone. On Windows, turn on “Allow at the lock and login screens” to
  use the login screen and UAC prompts.

**How it connects.** On the same network, directly. On different networks, Blurt's public connection service tries a direct connection. When it
can't make one, the session goes through Blurt's server in Hong Kong. That server is free and shared, with no guarantee. The picture is limited to
Data Saver quality and may be slow in the evening, and when the server is busy you get the pointer and keys without the picture. For a
faster, steadier connection, set up [your own relay](tools/remote-relay/README.md) on the computer.

**Security.** Only devices you paired and allowed on the computer can connect. The picture, keystrokes, voice and files are encrypted end to end.
Only your two paired devices hold the keys, so no relay, Blurt's server included, can read or change them. A relay sees both devices' IP
addresses, when they connect and how much data passes, and Blurt's server writes none of this to disk. The controlled computer always shows which
device is controlling it, and you can disconnect at any time. Don't share your pairing code or link. How it works:
[remote-protocol.md](docs/design/remote-protocol.md).

## Privacy

- Dictation, Copy Text from Screen and recording transcripts are processed on your device by default. Audio or text goes to a cloud service only
  when you add its key and turn that feature on.
- No account needed.
- Snaps, recordings and items stay in your folders (`~/Blurt`, or `.blurt/` in a project). Dictation history is kept for 30 days. You can change
  this, or stop keeping the audio.
- When your agent organizes a recording, the transcript and a few screenshots go to that agent's provider, like anything else you give it.
- Send Feedback sends only the dictations you select. Only Blurt's developers can see them, and they're deleted within 14 days.

More:

- The [user guide](docs/guide.md) covers every feature.
- The [FAQ](docs/faq.md) has the models and their sizes, what it costs, the full privacy notes and a comparison with similar apps.
- [SKILL.md](skills/blurt/SKILL.md) is for agents.

## Community

Questions, feedback and release news are in the WeChat group Blurt 用户群. To join, reply blurt to the WeChat account AGI Hunt. Bugs and ideas
are welcome as [GitHub issues](https://github.com/AGIHunt/blurt/issues).

<p align="center"><sub>MIT · Made by <a href="https://github.com/AGIHunt">AGI Hunt</a></sub></p>
