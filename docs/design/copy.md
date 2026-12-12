# Writing Blurt's copy

Every word a user sees: the Mac app (`*.lproj/*.strings`), the desktop app (`web/apps/desktop/src/locales/*.json`), the phone apps
(`apps/android/**/strings.xml`, `apps/ios`), the README, the site and release notes. English and Chinese are equals. Read this before
writing or changing any of them, and give it to any agent that will.

**One standard with Blurt Keyboard** (the iPhone voice keyboard, founder 2026-12-03). Its copy.md
(`~/workspace/blurt-keyboard/docs/design/copy.md`) copies "The standard" below word for word and keeps a shared terms table.
Change one, change the other. Where one product has already named a thing, the other uses that word.

## The standard

Write like macOS System Settings, the iPhone and Figma, not like an assistant explaining itself. Copy that reads as AI-written fails, however
correct it is. The test: someone who has never used Blurt reads the line once, at normal speed, and knows what to do. If they have to stop, read
it again or work out a word, it fails. (Founder, 2026-11-25: “不要用奇怪的、没人听过的、不常用的、听到了会觉得一愣的需要思考的方式和口吻”.)

How Apple and Figma do it:

- **Say what it does for the person, not how it works.** “改用内置麦克风可避免丢失开头的话。”, not the Bluetooth delay, the fallback order and the
  default device. The order of steps, file formats, what is cached, which engine runs first: leave them out, or put them in the guide.
- **One idea per sentence, one or two sentences per place.** A line under a setting is one sentence. The text behind an ⓘ button is at most two
  sentences: about 60 Chinese characters, or 30 English words. More than that means the setting is too complicated or the options need better
  names: fix the labels first, and cut the text.
- **No text is the best text.** A row whose title says it all has no line and no ⓘ. Never repeat the title, the options or a nearby line.
- **A choice explains itself.** Each option's name says what it does; the ⓘ is not a list of options.
- **Use Apple's sentence shapes.** 若要…，请… · 打开后，… · 关闭后，… · 允许 App 访问… · 前往“系统设置 > …” · 无法…。请… . In English: "To …, …" ·
  "When this is off, …" · "Allow … to …" · "Can't …. Try …". `python3 tools/apple-copy.py <word> …` prints how macOS says it, in both languages,
  from the Mac you are on. Look before inventing a sentence. Read it, don't copy it into the repository.
- **Complete, ordinary sentences.** No clause piled on clause with 顿号 and 分号, no brackets inside brackets, no telegraphic fragments, no dash
  asides. Write 也, 会, 可以 where a person would; drop 的话, 其实, 帮你, 先…再…接着… chains.
- **Nothing about Blurt's character.** It doesn't think, notice, remember, hear, wait for you or help. State the result.

- **Labels** are nouns or short noun phrases: 中转地址, 公共连接服务, 云端润色（可选）. A switch's label names the thing, not what happens
  when it's on.
- **States** use the standard words: 已就绪, 使用中, 已连接, 未设置, 未经测试 (Ready, In Use, Connected, Not set, Not tested).
- **Descriptions** are one short sentence of common words: 系统自带，无需下载。 完成后自动启用。
- **Errors** say the problem, then the action: 无法直连。请在电脑上设置自建中转。
- **Privacy** is a plain fact: 录音不会上传。
- **Quotes** in Chinese are “…”, nested ‘…’, as in Apple's own zh-Hans UI: 在“设置”中轻点“键盘”。 Never 「」 or 『』 (founder,
  2026-12-01). No space between a quote mark and the Chinese next to it: 在“设置”中, not
  在 “设置” 中. English uses “…” too. `tools/copy-check.py` checks every zh-Hans string for both, not only the changed ones.
- **Copy** in Chinese is 拷贝 (拷贝 · 已拷贝 · 全部拷贝), as macOS and iOS say it, on every platform (founder, 2026-12-03).
  复制 stays only where it means something else: Duplicate (复制一份), Windows moving its data folder (正在复制…). Settings
  search keywords list both words, so either finds the setting. `tools/copy-check.py` flags 复制 in added lines.

