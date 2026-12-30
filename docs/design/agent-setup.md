# Agent-assisted model setup (2026-10-31)

Setting up models by hand costs users time: which service, which region, where the key page is, which model for which
job. Most Blurt users already run a capable coding agent (Claude Code, Codex, Gemini CLI, Kimi, OpenCode…), and many of
those can drive a browser. This lets that agent set up Blurt's speech, polish, translate and screen-text models with the
user: read the Mac, ask two or three questions, open each provider's key page, take the key the user creates, hand it
to Blurt, choose a model per job and check the result with a test dictation. Manual setup (Settings → Models) is
unchanged.

The pieces:

| | Where |
|---|---|
| CLI the agent runs (JSON in and out) | `skills/blurt/scripts/setup.py` |
| The flow the agent follows | `skills/blurt/reference/setup-models.md` (SKILL.md §9) |
| The app's control endpoint | `BlurtCore/ControlSocket.swift`, `App/AgentSetupServer.swift` |
| Pure rules (requests, grants, `use`, the live list) | `BlurtCore/AgentSetup.swift` (`AgentSetupTests`) |
| UI: Set Up with Agent…, the live list | `Settings/AgentSetupViews.swift`, `CloudServicesPane.swift`, `Onboarding.swift` |
| MCP tools | `mcp_server.py` `setup_*` (they import setup.py) |

## 1. The endpoint and its security

The running app listens on a unix domain socket: `$BLURT_HOME/run/control.sock`. When that path is longer than a socket
address holds (103 bytes; deep test folders), both sides use `/tmp/blurt-<uid>/<first 12 hex of sha256(home)>.sock`
(`AgentSetup.socketPath`, `setup.py socket_path`; `tests/fixtures/agent_setup_socket.jsonl` checks both).

- **Only this user.** `run/` (or the `/tmp` folder) is made 0700 and refused when it is a link, another user's, or
  can't be closed; the socket file is chmod 0600 right after bind. Every accepted connection is checked with
  `getpeereid`: a peer of another uid is closed before a byte is read.
- **Reads vs changes.** `hello` and `status` answer any process of this user. `connect`, `test`, `use`, `download` and
  `verify` need a grant (`AgentSetupGrant`): the user's **Allow**. A request without a live grant makes Blurt ask (an alert naming the agent it finds among
    the requesting process's ancestors — `AgentSetupPeer` against agents.json's `bins`; else "an app on your Mac").
    Allow opens changes for 30 minutes; Don't Allow (or no answer in 3 minutes, when the alert closes itself) answers
    `denied`. Return doesn't press Allow (the user may be typing in the agent's terminal when it comes up); Esc is
    Don't Allow. One question at a
    time; requests waiting behind it get its answer.
- **Keys.** A key is read only from a `connect` request (`key`, or `app_id` + `access_token` for Volcengine Speech; a
  key on any other request is refused). It is checked (`CloudKeyCheck`, `VolcengineSpeech.problem`), sent to the test
  script on stdin, stored by `CloudStore.connect` in the login Keychain, and dropped. It is never logged (the request
  log has the op, the pid, the job and the preset), written to a file or sent back; an error never quotes it.
  `setup.py` takes it only on stdin (a terminal asks without echo), refuses it as an argument without repeating the
  argument, and never prints it.
- **Where a key can go.** `connect` takes only the curated services (Add Service's list: DeepSeek, Alibaba Cloud Model
  Studio, Volcengine Speech where offered). No request names an address: a key only ever goes to its preset's own host.
  `use --custom` takes a model id on an already connected service only — a new address is a Custom Model the user adds
  in Settings.
- **What a same-user process can still do.** Anything of this user can talk to the socket; the grant is a consent step,
  not a sandbox. That is the same trust boundary as the user's Keychain prompt and config.json.

Protocol: one JSON object per line in, one per line out, then the connection closes; at most 64 KB a request
(`too_long`), a line that isn't a JSON object is `bad_request`. Each connection is answered on its own queue.

## 2. Operations (protocol 1)

Every answer has `ok`; a failure has `code` and an English `error` for the agent to put in the user's words.

