"""The topic pages of blurt.work: one question people search for, answered on one page (dictation/, agents/, copy-text/, remote/,
compare/, and the same under en/). build.py writes them. Every fact here is in docs/positioning/facts.md or docs/faq.md; the ones about
other apps come from each maker's own page, with the link beside them. Change both languages.

A section is (heading, kind, body): steps and list take lines, table takes (head, rows), qa takes (question, answer) pairs, text takes paragraphs.
"""


def topics(t, GH, IOS, APK):
    faq = f"{GH}/blob/main/docs/{t('faq.zh-CN.md', 'faq.md')}"
    use, asks = t("怎么用", "How it works"), t("常见问题", "Questions")
    free = t("不需要。Blurt 免费，使用 MIT 许可证。如果你添加了云端模型，费用由该服务商收取。", "No. Blurt is free, under the MIT license. If you add a cloud model, its provider charges you for it.")
    return [
        dict(slug="dictation", tone="mint", key="fn", icon="waveform", name=t("语音输入", "Dictation"),
             title=t("开源语音输入法，适用于 Mac、Windows 和 Linux", "Open-source dictation for Claude Code, Cursor and any app"),
             desc=t("Blurt 是免费、开源的语音输入 App，适用于 Mac、Windows 和 Linux。在任意 App 中说话，文字就会输入到光标处。默认在本机识别，无需账号，不限字数。", "Blurt is a free, open-source dictation app for Mac, Windows and Linux. It types what you say into any app, and recognizes speech on your computer by default. No account."),
             h1=("开源、免费的<br>语音输入法", "Free, <span class=nw>open-source</span><br>dictation"),
             lede=t("Blurt 是免费、开源的语音输入 App，适用于 Mac、Windows 和 Linux。<span class=keep>在 Mac 上按一下 fn，或在 Windows 上按一下右 Alt</span>，开始说话，再按一下，文字就会输入到光标处。语音默认在本机识别，无需账号，不限字数。",
                    "Blurt is a free, open-source dictation app for Mac, Windows and Linux. Tap <span class=keep>fn on a Mac, or Right Alt on Windows</span>, talk, then tap again, and your words are typed at the cursor. Speech is recognized on your computer by default. There is no account and no word limit."),
             body=[
                 (use, "steps", [
                     t("下载并打开 Blurt，按提示允许使用麦克风。在 Mac 上还需要允许辅助功能。", "Download and open Blurt, then allow the microphone. On a Mac, allow Accessibility too."),
                     t("把光标放在要输入文字的位置，按一下听写键，开始说话。<span class=keep>听写键在 Mac 上是 fn，在 Windows 上是右 Alt。</span>", "Put the cursor where you want the text, tap the dictation key and talk. <span class=keep>The key is fn on a Mac and Right Alt on Windows.</span>"),
                     t("再按一下，文字就会输入。双击会同时发送。", "Tap it again and the text is typed. Double-tap it to send the text too.")]),
                 (t("用于 Claude Code、Codex 和 Cursor", "With Claude Code, Codex and Cursor"), "list", [
                     t("在终端和代码编辑器中，文字保持为一行，Claude Code 不会把它折叠成“[Pasted N lines]”。", "In terminals and code editors the text stays on one line, so Claude Code doesn’t fold it into “[Pasted N lines]”."),
                     t("把项目名、人名和术语加入词库，这些词会识别得更准。", "Add project names, people and terms to Words, and they are recognized more reliably."),
                     t("说话时双击 ⇧，会把说的几件事排成清单。", "Double-tap ⇧ while you talk to turn several points into a list."),
                     t("说话时双击 ⌘，会输入翻译后的文字。", "Double-tap ⌘ while you talk to type a translation instead.")]),
                 (t("更多功能", "More features"), "list", [
                     t("<span class=keep>按 ⌥E（Windows 和 Linux 上为 Alt+Shift+E）</span>，说出要改的地方，比如“改成周三”，文字就会改好。需要云端模型。", "Press <span class=keep>⌥⇧E (Alt+Shift+E on Windows and Linux)</span> and say what to change, such as “make it Wednesday”. This needs a cloud model."),
                     t("先选中文字，再按快捷键，只会修改选中的部分。在终端中只能修改刚听写的文字。", "Select text first to change only that part. In a terminal, you can change only what you just dictated."),
                     t("把邮箱、地址等存为常用信息。听写时说出名称，就会输入完整内容。常用信息保存在你的电脑上。", "Save an email address or street address in Saved info. Say its name while you dictate, and the full text is typed. Saved info is stored on your computer."),
                     t("打开“只识别我的声音”，旁边的人说的话就不会被输入。", "Turn on “Only my voice”, and what people nearby say isn’t typed.")]),
                 (t("各系统的要求", "What each system needs"), "table", (
                     ["", "Mac", "Windows", "Linux"],
                     [[t("系统", "System"), t("macOS 13 及以上", "macOS 13 or later"), t("Windows 10（1903 及以上）和 11，x64", "Windows 10 (1903 or later) and 11, x64"), t("Ubuntu 24.04、Debian 13 及以上，x64", "Ubuntu 24.04, Debian 13 or later, x64")],
                      [t("听写键", "Dictation key"), "fn", t("右 Alt", "Right Alt"), t("首次使用时选择", "You pick it the first time")],
                      [t("语音识别", "Speech recognition"), t("在本机运行，模型为 1 到 2.5 GB，需要 Apple 芯片。在 macOS 26 上也可以使用系统自带的语音识别，包括 Intel 芯片的 Mac。", "Runs on the Mac with a model of 1 to 2.5 GB. Needs Apple silicon. On macOS 26, any Mac can also use the system’s own speech recognition."),
                       t("在本机 CPU 上运行，模型约 1 GB", "Runs on the CPU with a model of about 1 GB"), t("在本机 CPU 上运行，模型约 1 GB", "Runs on the CPU with a model of about 1 GB")],
                      [t("去掉语气词、排成清单和翻译", "Filler-word removal, lists and translation"), t("Apple 芯片、16 GB 及以上内存的 Mac 可以在本机运行，其他 Mac 需要云端模型", "Runs on Macs with Apple silicon and 16 GB of memory or more. Other Macs need a cloud model"), t("需要云端模型", "Needs a cloud model"), t("需要云端模型", "Needs a cloud model")]])),
                 (t("说完后要等多久", "How long you wait after talking"), "table", (
                     [t("说话时长", "You talk for"), t("文字输入前的等待时间", "Wait before the text is typed")],
                     [[t("3 秒", "3 s"), t("0.29 秒", "0.29 s")], [t("30 秒", "30 s"), t("0.52 到 0.54 秒", "0.52 to 0.54 s")], [t("60 秒", "60 s"), t("0.39 秒", "0.39 s")]],
                     t("在一台 Apple M5 Max（128 GB 内存）上用合成语音测试，取三次的中位数。在一台 8 核 AMD Zen 4 的 Windows 电脑上，等待时间为 0.4 到 1.1 秒。较旧的处理器更慢。", "Measured on one Apple M5 Max with 128 GB of memory and synthetic speech, median of three runs. On one Windows computer with an 8-core AMD Zen 4 CPU, the wait was 0.4 to 1.1 s. Older processors are slower."))),
                 (asks, "qa", [
                     (t("可以在 Claude Code 中听写吗？", "Can I dictate into Claude Code?"), t("可以。把光标放在 Claude Code 的输入框中，按一下听写键，开始说话。说完后双击听写键，文字会输入并发送。", "Yes. Put the cursor in Claude Code, tap the dictation key and talk. When you finish, double-tap the key to type the text and send it.")),
                     (t("没有网络时可以用吗？", "Does it work offline?"), t("可以。下载语音模型后，识别在本机进行。云端模型需要网络。", "Yes. Once a speech model is downloaded, recognition runs on your computer. Cloud models need the internet.")),
                     (t("录音会上传吗？", "Is my voice uploaded?"), t("默认不会。听写历史保存在你的电脑上，保留 30 天，时长可以更改。录音只在两种情况下发送：你添加了云端语音模型，或在“发送反馈”中选中了某条听写。使用云端模型去掉语气词或翻译时，会发送文字。", "Not by default. Dictation history stays on your computer for 30 days, and you can change how long. Audio is sent in two cases: you added a cloud speech model, or you selected a dictation in Send Feedback. If you use a cloud model to remove filler words or translate, the text is sent to it.")),
                     (t("支持哪些语言？", "Which languages does it support?"), t("测试过中文、英文和中英混说。语音模型共支持约 30 种语言，其他语言的准确度未测。", "Chinese, English and a mix of the two were tested. The speech models support about 30 languages; accuracy in the others hasn’t been measured.")),
                     (t("需要付费吗？", "Do I have to pay?"), free),
                     (t("可以替代 Typeless 或 Wispr Flow 吗？", "Can it replace Typeless or Wispr Flow?"), t("在电脑上听写时可以。Blurt 免费、开源，语音默认在本机识别。如果要在手机上输入文字，Typeless 和 Wispr Flow 有手机 App，Blurt 的手机 App 只用来控制电脑。", "For dictation on a computer, yes. Blurt is free and open source, and recognizes speech on your computer by default. To dictate on a phone, use Typeless or Wispr Flow: both have phone apps, while Blurt’s phone app only controls a computer."))]),
             ]),
        dict(slug="agents", tone="coral", key="R", icon="record-fill", name=t("截图和录屏", "Screenshots and recordings"),
             title=t("给 Claude Code、Codex 和 Cursor 发截图和录屏", "Send screenshots and recordings to Claude Code, Codex and Cursor"),
             desc=t("用 Blurt 框选屏幕，说出哪里不对，再把截图和说明一起拖给 Claude Code、Codex 或 Cursor。录屏会由你的 Agent 整理成事项。免费开源，适用于 Mac、Windows 和 Linux。", "With Blurt, drag over the screen, say what’s wrong, and drop the picture with its note into Claude Code, Codex or Cursor. Free and open source, for Mac, Windows and Linux."),
             h1=("把截图和录屏<br>交给 Agent", "Show your agent<br>what’s wrong"),
             lede=t("Blurt 是免费、开源的 App，适用于 Mac、Windows 和 Linux。框选屏幕，说出哪里不对，再把截图和说明一起拖给 Claude Code、Codex、Cursor 或 ChatGPT。也可以边录屏边说，你的 Agent 会把录屏整理成一条条事项。",
                    "Blurt is a free, open-source app for Mac, Windows and Linux. Drag over part of the screen, say what’s wrong, and drop the picture with its note into Claude Code, Codex, Cursor or ChatGPT. Or record your screen while you talk, and your agent turns the recording into separate items."),
             body=[
                 (t("截图并附上说明", "A screenshot with a note"), "steps", [
                     t("下载并打开 Blurt。", "Download and open Blurt."),
                     t("<span class=keep>按 ⌥A（Windows 和 Linux 上为 Alt+Shift+A）</span>，框选屏幕上的一块区域。", "Press <span class=keep>⌥A (Alt+Shift+A on Windows and Linux)</span> and drag over part of the screen."),
                     t("说出或输入说明，也可以在图上圈出位置。", "Say or type a note. You can also draw on the picture."),
                     t("按 ⏎ 保存。截图和说明会变成屏幕顶部的一张卡片，把它拖进聊天窗口。", "Press ⏎ to save. The picture and note become a card at the top of the screen. Drag it into the chat.")]),
                 (t("把录屏整理成事项", "A recording turned into items"), "steps", [
                     t("<span class=keep>按 ⌥R（Windows 和 Linux 上为 Alt+Shift+R）</span>开始录屏，边操作边说。完成后再按一次。", "Press <span class=keep>⌥R (Alt+Shift+R on Windows and Linux)</span> and talk while you use your product. Press it again when you finish."),
                     t("你的 Agent 会列出问题、想法和待办，每条都有截图。问题还会附上复现步骤和可能相关的代码。", "Your agent lists issues, ideas and to-dos, each with a screenshot. Issues also get the steps to reproduce and the code most likely involved."),
                     t("在 Blurt 中逐条审核，按 A 保留，按 X 丢弃。", "Review them in Blurt. Press A to keep an item and X to discard it."),
                     t("选中事项，<span class=keep>按 ⌘↩（Windows 和 Linux 上为 Ctrl+Enter）</span>拷贝成一条指令，再粘贴给你的 Agent。", "Select items, press <span class=keep>⌘↩ (Ctrl+Enter on Windows and Linux)</span> to copy them as one instruction, and paste it into your agent.")]),
                 (t("拖到不同 App 中的效果", "What each app gets when you drop a card"), "table", (
                     [t("App", "App"), t("得到的内容", "It gets")],
                     [[t("Claude、ChatGPT、Slack、Notion", "Claude, ChatGPT, Slack, Notion"), t("图片作为附件，说明填入同一个输入框", "The picture as an attachment, and the note in the same message box")],
                      [t("Claude Code、Codex 和 Cursor", "Claude Code, Codex and Cursor"), t("一行文字：图片的文件路径，后面是说明。Agent 会从路径打开图片", "One line: the picture’s file path, then the note. The agent opens the picture from the path")],
                      ["VS Code", t("图片。说明已拷贝，可以直接粘贴", "The picture. The note is copied, ready to paste")]])),
                 (asks, "qa", [
                     (t("怎样把截图发给 Claude Code？", "How do I send a screenshot to Claude Code?"), t("用 Blurt 截图，再把卡片拖到运行 Claude Code 的终端窗口。Claude Code 会收到图片的文件路径和你的说明。", "Take it with Blurt, then drag the card into the terminal window where Claude Code is running. Claude Code gets the picture’s file path, followed by your note.")),
                     (t("录屏会上传吗？", "Is the recording uploaded?"), t("视频不会上传。语音在本机转成文字，文字稿和几张截图会发给负责整理的 Agent。", "The video isn’t. Speech is turned into text on your computer, and the transcript and a few screenshots go to the agent that organizes them.")),
                     (t("整理录屏要花多少钱？", "What does organizing a recording cost?"), t("按 API 价格计算，每段约 2 到 3 美元，数字来自三段 7 到 20 分钟的录屏。用的是你自己的 Agent，Blurt 不收费。", "About $2 to $3 each at API prices, from three recordings of 7 to 20 minutes. Your own agent does the work, and Blurt itself is free.")),
                     (t("多久能整理好？", "How long does it take?"), t("约一分钟后就可以开始审核。一段 5 分钟的录屏整理出 12 条事项，用了 51 秒。", "You can start reviewing after about a minute. A 5-minute recording became 12 items in 51 seconds.")),
                     (t("支持哪些 Agent？", "Which agents work with Blurt?"), t("Claude Code、Codex、Cursor、Gemini CLI、Kimi Code、OpenCode、WorkBuddy 等。截图和语音备注可以拖到任意聊天窗口。", "Claude Code, Codex, Cursor, Gemini CLI, Kimi Code, OpenCode, WorkBuddy and others. Screenshots and voice notes can be dropped into any chat.")),
                     (t("Agent 改完后，事项会自动完成吗？", "Does an item close itself when the agent is done?"), t("不会。事项会变为“待验证”，由你确认后标记为完成。", "No. Its status becomes “To verify”, and you mark it done after checking.")),
                     (t("没有代码的同事可以用吗？", "Can teammates who don’t have the source code use it?"), t("可以。同事录屏后把视频发给你，你的 Agent 会结合代码整理。", "Yes. They record and send you the video, and your agent organizes it using your code."))]),
             ]),
        dict(slug="copy-text", tone="white", key="C", icon="text-viewfinder", name=t("截图取字和翻译", "Copy and translate text"),
             title=t("截图取字和截图翻译（OCR），免费开源", "Copy and translate text from your screen (OCR)"),
             desc=t("用 Blurt 框选图片、视频或网页上的文字，松开即已拷贝，也可以直接翻译。适用于 Mac、Windows 和 Linux，免费开源。", "With Blurt, drag over text in a picture, a video or a page to copy or translate it. Free and open source, for Mac, Windows and Linux."),
             h1=("拷贝无法<br>选中的文字", "Copy text you<br>can’t select"),
             lede=t("Blurt 是免费、开源的 App，适用于 Mac、Windows 和 Linux。<span class=keep>按 ⌥C（Windows 和 Linux 上为 Alt+Shift+C）</span>，框选图片、视频、共享屏幕或网页上的文字，松开后文字就已拷贝。也可以直接翻译框选的文字。",
                    "Blurt is a free, open-source app for Mac, Windows and Linux. Press <span class=keep>⌥C (Alt+Shift+C on Windows and Linux)</span> and drag over text in a picture, a video, a shared screen or a page that won’t let you select it. Let go, and it’s copied. Blurt can translate it too."),
             body=[
                 (use, "steps", [
                     t("下载并打开 Blurt。", "Download and open Blurt."),
                     t("按 ⌥C 拷贝文字，或按 ⌥T 翻译。", "Press ⌥C to copy text, or ⌥T to translate it."),
                     t("框选屏幕上的文字，然后松开。", "Drag over the text on the screen, then let go."),
                     t("粘贴到任意位置。如果光标在输入框中，文字会直接输入。", "Paste it anywhere. If the cursor is in a text field, the text is typed there too.")]),
                 (t("拷贝后的格式", "What the copied text looks like"), "table", (
                     [t("屏幕上", "On the screen"), t("拷贝后", "Copied")],
                     [[t("自动换行的句子", "Sentences wrapped over several lines"), t("接成一段", "Joined into one paragraph")],
                      [t("列表", "Lists"), t("保留每一项", "Every item kept")],
                      [t("表格", "Tables"), t("用制表符分隔，可以粘贴到 Excel 和 Numbers", "Separated by tabs, ready for Excel or Numbers")],
                      [t("代码", "Code"), t("保留缩进", "Indentation kept")]])),
                 (t("各系统的快捷键", "Shortcuts on each system"), "table", (
                     ["", "Mac", t("Windows 和 Linux", "Windows and Linux")],
                     [[t("截图取字", "Copy text"), "⌥C", "Alt+Shift+C"], [t("截图翻译", "Translate text"), "⌥T", "Alt+Shift+T"]])),
                 (asks, "qa", [
                     (t("图片会上传吗？", "Is the picture uploaded?"), t("默认不会，文字在本机识别。如果打开“精确识别”并使用云端模型，框选的区域会发给该模型。使用云端模型翻译时，只发送文字。", "Not by default: the text is read on your computer. If you turn on More accurate recognition with a cloud model, the area you selected is sent to that model. Translating with a cloud model sends only the text.")),
                     (t("需要下载模型吗？", "Do I need to download a model?"), t("在 Mac 上拷贝文字不需要。Windows 和 Linux 首次使用时会下载约 120 到 150 MB。", "Copying text on a Mac needs no download. Windows and Linux download about 120 to 150 MB the first time.")),
                     (t("会翻译成什么语言？", "Which language does it translate into?"), t("你的语言。如果原文就是你的语言，会翻译成英文。", "Yours. If your language is English, choose another one in Text & Translation > Settings to translate English text.")),
                     (t("翻译需要什么？", "What does translating need?"), t("Apple 芯片、16 GB 及以上内存的 Mac 可以在本机翻译，需要下载 3.4 GB 的模型。其他电脑需要云端模型和你的 API Key。", "A Mac with Apple silicon and 16 GB of memory or more can translate on its own, with a 3.4 GB model. Other computers need a cloud model and your API key.")),
                     (t("需要付费吗？", "Do I have to pay?"), free)]),
             ]),
        dict(slug="remote", tone="sky", key="", icon="phone", name=t("远程控制", "Remote Control"),
             title=t("用手机控制电脑：iPhone 和安卓控制 Mac、Windows、Linux", "Control your Mac, Windows or Linux computer from your phone"),
             desc=t("在 iPhone、iPad 或安卓手机上查看和操作 Mac、Windows、Linux 电脑，也可以当触控板、键盘和麦克风用。免费开源，端到端加密。", "See and control a Mac, Windows or Linux computer from an iPhone, iPad or Android phone, or use the phone as a trackpad, keyboard and mic. Free, open source, end-to-end encrypted."),
             h1=("用手机<br>控制电脑", "Control your<br>computer from<br>your phone"),
             lede=t("安装 Blurt 后，可以用 iPhone、iPad 或安卓手机控制 Mac、Windows 和 Linux 电脑。手机上直接显示电脑屏幕，点哪里就操作哪里。也可以关掉画面，把手机当触控板、键盘和麦克风用。Blurt 免费、开源，连接经过端到端加密。",
                    "With Blurt you can control a Mac, Windows or Linux computer from an iPhone, iPad or Android phone. See the computer’s screen and tap where you want to click. Or turn the picture off and use the phone as a trackpad, keyboard and microphone. Blurt is free and open source, and connections are end-to-end encrypted."),
             body=[
                 (t("连接手机和电脑", "Connect a phone"), "steps", [
                     t(f'在电脑上安装 Blurt。iPhone 和 iPad 从 App Store 下载 <a href="{IOS}">Blurt Remote</a>（未在中国大陆上架），安卓手机下载<a href="{APK}">安装包</a>。', f'Install Blurt on the computer. On an iPhone or iPad, get <a href="{IOS}">Blurt Remote</a> from the App Store (not available in mainland China). On Android, <a href="{APK}">download the app</a>.'),
                     t("在电脑上打开“远程控制 > 添加设备…”，用手机扫描二维码。", "On the computer, open Remote Control > Add Device… and scan the QR code with the phone."),
                     t("手机和电脑显示的数字相同时，先在手机上点“配对”，再在电脑上点“允许”。", "If both show the same digits, tap Pair on the phone, then click Allow on the computer.")]),
                 (t("可以做什么", "What you can do"), "list", [
                     t("Agent 等你确认时，在手机上点“允许”，不必回到桌前。", "Tap Allow on the phone when your agent needs an OK, without going back to your desk."),
                     t("按住“说话”键，用手机的麦克风在电脑上听写。", "Hold Talk to dictate on the computer with the phone’s microphone."),
                     t("在手机和电脑之间传送文字、图片和文件。", "Send text, images and files both ways."),
                     t("Mac 锁屏时，在手机上输入密码解锁。", "Unlock a locked Mac by typing its password on the phone."),
                     t("用一台电脑控制另一台电脑。", "Control one computer from another.")]),
                 (t("连接方式", "How it connects"), "table", (
                     [t("网络", "Network"), t("连接", "Connection")],
                     [[t("同一网络", "Same network"), t("直接连接", "Direct")],
                      [t("不同网络", "Different networks"), t("优先直接连接。无法直连时，使用 Blurt 在香港的免费共享中转，画质较低。中转繁忙时没有画面，指针和按键仍可使用。", "Direct if possible. Otherwise Blurt’s free shared relay in Hong Kong, at lower picture quality. When the relay is busy, only the pointer and keys work.")],
                      [t("不同网络，使用自建中转", "Different networks, with your own relay"), t("比共享中转更快、更稳定，可以部署在 Cloudflare 或自己的服务器上", "Faster and steadier than the shared relay. It runs on Cloudflare or your own server")]])),
                 (t("支持的设备", "What it works with"), "table", (
                     [t("设备", "Device"), t("版本", "Version")],
                     [[t("iPhone 和 iPad", "iPhone and iPad"), t("iOS 17 及以上", "iOS 17 or later")], [t("安卓手机和平板", "Android phones and tablets"), t("Android 8 及以上", "Android 8 or later")],
                      ["Mac", t("macOS 13 及以上", "macOS 13 or later")], ["Windows", t("Windows 10（1903 及以上）和 11，x64", "Windows 10 (1903 or later) and 11, x64")], ["Linux", t("Ubuntu 24.04、Debian 13 及以上，x64", "Ubuntu 24.04, Debian 13 or later, x64")]])),
                 (asks, "qa", [
                     (t("手机和电脑必须在同一个 Wi-Fi 下吗？", "Do the phone and computer need the same Wi-Fi?"), t("不需要。不在同一网络也可以连接。", "No. They can connect across networks.")),
                     (t("中转服务器能看到屏幕内容吗？", "Can the relay see my screen?"), t("不能，内容经过端到端加密。中转只能看到两台设备的 IP 地址、连接时间和数据量。", "No, everything is end-to-end encrypted. A relay sees only both devices’ IP addresses, when they connect and how much data passes.")),
                     (t("电脑会进入睡眠吗？", "Will the computer go to sleep?"), t("不会。添加设备后，Blurt 会让电脑保持唤醒。笔记本电脑需要接通电源并打开盖子。", "No. Once you’ve added a device, Blurt keeps the computer awake. A laptop must be plugged in, with the lid open.")),
                     (t("在中国大陆怎样安装 iPhone 版？", "Is the iPhone app available everywhere?"), t("使用其他地区的 Apple 账户下载。中国大陆的 App Store 未上架。", "It’s on the App Store, except in mainland China.")),
                     (t("需要付费吗？", "Do I have to pay?"), t("不需要。App 和共享中转都免费。", "No. The apps and the shared relay are free."))]),
             ]),
        # Other apps: each maker's own pages, read 2026-12-24 (docs/positioning/facts.md 2.5). A dash means the maker's pages don't mention it.
        dict(slug="compare", tone="ink", key="", icon="list", name=t("对比", "Compare"),
             title=t("Blurt 与 Typeless、Wispr Flow、Superwhisper 等听写 App 对比", "Blurt compared with Wispr Flow, Typeless, Superwhisper and others"),
             desc=t("Blurt、Typeless、Wispr Flow、Superwhisper、Aqua Voice，以及开源的 Handy、VoiceInk、OpenWhispr：语音在哪里识别、支持的平台、价格和功能。核对于 2026 年 12 月 24 日。", "Blurt, Typeless, Wispr Flow, Superwhisper and Aqua Voice, plus the open-source Handy, VoiceInk and OpenWhispr: where speech is recognized, platforms, prices and features. Checked December 24, 2026."),
             h1=("与其他<br>听写 App 对比", "How Blurt<br>compares"),
             lede=t("Blurt 免费、开源，语音默认在本机识别，还可以把截图和录屏交给 Agent，用手机控制电脑。Typeless、Wispr Flow 和 Aqua Voice 在云端识别，免费版有字数限制。它们可以在手机上听写，Blurt 不可以。",
                    "Blurt is free and open source, recognizes speech on your computer by default, hands screenshots and recordings to your agents, and lets a phone control the computer. Typeless, Wispr Flow and Aqua Voice recognize speech in the cloud and limit free use. They can also dictate on a phone, which Blurt can’t."),
             body=[
                 (t("与商业 App 对比", "Commercial apps"), "table", (
                     ["", "Blurt", "Typeless", "Wispr Flow", "Superwhisper", "Aqua Voice"],
                     [[t("语音识别", "Speech recognition"), t("本机或云端", "Local or cloud"), t("云端", "Cloud"), t("云端", "Cloud"), t("本机或云端", "Local or cloud"), t("云端", "Cloud")],
                      [t("电脑", "Computers"), t("Mac、Windows、Linux", "Mac, Windows, Linux"), t("Mac、Windows、Linux", "Mac, Windows, Linux"), t("Mac、Windows、Linux", "Mac, Windows, Linux"), t("Mac、Windows、Linux", "Mac, Windows, Linux"), t("Mac、Windows，Linux 仅有命令行工具", "Mac, Windows, Linux (command line only)")],
                      [t("在手机上听写", "Dictation on a phone"), t("仅用作电脑的麦克风", "Only as the computer’s mic"), "✓", "✓", "✓", "✓"],
                      [t("免费版", "Free version"), t("全部功能，不限字数", "Everything, no word limit"), t("每周限额", "Weekly limit"), t("在 Mac 和 Windows 上每周约 2,000 词", "About 2,000 words a week on Mac and Windows"), t("本机 Whisper 模型不限量", "Unlimited with local Whisper models"), t("共 2,000 词", "2,000 words in total")],
                      [t("付费版（每月）", "Paid version, per month"), t("无", "None"), t("12 美元，按年付费", "$12, billed yearly"), t("12 美元，按年付费", "$12, billed yearly"), t("8.49 美元，按年付费约 7 美元", "$8.49, or about $7 billed yearly"), t("10 美元，按年付费", "$10, billed yearly")],
                      [t("说话时翻译", "Translates as you talk"), "✓", "✓", "–", t("✓ 译成英文（Pro）", "✓ Into English (Pro)"), "–"],
                      [t("截图并附说明", "Screenshot with a note"), "✓", "–", "–", t("✓ Mac", "✓ Mac"), "✓"],
                      [t("录屏整理成事项", "Turns screen recordings into issues and to-dos"), "✓", "–", "–", "–", "–"],
                      [t("用手机控制电脑", "Phone controls the computer"), "✓", "–", "–", "–", "–"],
                      [t("开源", "Open source"), "✓ MIT", "–", "–", "–", "–"]],
                     t("核对于 2026 年 12 月 24 日。“–”表示其官网未提及。", "Checked December 24, 2026. A dash means the maker’s website doesn’t mention it."))),
                 (t("与开源 App 对比", "Open-source apps"), "table", (
                     ["", "Blurt", "Handy", "VoiceInk", "OpenWhispr"],
                     [[t("语音识别", "Speech recognition"), t("本机或云端", "Local or cloud"), t("本机", "Local"), t("本机或云端", "Local or cloud"), t("本机或云端", "Local or cloud")],
                      [t("电脑", "Computers"), t("Mac、Windows、Linux", "Mac, Windows, Linux"), t("Mac、Windows、Linux", "Mac, Windows, Linux"), "Mac", t("Mac、Windows、Linux", "Mac, Windows, Linux")],
                      [t("在手机上听写", "Dictation on a phone"), t("仅用作电脑的麦克风", "Only as the computer’s mic"), "–", t("iPhone、iPad", "iPhone, iPad"), t("iPhone、安卓", "iPhone, Android")],
                      [t("价格", "Price"), t("免费", "Free"), t("免费", "Free"), t("25 美元起，一次性购买，自行编译免费", "From $25 once, or free if you build it"), t("本机识别免费，Pro 每月 8 美元", "Free with local recognition, Pro $8/mo")],
                      [t("许可证", "License"), "MIT", "MIT", "GPL-3.0", t("MIT（桌面 App）", "MIT (desktop app)")],
                      [t("说话时翻译", "Translates as you talk"), "✓", t("✓ 部分模型，译成英文", "✓ Some models, into English"), t("✓ 用自定义提示词", "✓ With a custom prompt"), "✓"],
                      [t("截图并附说明", "Screenshot with a note"), "✓", "–", "–", "–"],
                      [t("录屏整理成事项", "Turns screen recordings into issues and to-dos"), "✓", "–", "–", "–"],
                      [t("用手机控制电脑", "Phone controls the computer"), "✓", "–", "–", "–"]],
                     t("核对于 2026 年 12 月 24 日。“–”表示其官网未提及。", "Checked December 24, 2026. A dash means the maker’s website doesn’t mention it."))),
                 (t("说完后要等多久", "How long you wait after talking"), "table", (
                     [t("App", "App"), t("等待时间", "Wait"), t("数据来源", "Source")],
                     [["Blurt", t("0.29 到 0.54 秒", "0.29 to 0.54 s"), t("Blurt，Apple M5 Max，合成语音", "Blurt, on an Apple M5 Max with synthetic speech")],
                      ["Aqua Voice", t("约 0.45 秒", "About 0.45 s"), t('<a href="https://aquavoice.com/blog/wispr-flow-alternatives">Aqua Voice</a>', '<a href="https://aquavoice.com/blog/wispr-flow-alternatives">Aqua Voice</a>')],
                      ["Wispr Flow", t("约 1.5 秒", "About 1.5 s"), t('<a href="https://voicedash.ai/wispr-flow-vs-typeless/">VoiceDash</a>，也开发听写 App', '<a href="https://voicedash.ai/wispr-flow-vs-typeless/">VoiceDash</a>, which makes a dictation app too')],
                      ["Typeless", t("约 3.0 秒", "About 3.0 s"), t('<a href="https://voicedash.ai/wispr-flow-vs-typeless/">VoiceDash</a>，也开发听写 App', '<a href="https://voicedash.ai/wispr-flow-vs-typeless/">VoiceDash</a>, which makes a dictation app too')]],
                     t("测试的电脑和方法各不相同，仅供参考。", "The computers and methods differ, so treat these as a rough guide."))),
                 (t("怎么选", "Which one to choose"), "list", [
                     t("经常使用 Claude Code、Codex 等 Agent，需要发截图和录屏：Blurt。", "You work with agents such as Claude Code or Codex and want to show them your screen: Blurt."),
                     t("需要在手机上听写：Typeless、Wispr Flow、Superwhisper、Aqua Voice、VoiceInk 或 OpenWhispr。", "You want to dictate on a phone: Typeless, Wispr Flow, Superwhisper, Aqua Voice, VoiceInk or OpenWhispr."),
                     t("只需要在本机听写：Blurt、Handy 和 OpenWhispr 都开源，在 Mac、Windows 和 Linux 上可以免费使用。", "You only need local dictation: Blurt, Handy and OpenWhispr are open source and free to use on Mac, Windows and Linux.")]),
                 (asks, "qa", [
                     (t("有可以替代 Wispr Flow 和 Typeless 的开源 App 吗？", "Is there an open-source alternative to Wispr Flow or Typeless?"), t("有。Blurt、Handy 和 OpenWhispr 都是开源 App，支持 Mac、Windows 和 Linux，可以在本机识别语音。VoiceInk 也是开源 App，适用于 Mac。", "Yes. Blurt, Handy and OpenWhispr are open source, run on Mac, Windows and Linux, and can recognize speech on your computer. VoiceInk is open source too, for the Mac.")),
                     (t("哪些听写 App 可以在本机识别语音？", "Which dictation apps recognize speech on the computer?"), t("Blurt、Handy、VoiceInk、OpenWhispr 和 Superwhisper。Typeless、Wispr Flow 和 Aqua Voice 在云端识别。", "Blurt, Handy, VoiceInk, OpenWhispr and Superwhisper. Typeless, Wispr Flow and Aqua Voice do it in the cloud.")),
                     (t("Blurt 有哪些不足？", "What can’t Blurt do?"), t("手机 App 不能在手机的其他 App 中输入文字，只能在电脑上听写。在 Windows、Linux、Intel 芯片的 Mac 和 8 GB 内存的 Mac 上，去掉语气词和翻译需要云端模型。Windows 安装包尚未签名，安装时系统会显示警告。", "Its phone app can’t type into other phone apps, only on the computer. On Windows, Linux, Intel Macs and Macs with 8 GB of memory, it needs a cloud model to remove filler words and translate. The Windows installer isn’t signed yet, so Windows shows a warning when you open it.")),
                     (t("AssemblyAI 也有一款 Blurt，是同一个 App 吗？", "Is this the same as AssemblyAI’s Blurt?"), t("不是。本站的 Blurt 由 AGI Hunt 开发。AssemblyAI 的 Blurt 是另一款听写 App，在云端识别。PyPI 上的 blurt 也是另一个项目。", "No. This Blurt is made by AGI Hunt. AssemblyAI’s Blurt is a different dictation app that recognizes speech in the cloud, and the blurt package on PyPI is another project."))]),
                 (t("信息来源", "Sources"), "text", [
                     t("各 App 的信息来自其官网：", "Each maker’s own pages: ") + (", " if t("", "x") else "、").join(f'<a href="{u}">{n}</a>' for n, u in (
                         ("Typeless", "https://www.typeless.com/pricing"), ("Wispr Flow", "https://wisprflow.ai/pricing"), ("Superwhisper", "https://superwhisper.com/docs/billing/plans.md"), ("Superwhisper Draw", "https://superwhisper.com/changelog"),
                         ("Aqua Voice", "https://aquavoice.com/pricing"), ("Aqua Pen", "https://aquavoice.com/pen"), ("Handy", "https://github.com/cjpais/Handy"), ("VoiceInk", "https://tryvoiceink.com"), ("OpenWhispr", "https://openwhispr.com/pricing"))) + t("。", "."),
                     t(f'发现错误？请<a href="{GH}/issues/new">告诉我们</a>。', f'Something wrong? <a href="{GH}/issues/new">Let us know</a>.')]),
             ]),
    ]