**Terms:**

- **Use words people already use, one per concept.** No coined terms and no metaphors. A word that works in a chat or a design doc is not a UI
  term: 牵线 explained the go-between in conversation, but in the app it's 公共连接服务. A design doc's working name ("go-between") stays in the
  code and the docs.
- **The app is Blurt in every language** (founder, 2026-12-11). Its old Chinese name, 口喷鸡, is gone: readers found 口喷 vulgar, and one put
  off trying the app because the name made it look careless. One space between Blurt and the Chinese next to it, none before punctuation or a
  quote mark: 打开 Blurt 后重试，在 Blurt“设置”中. Peep, the chick, stays. `tools/copy-check.py` and `tests/test_ui_copy.py` fail on the old
  name; it stays only in records of the past (measurements, release notes, old/new tables). The WeChat group is Blurt 用户群; the account lets people
  in on blurt, and still on the old word, which is not written anywhere.
- **No product name inside status or error text.** 未经测试, not 未经 Blurt 测试.
- **Never:** 这台 Mac (use 本机, or leave it out); counts phrased as 有 5 个 (write 已下载 5 个); fillers (好了, 换上, 认得, 都会, 再加, 随手,
  递给, 就出字); anthropomorphic lines about the system; 一键, 赋能, 丝滑, seamless, supercharge, unleash, magic.
- **Say who or what, never where from the reader's side.** Name the device or the place: “%@ 断开了连接。”, not “%@ 那边断开了连接。”;
  “对方屏幕”, “本机”, not “那边”“这边”“你这边”“那里”. In English, the device is the subject: "%@ ended the connection.", not "Someone
  at %@ ended the connection.". (Founder, 2026-11-21: “那边” reads like chat, not like an app.)
- **Write the Chinese, don't translate the English.** An English sentence carried over word for word reads wrong in Chinese (and the other
  way round). Write each language as its own short sentence, the way System Settings says it in that language.
- **Written negatives, not spoken ones.** 无法连接 %@, 未发送, 未及时回应, 适用于任何网络, not 连不上 %@, 没有发送, 没人及时回应, 都能连 / 也能连;
  此 / 该 for 这个 / 那个 (此链接已过期, 该网络不允许直连); 接通电源时, not 插着电时.
- **Quality:** never state error counts or error rates. Say it as a level, or a positive word (识别更准), or not at all.
- **Global first:** examples lead with globally known apps (Slack, Notion, Claude). Chinese apps can be among them.

## The judge

Whoever writes copy does not decide that it is good. A separate agent that did not write it reads it as a user would
([.claude/agents/copy-judge.md](../../.claude/agents/copy-judge.md)), and the round repeats until it finds nothing serious:

1. The writer changes the strings and gives the judge the list: every changed string, zh and en, with where it appears.
2. The judge reports each problem as **serious** or **minor**, with the words that make a reader stop. It suggests a direction, and does not edit.
3. The writer fixes every serious one, and the minor ones worth it. A finding the writer disagrees with is answered in writing with the reason,
   for the next judge to see.
4. A **new** judge, with no memory of the last round, reads the changed strings again. Stop when a judge finds no serious problem; if three
   rounds don't get there, list what is left for the founder.

Always: before a pull request that adds or rewords user-facing strings. Before a release, the judge reads everything that changed since the last
release (`python3 tools/copy-check.py v<last release>`), and the founder reads the list of changes before it ships.

## Before you send it