| op | request | answer |
|---|---|---|
| `hello` | — | `app`, `protocol`, `version`, `pid`, `granted` |
| `status` | — | `mac` {chip, ram_gb, apple_silicon, macos, macos_speech, languages, region, ui_language}; `dictation` {recognizer, in_use, recommended, recommended_local, polish_base, auto, ready, own_language, `choices` [{option, level 3–5, levels {lang: level}, delay_s, cost {kind, cny, usd}, uploads nothing\|text\|voice, to, download_mb, fits, needs, recommended, in_use}], `models` [{id, name, installed, size_mb, fits, recommended}]}; `polish_local`; `downloads` [{id, name, size_mb, running, done_mb}], `download_failed`; `services` [{id, preset, name, region, key, speech, curated}]; `jobs` {polish\|translate\|vision: {choice, route}}; `options` {job: [{option "service:model", name, regions, note (the measured line, in the UI language), measured, connected}]} incl. `speech`; `providers` [{preset, name, pair, speech_only, key_pages {region: url}}]; `progress`; `granted` |
| `connect` | `preset`, `region`?, `key` \| `app_id` + `access_token` | tested first exactly as the Add Service sheet tests (polish_cloud.py check on the service's curated model; Volcengine: transcribe.py check-cloud's clip; Model Studio also its speech clip) → `ok`, `service`, `ms`, `speech`?; then `CloudStore.connect` + the jobs follow (`CloudServiceSheetModel.afterChange`). One service per preset: a new key replaces the old. Codes: `not_curated`, `unknown_preset`, `bad_region`, `no_key`, `bad_key`, `auth`, `network`, `rate_limited`… |
| `test` | `service` (id or preset) | the same check with the key Blurt holds |
| `use` | `job` polish\|translate\|vision\|dictation, `option`, `custom`? | text jobs: `auto`, `local`, a connected service (its curated model), `service:model` (curated → kept as the service alone, as Settings does; else only with `custom`, after `polish_cloud.py check --job` passes — the Custom Model gate). Dictation: `auto` or a `DictationChoice` id, through `DictationChoiceAction.use` (downloads the recogniser when missing: `downloading`). Codes: `not_connected`, `no_option`, `not_curated`, `bad_model`, `needs_key`, `doesnt_fit`, `unknown_job`, `unknown_option` |
| `download` | `model` (an id, or `recommended`) | through the one download manager → `started` [ids], `size_mb`, or `installed` |
| `verify` | `language`? | macOS `say` speaks a fixed sentence (Chinese for zh*, else English) into a 16 kHz wav; `Dictation.transcribe` (the recogniser a take uses, the user's words) and `Dictation.polish` (the take's polish: the cloud model when set, the local one as its fall-back) → `passed` (match ≥ 0.6), `said`, `heard`, `text`, `match`, `recognizer`, `polish` {where, model, fell_back}, `asr_ms`, `polish_ms`, `audio_s`. No microphone, no field, nothing pasted; a streaming recogniser (Volcengine) hears the file, not a live stream |

`setup.py` adds `recommend` (below) and, without the app, `status` from config.json + `transcribe.py dictation-models`
(`"source": "config"`; services with `"key": null`, no levels, no progress). Every other command answers
`app_not_running` with `"fix": "open -a Blurt"` (`sandboxed` when a sandbox blocks the socket: EPERM). `download --wait`
polls `status` until the model is in.

## 3. The plan (`setup.py recommend`)

Inputs: `status`, and the user's answers — `--audio local|cloud` (may the voice leave the Mac), `--text local|cloud`
(may each dictation's text go to a cloud model), `--budget free|paid`, `--languages`. Pure (`setup.plan`, tests in
`tests/test_setup.py`):

1. Dictation's recogniser is this Mac's (`recommended_local`: DictationTier / DictationChoices.recommendedLocal), its
   download first when missing.