1. Run `python3 tools/copy-check.py`. It prints every user-facing string your branch adds or changes, in each language (Mac `.strings` and
   `.stringsdict`, the desktop app's locales, Android `strings.xml`, iOS `.xcstrings`), fails on the banned words above and on 复制, and
   checks every zh-Hans quote mark. `tests/test_ui_copy.py` runs the same banned-word check over every current string, so CI fails on them too.
2. Read every line it prints, in both languages. Cut each one: shorter, more common words, no explaining.
3. Where an older string, or Blurt Keyboard, already said it well, reuse it rather than writing a new one.
   For a new one, see how macOS says it first (`python3 tools/apple-copy.py`).
4. Have the judge read it (above), and repeat until nothing serious is left.
5. A pass over many strings gets an old/new table the founder reads before it merges (as
   [copy-review-2026-12-03-mac.md](copy-review-2026-12-03-mac.md)).
6. Before a release, run `python3 tools/copy-check.py v<last release>` and read the whole list once more: agents write most strings, and a
   reader who sees them all together catches what each change alone didn't.

## Agreed terms

| Concept | 中文 | English |
|---|---|---|
| Blurt's public go-between (remote-go-between.md) | 公共连接服务 | Public connection service |
| The user's own relay | 自建中转 | Own relay |
| Taking the computer from another device (the card's button) | 接管 | Take Over |
| The relay address field | 中转地址 | Relay Address |
| Connection paths | 同一网络 · 直连 · Tailscale · 虚拟局域网 · 自建中转 · 公共连接服务 | Same network · Direct · Tailscale · Virtual network · Own relay · Public connection service |
| One computer driving another (remote-desktop-viewer.md) | 电脑 · 添加电脑 · 打开窗口 · 连接 · 移除 | Computers · Add Computer · Open Window · Connect · Remove |
| A computer's state in that list (sentence case: a state line, not a label) | 已连接 · 可连接 · 离线 · 需要自建中转 · 中转无响应 | Connected · Available · Offline · Needs its own relay · Relay not responding |
| That row's button and tooltip when it needs its own relay | 重试 · 从这个网络无法直接连到 X。请在 X 的 Blurt 中前往“远程控制 > 设置”，填写中转地址。在同一网络下不需要中转。 | Try Again · X can't be reached directly from this network. In Blurt on X, go to Remote Control > Settings and set a relay address. On the same network, no relay is needed. |
| Add Computer's two ways in, and the digits step (the joining side confirms first, then the computer: 2026-11-26) | 同一网络 · 其他网络 · 核对 X 上的数字 · 如果 X 显示相同的数字，请点“配对”。 · 请在 X 上点“允许”。 | On this network · On another network · Check the Digits on X · If X shows these digits, click Pair. · Click Allow on X. |
| The same on a phone's card | 核对 X 上的数字 · 如果 X 显示 123456，请轻点“配对”。 · 等待电脑确认 · 请在 X 上点“允许”。 | Check the Digits on X · If X shows 123456, tap Pair. · Waiting for your computer · Click Allow on X. |
| When the pairing code on screen gives way to a new one (the Mac renews it; the desktop app's expiring code says 还剩 1:40) | 1:40 后更换二维码 | New code in 1:40 |
| The viewer, when the public connection service finds no direct path | 无法直连。请在对方电脑上设置自建中转。 | Can't connect directly. Set up your own relay on the other computer. |
| The viewer's controls | 屏幕 · 按键发往远端 · 跟着远端指针换屏 · 在新窗口中打开 | Display · Keys to Remote · Follow the Pointer · Open in New Window |
| The release hint | 按 ⌃⌘ 交还键盘和鼠标 (Windows/Linux: Ctrl+Alt) | Press ⌃⌘ to release the keyboard and mouse |
| The feature, its main-window page with every paired device, and its Settings tab (Home's row, the sidebar, the menu bar's row); on the Mac one key, `feature.phone` (2026-11-20, was 手机和电脑) | 远程控制 | Remote Control |
| That page's empty lists | 还没有配对的设备 · 还没有添加电脑 | No devices paired yet · No computers added yet |
| 远程控制 → 设置's sections | 本机 · 其他网络 | On this Mac · Other networks |
| A new device asking the host for a yes | 允许 %@ 控制本机？ · %@ 显示相同的数字时才允许。 · 不允许 · 允许 | Allow %@ to control this Mac? · Allow only if %@ shows the same digits. · Don't Allow · Allow |
| Its two groups: what controls this computer · what this computer controls | 能控制本机的设备 · 本机可控制的电脑 | Devices That Can Control This Computer · Computers You Can Control |
| Pairing a new phone or computer on the host | 添加设备… · 拷贝链接 | Add Device… · Copy Link |
| The text form of the pairing code | 配对链接 | Pairing link |
| The viewer's ⋯ menu | ⌘ 当作 Ctrl · 共享剪贴板 | Use ⌘ as Ctrl · Share Clipboard |
| Picture quality (as on the phone) | 画质：自动 · 清晰 · 均衡 · 省流量 | Quality: Auto · Sharp · Balanced · Data Saver |
| The phone's two keyboards | 文字 · 电脑键盘 | Text · Computer |
| Which way the phone's screen is turned | 屏幕方向 · 自动 · 竖屏 · 横屏 | Orientation · Auto · Portrait · Landscape |
| The Android app's updates | 更新 · 检查更新 · 自动检查更新 · 安装 | Updates · Check for Updates · Check Automatically · Install |
| Items not in a project | 未归类 | Unassigned |
| Card tabs | 当前 / 历史 | Current / History |
| A double tap of a key (Fn to send, ⇧, ⌘) | 双击 | double-tap |
| One dictation (the thing in History; "take" stays inside the Dictation Lab) | 听写 | dictation |
| Copying (Apple's word on every platform; Duplicate stays 复制一份) | 拷贝 · 已拷贝 · 全部拷贝 · 拷贝指令给 Agent | Copy · Copied · Copy All · Copy instruction for agent |
| The list of names and terms, and a word going into it (the toast after a fix, History's Save, the Words page; same as Blurt Keyboard). Was *Learned “%@”* / 记住了“%@” until 2026-12-03 | 词库 · 加入词库 · 已把“%@”加入词库 · “%@”已在词库里 · 来自你的改正 | Words · Add to Words · Added “%@” to Words · “%@” is already in Words · From your corrections |
| A feature page's tab with the feature's own settings (Dictation, Cards, Text & Translation, Remote Control; 2026-12-12, was 选项 / Options for a day: the founder looked for 设置, a simulated beginner couldn't tell the two words apart) | 设置 | Settings |
| Where a feature's setting is, in a sentence (2026-12-11): the page, then the tab | 听写 > 设置 · 卡片 > 设置 | Dictation > Settings · Cards > Settings |
| The way from Settings → General to a feature's settings, beside its switch (2026-12-12) | 设置… | Settings… |
| How long a history is kept, over the history (Dictation, Cards, Text & Translation; 2026-12-12) | 保留 30 天 · 永久保留 · 不保存 | Keep for 30 days · Keep forever · Not saved |
| Dictation > Settings' first sections (2026-12-12) | 按键 · 声音 · 风格 | Keys · Sound · Style |
| The style in general, per kind of app, and per app (2026-12-12; was 风格, 按 App 类型, 各 App 的风格) | 默认风格 · 按 App 类型 · 单个 App | Default style · By kind of app · By app |
| A feature page's first tab, beside Settings | 听写、取字与翻译：历史 · 卡片：全部 · 远程控制：设备 | Dictation, Text & Translation: History · Cards: All · Remote Control: Devices |
| Home's line for features that are off, and the way to their switches | 已关闭：录屏与事项 · 管理… | Off: Recording & Items · Manage… |
| How long dictations are kept, on the line over the history (a menu, Clear History… last in it) | 保留 30 天 · 清空历史… | Keep for 30 days · Clear History… |
| Settings' page for recordings and the projects items are filed in | 录屏与项目 | Recording & Projects |
| Text typed when its name is said in a dictation, and one of them | 常用信息 · 名称 · 内容 | Saved info · Name · Text |
| The dictation styles (Auto is the default: laid out by what was said) | 自动 · 轻度润色 · 结构化 · 原话 | Auto · Light · Structured · Verbatim |

Add to this table whenever a new concept reaches the UI.