2. Text to the cloud (paid): one service for polish, translate and Copy Text from Screen — the one connected already
   (DeepSeek, else Model Studio), else Model Studio when it also recognises speech here, else **DeepSeek** (the
   founder's pick). Each job gets that service's curated model (Model Studio: the region's). Dictation becomes
   `cloud-polish` over the local model (the eval's option A: 2.20 % on the founder's takes, no audio upload, works
   offline).
3. Audio to the cloud (paid): the recommendation only where no local model runs well (Intel, 8 GB) — Qwen3-ASR Flash on
   Model Studio, whose key then covers the text jobs too. Elsewhere it is an `alternative`: Qwen3-ASR Flash, and for
   Chinese speakers Volcengine Seed-ASR 2.0 (mainland accounts; DictationChoices never recommends it).
4. Free: everything on the Mac; nothing to connect.
5. Notes for other languages: English and German have measured levels (`choices[].levels`); Japanese isn't rated (its
   set mixes spellings; macOS Speech was the best local engine on it); others weren't measured.

`steps` lists the commands in order: connect (missing keys), download, use (dictation first), verify.

## 4. In the app

- **Set Up with Agent…** beside *Add Cloud Model…* (Settings → Models → Cloud models) and in the chevron menu of
  onboarding's *Add Key…* split button (cloud polish's row; beside *Add…* on the cloud row without macOS's recogniser),
  on every Mac (v1.0.10). The sheet gives an instruction to copy into any agent on the Mac
  (`AgentSetupInstruction`: the guide and setup.py by absolute path) — Claude Code, Codex, Cursor, WorkBuddy, a
  conversation already open. Blurt detects and launches nothing. That agent has no token, so its first change makes
  Blurt ask Allow. When every curated service is in (the Add row is gone), the button keeps a row of its own ("Set Up
  Models with an Agent"). The line about the key is in the sheet only (the Add row keeps one detail line).
- Until 2026-11 the sheet could also start the agent in Blurt's own terminal (*Open in Terminal*, `sessions.py
  setup-session`, with a session token). That went with the in-app agent sessions.
- **The live list** (`AgentSetupProgress`): under the services in Settings, and under the cloud row in onboarding. A
  heading ("Setting up with Claude Code"; "Agent setup ended" after), Stop (every grant revoked), Done once it's over. One row per thing as the endpoint does it: "Connecting DeepSeek…" →
  "DeepSeek connected" / "DeepSeek: connection failed" (an older key may still be there), "Dictation polish: DeepSeek
  V4.1 Flash", "Dictation: Qwen3-ASR 1.7B + cloud polish", "Downloading Qwen3-ASR 1.7B…" → "… downloaded", "Testing
  dictation…" → "Dictation test passed". A later report about the same thing replaces its row; a new attempt at
  something already over (a second test dictation) moves to the end. Onboarding shows the latest three rows (a
  failed one kept): its page doesn't scroll. A new Allow window after an ended session starts a fresh list.
  The rows above it (services, job pop-ups, onboarding's key line) follow live: `CloudStore.changed`.

## 5. MCP

`mcp_server.py` adds `setup_status`, `setup_recommend`, `setup_connect` (the key as a parameter — MCP has no stdin; it
goes to the app once and is never logged or returned), `setup_test`, `setup_use`, `setup_download`, `setup_verify`.
They import setup.py's functions (one implementation). The skill prefers the CLI with the key on stdin (from wherever
the user keeps it: the clipboard, an environment variable, a file they name), so the key never enters the
conversation.

## 6. Provider pages (checked 2026-10-31)

| Preset | Key page | Checked |
|---|---|---|
| deepseek | https://platform.deepseek.com/api_keys | answers 429 to a script (bot protection); the page exists |
| dashscope (China) | https://bailian.console.aliyun.com/?tab=model#/api-key | 200 |
| dashscope (international) | https://modelstudio.console.alibabacloud.com/?tab=model#/api-key | 200 |
| volcengine-speech | https://console.volcengine.com/speech/app | 302 to sign-in, back to the page after |

`setup.py KEY_PAGES` must equal `CloudPreset.all`'s `keyPage` (a test reads the Swift source).

## 7. Dogfood (2026-10-31)

An isolated test build (`dev.blurt.recorder.layouttest`, scratch BLURT_HOME, keys in memory), screens in zh + en
(`~/blurt-shots-2026-10-31b/agent-setup/`, layoutcheck clean), and real sessions started from the button (the
*Open in Terminal* way, since removed; what it found about each agent's sandbox still holds when the user runs it).

- **Claude Code**: the CLI on the test Mac wasn't logged in; the session sat at "Not logged in · Please run /login".
  setup-session now refuses a logged-out (or too old) agent first, as dispatch does. A logged-in Claude Code run is
  still to do. Its first screen in a new `$BLURT_HOME/setup` is the trust-this-folder question.
- **Codex** (0.165): its seatbelt blocks the socket (EPERM; setup.py said `app_not_running`, now `sandboxed`). With
  Blurt's hooks the session came up as "Workspace (granular)", where Codex may not ask to run a command outside the
  sandbox: the setup stopped at `status`. Started with `-c approval_policy="on-request"` it asks before each setup.py
  command (approve once per command, or the `setup.py` prefix) and ran status → recommend → connect (key piped from a
  file the user named) → use ×4 → verify zh + en → summary, the live list following each step. Stop ended it. A
  permission profile with `network.enabled = true` would let the socket through without approvals but opens all
  network to the session, so it isn't used. Codex also asks to review Blurt's hooks the first time (new paths).
- **verify** reported cloud polish `unavailable`: nothing had started the polish server (a take's key-down does).
  It starts it now and allows the cold load.
- **Keys**: grepped for each key's first and last characters in the tmux panes, the app logs, both Codex
  transcripts and history, the Claude transcript, every file under the scratch BLURT_HOME: not found.
- DeepSeek, Model Studio (China) and Volcengine Speech connected with real keys (one test call each); a wrong key
  answers `auth` and leaves the stored key as it was.

Still not verified: a logged-in Claude Code session end to end, `download` of a real model through the agent (the
recogniser was installed), dark mode of the new surfaces, Gemini CLI / Kimi / OpenCode sandboxes.

## 8. Finding and connecting agents (2026-11-18)

Reports: on Windows, WorkBuddy (国内版) read 未安装 and Connect was hidden; 「获取 WorkBuddy…」 opened the international
site; the Windows app had no SKILL.md to link; an agent's own runs found neither uv nor ffmpeg. What changed:

- **The skill on Windows / Linux** — build.rs stages SKILL.md, scripts/, reference/, assets/ (not models/) into
  `gen/skill` with `.version` = app version + a hash of the files; tauri.conf.json bundles it as `skill/`; skill.rs
  copies it to `$BLURT_HOME/skill` at launch when the stamp differs (copy beside, swap in; the Mac's BundledSkill).
  paths::scripts_dir prefers that copy, so the app and the agents run the same files, and Connect links agents to it,
  never to the install folder. agents.py `SKILL_ROOT` must hold SKILL.md (else `$BLURT_HOME/skill`); install()
  refuses to link a folder without one.
- **Agent-started runs** — `_common.apply_app_env`: `$BLURT_HOME/bin` at the end of PATH (uv, ffmpeg, ffprobe), and
  `$BLURT_HOME/run/env.json` (written by the app at launch: mirrors, a chosen data folder's caches) filled in where
  the variable isn't set. SKILL.md §0 says where uv / ffmpeg are.
- **Codex on Windows** — when the configured commands include `codex` but none resolve on PATH, check
  `%LOCALAPPDATA%/OpenAI/Codex/bin/*/codex.exe` in descending file modification order. Require a valid OpenAI
  Authenticode signature and a Codex CLI version response before use. Detection and background commands resolve
  the path afresh so a desktop update can replace the build directory without a settings change.
- **Found** = the agent's own config folder exists (`home`: the signal that a skill / MCP written there is read) or
  its app is found by an id that doesn't move: macOS bundle ids (Info.plist under /Applications…, then `mdfind`),
  Windows program stems (Uninstall keys incl. WOW6432Node: DisplayIcon / InstallLocation; App Paths; Start Menu
  shortcuts, their .lnk target parsed; Scoop shims; WinGet links), Linux .desktop ids (XDG, Flatpak, Snap). No CLI
  is started for an app agent; the result is kept 10 min (`run/agents-apps.json`, Check Again looks again).
- **Connected** = proof, not config: mcp_server.py notes `clientInfo.name` + time at initialize (and on the new
  `hello` tool) in `run/mcp-clients.json`; agents.json `mcp_clients` maps names to agents; runs the app started
  (an organising run: BLURT_RUN_ID) go in the entry's `app_at`, never over the user's own `at` (else Codex fell back
  from connected to set up after every organising run), and don't count. States: 「已连接 · 15:42 使用过」 › 「已添加，
  未使用」 (its skill folder / MCP file has blurt) › 「未连接」 (found) › 「未安装」; every row not installed offers
  「仍要连接…」, which writes into its `home`. After Connect, an agent's `after` is the sheet's next step 「还差一步：…」.
- **WorkBuddy** is two entries: 「WorkBuddy」 国内版 (`~/.workbuddy`, codebuddy.cn/work) and 「WorkBuddy AI」 国际版
  (`~/.workbuddy-ai`, workbuddy.ai), each with `after`: 连接器 → blurt → 信任, then a new chat.
- **Other Agent…** — `agents.py manual`: the skill folder (Copy / Open / Save as .zip), the `mcpServers` JSON and the
  command + arguments (absolute paths, json.dumps), a prompt the agent follows, Test (a new client in
  mcp-clients.json), Add to List (`agents.py custom` → record.agent_defs).
- **One list for card drags** — agents.json `drop` (composer | terminal) + app ids per OS; record.agent_drop.<id> =
  false switches one off; a program the user adds is a custom agent; v1.0.21's record.agent_apps moves over on the
  next edit (agents.py migrate_agent_apps = card_drop.rs migrate = AgentDropList.migrate).

Verified on this Mac (2026-11-18, apps installed): bundle ids and homes of Cursor (`~/.cursor`), Qoder (`~/.qoder`,
`mcp.json` with `mcpServers`), QoderWork, Trae / Trae CN, Kimi Code, Antigravity, DoubaoWork, WorkBuddy 国内版
(`com.tencent.workbuddy.mac`, `~/.workbuddy`), Windsurf (now Devin.app, same bundle id; `~/.codeium/windsurf`).
From documentation: Kiro (`~/.kiro/settings/mcp.json`, `~/.kiro/skills`), Windsurf's `mcp_config.json`. Marked
`unverified` in agents.json: WorkBuddy AI's app ids, every Windows program stem (from the Mac names), Linux ids,
Antigravity's skill / MCP paths (sources disagree), Windsurf's and Trae CN's skill folders, ZCode. Needs a Windows VM:
the registry / shortcut lookup on a real install of WorkBuddy (both editions) and Cursor, Connect into
`%USERPROFILE%\.workbuddy`, the skill copy at launch from Program Files, card drags into WorkBuddy AI.

## 9. Reporting back from a hand-off (2026-11-21, 1.1.0 dogfood)

The dogfood's Codex run (`codex exec`, approval `never`) did the work, but both `mark_fixed` calls were refused ("MCP
tool call requires approval, but approval policy is never"); the note offered its `items.py` fallback only "without
the MCP", so the item sat at *Handed off* with a banner that said "Copied for your agent". What changed:

- **Connect writes per-tool approval for the reporting tools only** — `[mcp_servers.blurt.tools.<t>] approval_mode =
  "approve"` for `mark_fixed`, `get_item`, `search_items` in `$CODEX_HOME/config.toml` (agents.json `mcp.approve`).
  Nothing that takes a key (`setup_connect`) is in the list; every other tool still asks. Connect's preview lists it
  as its own row ("Allow reports without asking") with the line under Details. Checked against codex-cli 0.165:
  the shape is accepted (`auto | prompt | writes | approve`); a tools table written *before* `[mcp_servers.blurt]`
  exists makes Codex refuse its whole config ("invalid transport"), and `codex mcp add` rewrites the server's table
  and drops the tools tables — so the approvals go in after the add, every Connect checks them again, and the file is
  loaded with `codex mcp get blurt --json` afterwards (put back byte for byte if Codex can't load it).
- **The note** asks for `fixing` at the start and gives the `items.py` commands for "the tool isn't there **or a call
  fails**", with the item's uid filled in (one item) and `--agent <name>`; the pasted instruction says the same in one
  line. A task's `expected` is written as **Done when** (完成标准), after the details; the bundle does the same.
- **Who reports** — `mark_fixed` without `agent` takes the MCP client's `clientInfo.name` mapped through agents.json
  (`codex-mcp-client` → codex); an agent's report never inherits the user's `"human"` from the hand-off, and the
  user's own change after it is the user's, never "Done by Codex". An agent the doc can't name gets no "by …" part.
- **The banner** says which it is: *Handed off to your agent* (Take Back · Mark as Done); after an hour with no word,
  *Handed off 3 hr. ago · no word from your agent yet*; once the agent reports, *Codex is working on it · started 5
  min. ago*. One name for the state everywhere: Handed off / 已交给 Agent.
- **⌘Z** — the hand-off is its own undo step; undoing a state step changes only items still in the state it left
  them in (`items.py state --undo --from-state S`), so an agent's report that came in since is kept (the toast names
  the items left alone).

Verified 2026-11-21: a real `codex exec --sandbox workspace-write` (approval never) on a scratch repo and scratch
`CODEX_HOME`, Connect run by `agents.py install codex --mcp`: both `mark_fixed` calls completed, the item went
handed_off → in_progress (agent codex) → to_verify with Codex's note, `work.agent = "codex"` from clientInfo.
