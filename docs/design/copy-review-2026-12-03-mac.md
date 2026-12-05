# Copy review, 2026-12-03: Blurt on the same standard as Blurt Keyboard

The founder (2026-12-03) approved three changes so Blurt and Blurt Keyboard (口喷鸡输入法) write the same way
(the keyboard's side: `~/workspace/blurt-keyboard/docs/design/copy.md`, "Shared terms" and "Where the two products still
differ", and its copy-review-2026-12-03.md):

1. The toast after a fix becomes a word: *Learned “%@”* / 记住了“%@” → **Added “%@” to Words / 已把“%@”加入词库**, the
   line History already used. Every place that names the same act now says it the same way.
2. zh-Hans quotes: 「」 → “”, nested ‘’, in every zh-Hans string a user sees.
3. zh-Hans 复制 → **拷贝** where it means Copy (Apple's word: 拷贝 / 全部拷贝).

[copy.md](copy.md) now has the quote rule, the Copy rule and both terms in "Agreed terms"; `tools/copy-check.py` checks every
zh-Hans string for 「」 and for a space between Chinese and a quote mark, and flags 复制 in added lines.

**The founder said to merge it on 2026-12-05.** Every changed string is below, old → new. Rebased onto 1.2.2: strings added since then follow the same rules, and the toast after a fix (已将 on main) reads 已把 like History.

## In numbers

- 532 strings changed in the string tables (Mac, Windows/Linux app and notch, review page, tray, Android and iPhone
  Remote): 16 for the Words lines (A, zh and en), 247 复制 → 拷贝 (with their quote marks), 259 quote marks only,
  10 other (below). Grouped by identical old → new, that's 139 rows in B and 225 in C.
- Long-form text: README.zh-CN.md (33 lines), docs/guide.md's Chinese half (138 lines), the site (20 lines), the App Store
  text (1), the Agents setup lines (6). Listed in D.
- Nothing in English changed except the Words lines in A.

## For you to decide

- **拷贝 on Windows, Linux and Android too.** This branch uses 拷贝 everywhere, one word for one act across Blurt and the
  keyboard. Windows, Linux and Android themselves say 复制 in their own menus, and the Windows Settings words are otherwise
  made from the Mac's by swapping Mac words for Windows ones (访达 → 文件资源管理器, ⌘ → Ctrl). If you'd rather follow each
  system, it's one more swap there (拷贝 → 复制) and the Windows/Linux and Android rows below go back. The review page is
  shared by the Mac and Windows apps, so it would need a per-platform word.
- **Left as they are:** the Settings switch *Learn from my corrections* / 从我的改正中学习 (it names the feature, not the
  toast), the per-app style state *Learned* / 自动学习 (a different act), and the Dictation Lab's *Words learned from your
  correction* (developer page).
- **Where 复制 stays:** Duplicate (复制一份, a key on the phone's deck), the Windows app moving its data folder (正在复制…, 复制失败，
  数据没有改动, and the guide's line about it), the agent setup prompt that tells an agent to link or copy a folder, and test
  data. Settings search keywords list both words (剪贴板, 拷贝, 复制), so typing either finds the setting.
- Design docs in docs/design still quote some old strings with 「」 and 复制. They aren't shown to users; they change as
  each area is next touched.

## A. Adding a word to Words (meaning changed)

| Key | zh old → new | en old → new | Where |
|---|---|---|---|
| `dictation.toast.learned` | 记住了“%@” → **已把“%@”加入词库** | Learned “%@” → **Added “%@” to Words** | Mac notch toast after a fix, with Undo |
| `dictation.toast.learned` | 记住了「{term}」 → **已把“{term}”加入词库** | Learned “{term}” → **Added “{term}” to Words** | Windows/Linux notch toast |
| `main.dictation.correct.added` | 已把 %@ 加入词库 → **已把“%@”加入词库** | Added %@ to Words → **Added “%@” to Words** | Mac History, after Save with a name added (now the same line as the toast) |
| `main.dictation.correct.known` | 已保存改正 · %@ 已在词库里 → **已保存改正 · “%@”已在词库里** | Correction saved · %@ already in Words → **Correction saved · “%@” already in Words** | Mac History, the word was already there |
| `dictation.words.duplicate` | %@ 已在词库里 → **“%@”已在词库里** | %@ is already in Words → **“%@” is already in Words** | Mac Words page, adding a word that's there |
| `dictation_words.duplicate` | {w} 已在词库里 → **“{w}”已在词库里** | {w} is already in Words → **“{w}” is already in Words** | Windows/Linux Words page |
| `dictation.words.source.learned` | 从你的改正里学到 → **来自你的改正** | Learned from your corrections → **From your corrections** | Mac Words page, where a word came from (beside 来自一次改正 / From a correction) |
| `dictation_words.source.learned` | 从你的改正里学到 → **来自你的改正** | Learned from your corrections → **From your corrections** | Windows/Linux Words page |

The user guide (both halves), docs/design/dictation.md and docs/positioning/facts{,.zh-CN}.md name the toast the new way.

## Other changes on lines this pass touched

| Key | Old → new | Where | Why |
|---|---|---|---|
| `settings.general.agent_drag.hint` | 指能直接读这台 Mac 上文件的 Agent… → 指能直接读本机文件的 Agent… (rest as before, with 拷贝 and “”) | Mac Settings → Cards | 这台 Mac is on copy.md's never list; copy-check flags it on a changed line |
| `dictation_page.no_match` | 没有包含 “{q}” 的听写 → 没有包含“{q}”的听写 | Windows/Linux History search | No space between a quote mark and Chinese |
| Settings search keywords (`settings.kw.general.drag_copy_note`, `.kw.cards.card_drag`, `.kw.pane.screentext`, `.kw.general.feature.screen_text`, Mac and Win/Linux) | 剪贴板, 复制, … → 剪贴板, 拷贝, 复制, …; 复制文字 → 拷贝文字, 复制文字 | Settings search | Both words find the setting |
| docs/guide.md, 7 places | 这台 Mac → 本机 | User guide, Chinese half | Same rule, on lines this pass changed |
| docs/guide.md | 标着“未经口喷鸡测试” → 标着“未经测试” | User guide | What the app actually says (`models.untested`) |
| docs/guide.md, 2 places | 「找不到「billing-api」的文件夹」 → “找不到‘billing-api’的文件夹” | User guide | Nested quotes are ‘’ |
| Silent-dictation pilot `reference.submitConsent` | 「确认并保存」 → “确认并保存” | Internal pilot app | copy-check scans every zh-Hans string |

## B. 复制 → 拷贝 (the Copy action)

Grouped: one row per identical old → new, with every place it shows. Quote marks in the same string changed too.

| Old | New | Where (keys) |
|---|---|---|
| 在 %@ 的对话中说「处理我录的视频」，即可将未整理的录屏整理成事项。处理事项请使用「复制指令给 Agent」。 | 在 %@ 的对话中说“处理我录的视频”，即可将未整理的录屏整理成事项。处理事项请使用“拷贝指令给 Agent”。 | Mac: `agents.state.chat.help` |
| 复制 | 拷贝 | Mac: `agents.request.copy`, `agents.ask.copy`, `capture.recording.copy_request`, `capture.taken.copy`, `capture.keys.copy`, `capture.keys.std.copy`, `capture.sort.copy_request`, `capture.text.card.copy`, `cards.selection.copy`, `dictation.toast.copy`, `dictation.history.copy`, `dictation.feedback.copy_id`, `menu.copy`, `settings.kit.copy`; Win/Linux: `dictation_page.copy`, `menu.copy`, `home.entry.copy`, `cards.menu.copy`; Win/Linux Settings: `agents.ask.copy`, `capture.keys.copy`, `capture.keys.std.copy`, `dictation.feedback.copy_id`, `dictation.history.copy`, `settings.kit.copy`; Win/Linux notch: `dictation.toast.copy`, `capture.text.card.copy`, `island.taken.copy`, `island.keys.copy`, `rec.copy_request`; Review page: `media.copy`; iPhone Remote: `Copy` |
| 已复制 | 已拷贝 | Mac: `agents.request.copied`, `install.copied`, `capture.card.copied`, `capture.text.copied`, `capture.text.card.copied`, `dictation.history.badge.copied`, `main.dictation.copied`, `models.agent.sheet.copied`, `settings.remote.relay.copied`, `speech.error.copied`; Win/Linux: `dictation_page.copied`, `phone.relay.copied`; Win/Linux Settings: `dictation.history.badge.copied`, `install.copied`, `models.agent.sheet.copied`; Win/Linux notch: `island.cards.copied`, `island.card.copied_n_one`, `dictation.toast.copied.done`, `capture.text.copied`, `capture.text.card.copied` |
| 在 Agent 的设置中添加以下内容，或复制提示词让 Agent 自行安装。 | 在 Agent 的设置中添加以下内容，或拷贝提示词让 Agent 自行安装。 | Mac: `agents.manual.lead`; Win/Linux Settings: `agents.manual.lead` |
| 按下复制 · 操作：编辑备注、移到项目、整理、删除 | 按下拷贝 · 操作：编辑备注、移到项目、整理、删除 | Mac: `capture.card.ax_help` |
| 已复制 · 聊天 App 中仅粘贴图片 | 已拷贝 · 聊天 App 中仅粘贴图片 | Mac: `capture.card.copied_no_ax` |
| 复制图片 | 拷贝图片 | Mac: `capture.card.copy_image`; Win/Linux notch: `island.card.copy_image` |
| 复制文字 | 拷贝文字 | Mac: `capture.card.copy_text`; Win/Linux notch: `island.card.copy_text` |
| 点按复制，或拖进任意 App | 点按拷贝，或拖进任意 App | Mac: `capture.card.first_hint` |
| 点按复制 · 拖进任意 App | 点按拷贝 · 拖进任意 App | Mac: `capture.card.tip_hint` |
| ← → 选择 · ↩ 复制 · ⌫ 删除 · esc 关闭 | ← → 选择 · ↩ 拷贝 · ⌫ 删除 · esc 关闭 | Mac: `capture.card.tip_keys` |
| ↩ 存为卡片 · ⌘↩ 复制并完成 | ↩ 存为卡片 · ⌘↩ 拷贝并完成 | Mac: `capture.note.st_copy` |
| ↩ 存卡片 · ⌘↩ 复制 | ↩ 存卡片 · ⌘↩ 拷贝 | Mac: `capture.note.st_copy_short` |
| 复制并完成 ⌘↩ · 存为卡片 ↩ | 拷贝并完成 ⌘↩ · 存为卡片 ↩ | Mac: `capture.ink.copy_tip` |
| 已复制，请粘贴到 Agent 的对话中 | 已拷贝，请粘贴到 Agent 的对话中 | Mac: `capture.recording.request_copied`, `main.rec.request_copied`; Win/Linux: `rec.request_copied`; Win/Linux notch: `rec.request_copied` |
| 已拖走 · 备注已复制，⌘V 粘贴 | 已拖走 · 备注已拷贝，⌘V 粘贴 | Mac: `capture.taken_out_note`, `capture.taken_out_picture_note` |
| 已拖走，附备注文件 · 备注已复制，⌘V 粘贴 | 已拖走，附备注文件 · 备注已拷贝，⌘V 粘贴 | Mac: `capture.taken_out_files_note` |
| 已拖走 · 备注已复制，⌘V 粘贴\n开启「辅助功能」权限后，备注会自动粘贴在图片后面 | 已拖走 · 备注已拷贝，⌘V 粘贴\n开启“辅助功能”权限后，备注会自动粘贴在图片后面 | Mac: `capture.taken_out_no_ax` |
| 已拖走 · 文字已复制，⌘V 粘贴 | 已拖走 · 文字已拷贝，⌘V 粘贴 | Mac: `capture.item_out_note` |
| 已拖走 · 文字已复制，⌘V 粘贴\n开启「辅助功能」权限后，文字会自动粘贴在图片后面 | 已拖走 · 文字已拷贝，⌘V 粘贴\n开启“辅助功能”权限后，文字会自动粘贴在图片后面 | Mac: `capture.item_out_no_ax` |
| 复制备注 | 拷贝备注 | Mac: `capture.taken.copy_note`; Win/Linux: `cards.menu.copy_text`; Win/Linux notch: `island.taken.copy_note` |
| 点按复制，双击预览，拖进 App 再次使用 | 点按拷贝，双击预览，拖进 App 再次使用 | Mac: `capture.cards.history_ax_help` |
| 保留给 App（复制、粘贴…），未生效 | 保留给 App（拷贝、粘贴…），未生效 | Mac: `capture.keys.reserved_state`; Win/Linux Settings: `capture.keys.reserved_state` |
| 已复制，在 %@ 里按 ⌘V 粘贴 | 已拷贝，在 %@ 里按 ⌘V 粘贴 | Mac: `capture.voice_drop.copied` |
| 已复制，请粘贴到 %@ 的对话中 | 已拷贝，请粘贴到 %@ 的对话中 | Mac: `capture.sort.request_copied` |
| 框选屏幕上的文字并复制；光标在输入框中时直接输入。 | 框选屏幕上的文字并拷贝；光标在输入框中时直接输入。 | Mac: `capture.action.text.detail` |
| 翻译失败，已复制原文 | 翻译失败，已拷贝原文 | Mac: `capture.text.translate_failed`; Win/Linux notch: `capture.text.translate_failed` |
| 翻译服务的 Key 无效，已复制原文 | 翻译服务的 Key 无效，已拷贝原文 | Mac: `capture.text.translate_key` |
| 翻译服务额度已用完或请求过于频繁，已复制原文 | 翻译服务额度已用完或请求过于频繁，已拷贝原文 | Mac: `capture.text.translate_quota`; Win/Linux notch: `capture.text.translate_quota` |
| 无法连接翻译服务，已复制原文 | 无法连接翻译服务，已拷贝原文 | Mac: `capture.text.translate_offline`; Win/Linux notch: `capture.text.translate_offline` |
| 已复制 · ⌘V 粘贴 | 已拷贝 · ⌘V 粘贴 | Mac: `capture.text.copied_paste` |
| 已复制译文 | 已拷贝译文 | Mac: `capture.text.translation_copied`; Win/Linux notch: `capture.text.translation_copied` |
| 已是%@ · 原文已复制 | 已是%@ · 原文已拷贝 | Mac: `capture.text.already` |
| 已复制 %d 张卡片 | 已拷贝 %d 张卡片 | Mac: `capture.card.copied_n.n.other` |
| 复制全部 %d 张卡片 | 拷贝全部 %d 张卡片 | Mac: `capture.card.copy_all.n.other`, `capture.menu.copy_cards.n.other` |
| 复制 %d 张卡片 | 拷贝 %d 张卡片 | Mac: `capture.card.copy_n.n.other`, `cards.menu.copy_n` |
| 复制选中的卡片：图片和备注 | 拷贝选中的卡片：图片和备注 | Mac: `cards.selection.copy.tip` |
| 按 Return 复制，空格预览，Delete 删除；双击编辑备注 | 按 Return 拷贝，空格预览，Delete 删除；双击编辑备注 | Mac: `cards.ax.help_current` |
| 按 Return 复制，空格预览，Delete 删除；拖进 App 再次使用 | 按 Return 拷贝，空格预览，Delete 删除；拖进 App 再次使用 | Mac: `cards.ax.help_history` |
| 复制指令给 Agent | 拷贝指令给 Agent | Mac: `action.hand_off`, `main.menu.start_session`, `main.toolbar.handoff`, `main.selection.hand_off`; Win/Linux: `main.menu.hand_off`, `main.selection.hand_off`; Review page: `handoff.title`, `keys.hand_off`, `action.hand_off` |
| 复制指令，粘贴到 Claude Code、Codex 或任何 Agent | 拷贝指令，粘贴到 Claude Code、Codex 或任何 Agent | Mac: `action.hand_off.hint`; Review page: `action.hand_off.hint` |
| 复制指令 | 拷贝指令 | Mac: `handoff.copy_instruction`, `main.cmd.copy_instruction`, `models.agent.sheet.copy`; Win/Linux Settings: `models.agent.sheet.copy`; Review page: `handoff.copy_instruction` |
| 复制全文 | 拷贝全文 | Mac: `handoff.copy_full`, `main.cmd.copy_full`, `main.keys.copy_full`; Win/Linux: `main.cmd.copy_full`; Review page: `handoff.copy_full` |
| 复制路径 | 拷贝路径 | Mac: `action.copy_path`, `main.keys.copy_path`; Win/Linux: `action.copy_path`, `main.keys.copy_path`; Review page: `files.copy_path` |
| 已复制，⌘V 粘贴 | 已拷贝，⌘V 粘贴 | Mac: `dictation.toast.copied` |
| 已复制 · 开启辅助功能后可自动粘贴 | 已拷贝 · 开启辅助功能后可自动粘贴 | Mac: `dictation.toast.copied.ax` |
| 再复制一次 | 再拷贝一次 | Mac: `dictation.toast.copy_again`; Win/Linux notch: `dictation.toast.copy_again` |
| 复制上一条听写 | 拷贝上一条听写 | Mac: `dictation.menu.copy_last`; Win/Linux tray: `tray.copy_last_dictation` |
| 已复制上一条听写 | 已拷贝上一条听写 | Mac: `dictation.menu.copied_last`; Win/Linux notch: `island.dictation.copied_last` |
| 用于将文字粘贴到当前 App，并读取光标附近的文字以写对名字（不读取密码框，不保存）。使用 Fn 时也通过它检测按键。未开启时，文字会复制到剪贴板，需手动粘贴。 | 用于将文字粘贴到当前 App，并读取光标附近的文字以写对名字（不读取密码框，不保存）。使用 Fn 时也通过它检测按键。未开启时，文字会拷贝到剪贴板，需手动粘贴。 | Mac: `dictation.perm.accessibility.why` |
| 复制识别原文 | 拷贝识别原文 | Mac: `dictation.history.copy_raw`; Win/Linux: `dictation_page.copy_raw`; Win/Linux Settings: `dictation.history.copy_raw` |
| 已按%@复制 · 输入框中的文字未更改 | 已按%@拷贝 · 输入框中的文字未更改 | Mac: `dictation.style.copied` |
| 已按%@复制修改后的文字 · 输入框中的文字未更改 | 已按%@拷贝修改后的文字 · 输入框中的文字未更改 | Mac: `dictation.style.copied.edited` |
| 文字已修改，已按原始听写排成%@并复制 | 文字已修改，已按原始听写排成%@并拷贝 | Mac: `dictation.style.copied.original` |
| 文字已复制，未发送 | 文字已拷贝，未发送 | Mac: `dictation.toast.not_sent.copied` |
| 已复制，未发送 · ⌘V 粘贴 | 已拷贝，未发送 · ⌘V 粘贴 | Mac: `dictation.toast.copied.not_sent` |
| 框选屏幕上的文字，复制或翻译。 | 框选屏幕上的文字，拷贝或翻译。 | Mac: `feature.screen_text.what`; Win/Linux: `feature.screen_text.what` |
| 复制标题 | 拷贝标题 | Mac: `home.entry.copy_title`; Win/Linux: `home.entry.copy_title` |
| 还没有记录。按 %1$@ 框选屏幕上的文字并复制，按 %2$@ 框选并翻译。 | 还没有记录。按 %1$@ 框选屏幕上的文字并拷贝，按 %2$@ 框选并翻译。 | Mac: `home.screen_text.empty` |
| 复制原文 | 拷贝原文 | Mac: `home.screen_text.copy_original`; Win/Linux: `home.screen_text.copy_original` |
| 指令已复制，粘贴到 Claude Code、Codex 或其他 Agent 里 | 指令已拷贝，粘贴到 Claude Code、Codex 或其他 Agent 里 | Mac: `main.handoff.copied`; Win/Linux: `main.handoff.copied` |
| 全文已复制，截图用路径引用 | 全文已拷贝，截图用路径引用 | Mac: `main.handoff.copied_full`; Win/Linux: `main.handoff.copied_full` |
| 复制事项链接 | 拷贝事项链接 | Mac: `main.menu.copy_link`; Win/Linux: `main.menu.copy_link` |
| 复制指令，让你自己的 Agent 处理这些事项 | 拷贝指令，让你自己的 Agent 处理这些事项 | Mac: `main.toolbar.handoff.tip` |
| 已复制到剪贴板（当时没有可输入的文本框） | 已拷贝到剪贴板（当时没有可输入的文本框） | Mac: `main.dictation.info.copied` |
| 全部复制 | 全部拷贝 | Mac: `main.dictation.copy_all`; Win/Linux: `dictation_page.copy_all` |
| ↑↓ 切换    ⌘C 复制    ⌫ 删除 | ↑↓ 切换    ⌘C 拷贝    ⌫ 删除 | Mac: `main.dictation.none.keys` |
| 仅复制 | 仅拷贝 | Mac: `main.dictation.chip.copied`; Win/Linux: `dictation_page.chip.copied` |
| 仅复制 · 未润色 | 仅拷贝 · 未润色 | Mac: `main.dictation.chip.copied_raw`; Win/Linux: `dictation_page.chip.copied_raw` |
| 仅复制到剪贴板，未输入：当时没有可输入的文本框。 | 仅拷贝到剪贴板，未输入：当时没有可输入的文本框。 | Mac: `main.dictation.status.copied` |
| 仅复制到剪贴板，未输入也未润色：当时没有可输入的文本框，且%@。 | 仅拷贝到剪贴板，未输入也未润色：当时没有可输入的文本框，且%@。 | Mac: `main.dictation.status.copied_raw` |
| 复制一段指令，粘贴给你自己的 Agent | 拷贝一段指令，粘贴给你自己的 Agent | Mac: `main.palette.hint.copy_instruction`; Win/Linux: `main.palette.hint.copy_instruction` |
| 把整个事项复制为文本 | 把整个事项拷贝为文本 | Mac: `main.palette.hint.copy_full`; Win/Linux: `main.palette.hint.copy_full` |
| 复制一段列出这些事项的指令，粘贴给你自己的 Agent | 拷贝一段列出这些事项的指令，粘贴给你自己的 Agent | Mac: `main.cmd.copy_instruction.tip` |
| 复制「%@」 | 拷贝“%@” | Mac: `main.rec.copy_request` |
| 复制这 %ld 个事项的指令给 Agent | 拷贝这 %ld 个事项的指令给 Agent | Mac: `main.menu.start_session_n.n.other` |
| 复制一段指令，粘贴到任意 Agent，让它处理这 %ld 个事项（⌘↩） | 拷贝一段指令，粘贴到任意 Agent，让它处理这 %ld 个事项（⌘↩） | Mac: `main.selection.hand_off.tip.n.other` |
| 复制下面的指令，粘贴给本机上的 Claude Code、Codex 等 Agent。它会问你几个问题，帮你找到各服务的 API Key，然后完成设置。 | 拷贝下面的指令，粘贴给本机上的 Claude Code、Codex 等 Agent。它会问你几个问题，帮你找到各服务的 API Key，然后完成设置。 | Mac: `models.agent.sheet.detail`; Win/Linux Settings: `models.agent.sheet.detail` |
| 拖进去后备注没贴上时，复制到剪贴板 | 拖进去后备注没贴上时，拷贝到剪贴板 | Mac: `settings.general.drag_copy_note`; Win/Linux Settings: `settings.general.drag_copy_note` |
| 浏览器、Claude、ChatGPT、Slack、飞书、微信这类聊天 App，拖入或粘贴的内容里只要有图片，就只收图片。打开后，把卡片拖进去时先放下图片，口喷鸡接着把备注贴进同一个输入框；点卡片复制后的 2 分钟内，在这些 App 里按 ⌘V 会先贴图片、再贴备注（多张卡片就一张图一段备注依次贴上），之后剪贴板里还是这份卡片，可以再贴。备忘录、邮件、文本编辑这类 App 一次就能连图带字收下。在终端里按 ⌘V，每张卡片贴一行：图片路径，后面跟它的备注，Claude Code、Codex 拿到的每张图都带着自己的那段话。访达保持原样。需要「辅助功能」权限。 | 浏览器、Claude、ChatGPT、Slack、飞书、微信这类聊天 App，拖入或粘贴的内容里只要有图片，就只收图片。打开后，把卡片拖进去时先放下图片，口喷鸡接着把备注贴进同一个输入框；点卡片拷贝后的 2 分钟内，在这些 App 里按 ⌘V 会先贴图片、再贴备注（多张卡片就一张图一段备注依次贴上），之后剪贴板里还是这份卡片，可以再贴。备忘录、邮件、文本编辑这类 App 一次就能连图带字收下。在终端里按 ⌘V，每张卡片贴一行：图片路径，后面跟它的备注，Claude Code、Codex 拿到的每张图都带着自己的那段话。访达保持原样。需要“辅助功能”权限。 | Mac: `settings.general.smart_paste.hint` |
| 框选文字即可复制；光标在输入框中时直接输入 | 框选文字即可拷贝；光标在输入框中时直接输入 | Mac: `onboarding.use.text.detail`; Win/Linux: `welcome.use.text.detail` |
| 先放图片，再贴备注：在聊天 App（浏览器、Claude、ChatGPT、Slack、飞书、微信）中，先放入图片，再将备注粘贴到同一输入框；复制卡片后 2 分钟内，在这些 App 中按 ⌘V 效果相同。需要「辅助功能」权限。图片下方印上备注：拖出的是在下方加了备注条的副本，适用于只接收一张图片的 App，原截图不变。以上两种方式中，备注无法粘贴时会放入剪贴板，可按 ⌘V 粘贴；点按刘海下方的「撤销」可还原剪贴板。只放图片：仅拖出图片。 | 先放图片，再贴备注：在聊天 App（浏览器、Claude、ChatGPT、Slack、飞书、微信）中，先放入图片，再将备注粘贴到同一输入框；拷贝卡片后 2 分钟内，在这些 App 中按 ⌘V 效果相同。需要“辅助功能”权限。图片下方印上备注：拖出的是在下方加了备注条的副本，适用于只接收一张图片的 App，原截图不变。以上两种方式中，备注无法粘贴时会放入剪贴板，可按 ⌘V 粘贴；点按刘海下方的“撤销”可还原剪贴板。只放图片：仅拖出图片。 | Mac: `settings.general.card_drag.hint` |
| ⌥C 先使用 macOS 文字识别立即复制，再由模型复查并修正识别错误的符号（如 l 和 /、0 和 @）。如果期间未复制其他内容，剪贴板将更新为修正后的文字。 | ⌥C 先使用 macOS 文字识别立即拷贝，再由模型复查并修正识别错误的符号（如 l 和 /、0 和 @）。如果期间未拷贝其他内容，剪贴板将更新为修正后的文字。 | Mac: `settings.general.screen_text.hint` |
| 将屏幕上的文字译成所选语言。「自动」将你的语言译成另一种语言，将其他语言译成你的语言。选择具体语言时，已是该语言的文字原样复制。听写的 ⌘ 翻译单独设置。 | 将屏幕上的文字译成所选语言。“自动”将你的语言译成另一种语言，将其他语言译成你的语言。选择具体语言时，已是该语言的文字原样拷贝。听写的 ⌘ 翻译单独设置。 | Mac: `settings.screen_text.translate.hint` |
| 复制说明 | 拷贝说明 | Mac: `settings.remote.relay.copy`; Win/Linux: `phone.relay.copy` |
| 复制搭建说明，粘贴给 Claude Code 或 Codex | 拷贝搭建说明，粘贴给 Claude Code 或 Codex | Mac: `settings.remote.relay.copy.tip` |
| 不保存 · 复制后不留记录 | 不保存 · 拷贝后不留记录 | Mac: `settings.screen_text.history.summary.off`; Win/Linux Settings: `settings.screen_text.history.summary.off` |
| 复制错误信息 | 拷贝错误信息 | Mac: `speech.error.copy` |
| 已复制，粘贴给你的 agent 即可 | 已拷贝，粘贴给你的 agent 即可 | Win/Linux: `act.copied` |
| 已复制全文 | 已拷贝全文 | Win/Linux: `act.copied_full` |
| 只复制了，没有输入：当时光标不在输入框里。 | 只拷贝了，没有输入：当时光标不在输入框里。 | Win/Linux: `dictation_page.status.copied` |
| 复制了原话，没有输入：当时光标不在输入框里，而且{why}。 | 拷贝了原话，没有输入：当时光标不在输入框里，而且{why}。 | Win/Linux: `dictation_page.status.copied_raw` |
| 已复制，Ctrl+V 粘贴 | 已拷贝，Ctrl+V 粘贴 | Win/Linux: `dictation_page.retry.done` |
| ↑↓ 选择    Ctrl+C 复制    Del 删除 | ↑↓ 选择    Ctrl+C 拷贝    Del 删除 | Win/Linux: `dictation_page.none.keys` |
| 复制这 {n} 个事项的指令给 Agent | 拷贝这 {n} 个事项的指令给 Agent | Win/Linux: `main.menu.hand_off_n_other` |
| 复制一段指令，让你自己的 Agent 处理这 {n} 个（Ctrl+Enter） | 拷贝一段指令，让你自己的 Agent 处理这 {n} 个（Ctrl+Enter） | Win/Linux: `main.selection.hand_off.tip_other` |
| Ctrl+C 全部复制    Del 删除 | Ctrl+C 全部拷贝    Del 删除 | Win/Linux: `dictation_page.multi.keys` |
| 复制「{a}」 | 拷贝“{a}” | Win/Linux: `rec.copy_request` |
| 还没有记录。按 {a} 框选屏幕上的文字并复制，按 {b} 框选并翻译。 | 还没有记录。按 {a} 框选屏幕上的文字并拷贝，按 {b} 框选并翻译。 | Win/Linux: `home.screen_text.empty` |
| 截图和语音备注，可复制到任何 App。 | 截图和语音备注，可拷贝到任何 App。 | Win/Linux: `cards.subtitle` |
| 已复制卡片 | 已拷贝卡片 | Win/Linux: `cards.copied` |
| 按 Enter 复制，Delete 删除 | 按 Enter 拷贝，Delete 删除 | Win/Linux: `cards.ax.help` |
| 复制提示词 | 拷贝提示词 | Win/Linux Settings: `agents.manual.copy_prompt` |
| 框选屏幕上的文字并复制；光标在输入框中时直接输入 | 框选屏幕上的文字并拷贝；光标在输入框中时直接输入 | Win/Linux Settings: `capture.action.text.detail` |
| 已按{1}复制，输入框中的文字未更改 | 已按{1}拷贝，输入框中的文字未更改 | Win/Linux Settings: `dictation.style.copied` |
| 已按{1}复制修改后的文字，输入框中的文字未更改 | 已按{1}拷贝修改后的文字，输入框中的文字未更改 | Win/Linux Settings: `dictation.style.copied.edited` |
| 文字已修改，已按原始听写排成{1}并复制 | 文字已修改，已按原始听写排成{1}并拷贝 | Win/Linux Settings: `dictation.style.copied.original` |
| 先放图片，再贴备注：放下图片，同时复制备注，按 Ctrl+V 贴在图片后面。图片下方印上备注：拖出的是在下方加了备注条的副本，适用于只接收一张图片的 App，原截图不变。以上两种方式中，备注没贴上时会放入剪贴板，按 Ctrl+V 粘贴。只放图片：仅拖出图片。 | 先放图片，再贴备注：放下图片，同时拷贝备注，按 Ctrl+V 贴在图片后面。图片下方印上备注：拖出的是在下方加了备注条的副本，适用于只接收一张图片的 App，原截图不变。以上两种方式中，备注没贴上时会放入剪贴板，按 Ctrl+V 粘贴。只放图片：仅拖出图片。 | Win/Linux Settings: `settings.general.card_drag.hint` |
| Alt+Shift+C 先使用 Windows 文字识别立即复制，再由模型复查并修正识别错误的符号（如 l 和 /、0 和 @）。如果期间未复制其他内容，剪贴板将更新为修正后的文字。 | Alt+Shift+C 先使用 Windows 文字识别立即拷贝，再由模型复查并修正识别错误的符号（如 l 和 /、0 和 @）。如果期间未拷贝其他内容，剪贴板将更新为修正后的文字。 | Win/Linux Settings: `settings.general.screen_text.hint` |
| 浏览器、Claude、ChatGPT、Slack、飞书、微信这类聊天 App，拖入或粘贴的内容里只要有图片，就只收图片。打开后，把卡片拖进去时先放下图片，口喷鸡接着把备注贴进同一个输入框；点卡片复制后的 2 分钟内，在这些 App 里按 Ctrl+V 会先贴图片、再贴备注（多张卡片就一张图一段备注依次贴上），之后剪贴板里还是这份卡片，可以再贴。备忘录、邮件、文本编辑这类 App 一次就能连图带字收下；终端和文件资源管理器保持原样。需要「辅助功能」权限。 | 浏览器、Claude、ChatGPT、Slack、飞书、微信这类聊天 App，拖入或粘贴的内容里只要有图片，就只收图片。打开后，把卡片拖进去时先放下图片，口喷鸡接着把备注贴进同一个输入框；点卡片拷贝后的 2 分钟内，在这些 App 里按 Ctrl+V 会先贴图片、再贴备注（多张卡片就一张图一段备注依次贴上），之后剪贴板里还是这份卡片，可以再贴。备忘录、邮件、文本编辑这类 App 一次就能连图带字收下；终端和文件资源管理器保持原样。需要“辅助功能”权限。 | Win/Linux Settings: `settings.general.smart_paste.hint` |
| 将屏幕上的文字译成所选语言。「自动」将你的语言译成另一种语言，将其他语言译成你的语言。选择具体语言时，已是该语言的文字原样复制。听写的 Ctrl 翻译单独设置。 | 将屏幕上的文字译成所选语言。“自动”将你的语言译成另一种语言，将其他语言译成你的语言。选择具体语言时，已是该语言的文字原样拷贝。听写的 Ctrl 翻译单独设置。 | Win/Linux Settings: `settings.screen_text.translate.hint` |
| 已复制 · Ctrl+V 粘贴 | 已拷贝 · Ctrl+V 粘贴 | Win/Linux notch: `dictation.toast.copied`, `capture.text.copied_paste` |
| 已复制 · 管理员窗口，请 Ctrl+V 粘贴 | 已拷贝 · 管理员窗口，请 Ctrl+V 粘贴 | Win/Linux notch: `dictation.toast.copied.elevated` |
| 已复制，请 Ctrl+V 粘贴。想让 Blurt 直接输入： | 已拷贝，请 Ctrl+V 粘贴。想让 Blurt 直接输入： | Win/Linux notch: `dictation.toast.copied.no_typing` |
| 已复制 {n} 行文字 | 已拷贝 {n} 行文字 | Win/Linux notch: `screen_text.toast.copied` |
| 译文已复制 | 译文已拷贝 | Win/Linux notch: `screen_text.toast.translated` |
| 原文已复制 · 翻译需要连接云端服务（设置 → 云端服务） | 原文已拷贝 · 翻译需要连接云端服务（设置 → 云端服务） | Win/Linux notch: `screen_text.toast.no_cloud` |
| 翻译失败 · 已复制原文 | 翻译失败 · 已拷贝原文 | Win/Linux notch: `screen_text.toast.translate_failed` |
| 已拖走 · 备注已复制，Ctrl+V 粘贴 | 已拖走 · 备注已拷贝，Ctrl+V 粘贴 | Win/Linux notch: `island.toast.taken_note` |
| 复制这张卡片 | 拷贝这张卡片 | Win/Linux notch: `island.card.copy_all_one` |
| 复制全部 {n} 张卡片 | 拷贝全部 {n} 张卡片 | Win/Linux notch: `island.card.copy_all_other` |
| 已复制 {n} 张卡片 | 已拷贝 {n} 张卡片 | Win/Linux notch: `island.card.copied_n_other` |
| 点击复制，或拖进任意应用 | 点击拷贝，或拖进任意应用 | Win/Linux notch: `island.card.first_hint` |
| 已复制，未发送 · Ctrl+V 粘贴 | 已拷贝，未发送 · Ctrl+V 粘贴 | Win/Linux notch: `dictation.toast.copied.not_sent` |
| 已复制，未发送 | 已拷贝，未发送 | Win/Linux notch: `dictation.toast.not_sent.copied` |
| 已拖走，附备注文件 · 备注已复制，Ctrl+V 粘贴 | 已拖走，附备注文件 · 备注已拷贝，Ctrl+V 粘贴 | Win/Linux notch: `island.toast.taken_files_note` |
| 已是{lang} · 原文已复制 | 已是{lang} · 原文已拷贝 | Win/Linux notch: `capture.text.already` |
| 翻译服务 Key 无效 · 已复制原文 | 翻译服务 Key 无效 · 已拷贝原文 | Win/Linux notch: `capture.text.translate_key` |
| 点击复制 · 双击编辑备注 · 拖进任意应用 | 点击拷贝 · 双击编辑备注 · 拖进任意应用 | Win/Linux notch: `island.cards.overview_hint` |
| 点击复制 · 双击预览 · 拖进任意应用 · 保留 7 天 | 点击拷贝 · 双击预览 · 拖进任意应用 · 保留 7 天 | Win/Linux notch: `island.cards.history_hint` |
| 已按{style}复制 · 输入框中的文字未更改 | 已按{style}拷贝 · 输入框中的文字未更改 | Win/Linux notch: `dictation.style.copied` |
| 已按{style}复制修改后的文字 · 输入框未更改 | 已按{style}拷贝修改后的文字 · 输入框未更改 | Win/Linux notch: `dictation.style.copied.edited` |
| 已按原始听写排成{style}并复制 · 文字已修改 | 已按原始听写排成{style}并拷贝 · 文字已修改 | Win/Linux notch: `dictation.style.copied.original` |
| 备注已复制，Ctrl+V 粘贴 | 备注已拷贝，Ctrl+V 粘贴 | Win/Linux notch: `island.toast.notes_copied` |
| 已复制 {text} | 已拷贝 {text} | Review page: `toast.copied` |
| 已复制指令 · {id} | 已拷贝指令 · {id} | Review page: `handoff.copied.instruction` |
| 已复制全文 · {id} | 已拷贝全文 · {id} | Review page: `handoff.copied.full` |
| 其他复制方式 | 其他拷贝方式 | Review page: `handoff.copy_more` |
| 终端里复制 | 终端里拷贝 | iPhone Remote: `Copy in Terminal` |


## C. 「」 → “” (quote marks only)

No word changed in these.

| Old | New | Where (keys) |
|---|---|---|
| 独立 App。点「连接…」为 %@ 安装 blurt skill 和 MCP（会先列出改动），或在它的设置中通过 Skills / MCP 导入。之后在对话中说「处理我录的视频」即可整理录屏。 | 独立 App。点“连接…”为 %@ 安装 blurt skill 和 MCP（会先列出改动），或在它的设置中通过 Skills / MCP 导入。之后在对话中说“处理我录的视频”即可整理录屏。 | Mac: `agents.state.manual.help` |
| 未接入。点「连接…」会先列出要更改的内容。 | 未接入。点“连接…”会先列出要更改的内容。 | Mac: `agents.not_connected.help`; Win/Linux Settings: `agents.not_connected.help` |
| 点「连接」之前，什么都不会改动。 | 点“连接”之前，什么都不会改动。 | Mac: `install.footnote`; Win/Linux Settings: `install.footnote` |
| %@ 报了错。执行的命令在「详细信息」里。 | %@ 报了错。执行的命令在“详细信息”里。 | Mac: `install.row.failed.detail` |
| 单独设置的：%@（在「详细信息…」里）。 | 单独设置的：%@（在“详细信息…”里）。 | Mac: `agents.organize.own` |
| 后台整理未设置。录屏会保存，可在已连接的 Agent 中说「处理我录的视频」。 | 后台整理未设置。录屏会保存，可在已连接的 Agent 中说“处理我录的视频”。 | Mac: `agents.status.none`; Win/Linux Settings: `agents.status.none` |
| 连接后，在 Agent 中说「处理我录的视频」。 | 连接后，在 Agent 中说“处理我录的视频”。 | Mac: `agents.use.footer`; Win/Linux Settings: `agents.use.footer` |
| Agent 装好后点「测试」检查连接。 | Agent 装好后点“测试”检查连接。 | Mac: `agents.manual.test.help`; Win/Linux Settings: `agents.manual.test.hint` |
| 找不到「%@」的文件夹 · 卡片已保留 | 找不到“%@”的文件夹 · 卡片已保留 | Mac: `capture.drawer.missing_toast` |
|  · 可在「设置 > 快捷键」中更改 |  · 可在“设置 > 快捷键”中更改 | Mac: `capture.keys.change_it` |
| 与「%@」重复，未生效 | 与“%@”重复，未生效 | Mac: `capture.keys.duplicate` |
| 找不到「%@」的文件夹，已保留为卡片 | 找不到“%@”的文件夹，已保留为卡片 | Mac: `capture.project.missing_card` |
| 找不到「%@」的文件夹，此录屏已存入未归类 | 找不到“%@”的文件夹，此录屏已存入未归类 | Mac: `capture.project.missing_rec` |
| 选择「%@」当前所在的文件夹。 | 选择“%@”当前所在的文件夹。 | Mac: `capture.project.locate_message` |
| 这不是「%@」的文件夹 | 这不是“%@”的文件夹 | Mac: `capture.project.not_this` |
| 请选择「%@」移动或重命名后的文件夹。 | 请选择“%@”移动或重命名后的文件夹。 | Mac: `capture.project.not_this_hint` |
| 已找到「%@」，新内容将归入此项目 | 已找到“%@”，新内容将归入此项目 | Mac: `capture.project.found` |
| 录屏已保存 · 未找到可在后台整理的 Agent\n可在装有口喷鸡 skill 的 Agent 中说「处理我录的视频」 | 录屏已保存 · 未找到可在后台整理的 Agent\n可在装有口喷鸡 skill 的 Agent 中说“处理我录的视频” | Mac: `capture.recording.no_agent` |
| 截图需要「屏幕录制」权限 | 截图需要“屏幕录制”权限 | Mac: `capture.snap.no_permission` |
| 无法截图，请重新授权「屏幕录制」 | 无法截图，请重新授权“屏幕录制” | Mac: `capture.snap.stale` |
| 已拖走 · 图片\n开启「辅助功能」权限后，备注会自动粘贴在图片后面 | 已拖走 · 图片\n开启“辅助功能”权限后，备注会自动粘贴在图片后面 | Mac: `capture.taken_out_picture_no_ax` |
| 已拖走 · 图片\n开启「辅助功能」权限后，文字会自动粘贴在图片后面 | 已拖走 · 图片\n开启“辅助功能”权限后，文字会自动粘贴在图片后面 | Mac: `capture.item_out_picture_no_ax` |
| %1$@ 在所有 App 中都是「%2$@」，请加上 ⌥ 或 ⌃ | %1$@ 在所有 App 中都是“%2$@”，请加上 ⌥ 或 ⌃ | Mac: `capture.keys.reserved` |
| %1$@ 是「%2$@」 | %1$@ 是“%2$@” | Mac: `capture.keys.reserved_short` |
| %1$@ 在所有 App 中都是「%2$@」，请选择其他组合 | %1$@ 在所有 App 中都是“%2$@”，请选择其他组合 | Mac: `capture.keys.reserved_pick` |
| 互换后「%1$@」用 %2$@，「%3$@」用 %4$@。可按 ⌘Z 撤销。 | 互换后“%1$@”用 %2$@，“%3$@”用 %4$@。可按 ⌘Z 撤销。 | Mac: `capture.keys.swap.detail` |
| 与「%@」互换？ | 与“%@”互换？ | Mac: `capture.keys.swap.ask` |
| 把 %1$@ 从「%2$@」移过来？ | 把 %1$@ 从“%2$@”移过来？ | Mac: `capture.keys.move.ask` |
| 移过来后「%1$@」用 %2$@，「%3$@」没有快捷键。可按 ⌘Z 撤销。 | 移过来后“%1$@”用 %2$@，“%3$@”没有快捷键。可按 ⌘Z 撤销。 | Mac: `capture.keys.move.detail` |
| 点「完成」结束 | 点“完成”结束 | Mac: `capture.voice.hint_done`; Win/Linux notch: `island.voice.hint_done` |
| 录屏需要「屏幕录制」权限 | 录屏需要“屏幕录制”权限 | Mac: `capture.record.no_permission` |
| 无法录屏，请重新授权「屏幕录制」 | 无法录屏，请重新授权“屏幕录制” | Mac: `capture.record.stale` |
| 卡片已保留 · 未找到可在后台整理的 Agent\n可在装有口喷鸡 skill 的 Agent 中说「处理我录的视频」 | 卡片已保留 · 未找到可在后台整理的 Agent\n可在装有口喷鸡 skill 的 Agent 中说“处理我录的视频” | Mac: `capture.sort.no_agent` |
| 卡片已保留 · 在 %@ 中说「处理我录的视频」即可整理 | 卡片已保留 · 在 %@ 中说“处理我录的视频”即可整理 | Mac: `capture.sort.no_agent.chat` |
| %1$@ 无法使用：%2$@。可在「设置 > 快捷键」中更改。 | %1$@ 无法使用：%2$@。可在“设置 > 快捷键”中更改。 | Mac: `capture.keys.menu_not_working` |
| 与「%1$@」互换？它改用 %2$@。 | 与“%1$@”互换？它改用 %2$@。 | Mac: `capture.keys.swap.ask_outcome` |
| 把 %1$@ 从「%2$@」移过来？它将没有快捷键。 | 把 %1$@ 从“%2$@”移过来？它将没有快捷键。 | Mac: `capture.keys.move.ask_outcome` |
| 框选文字并翻译。目标语言在「设置 > 取字与翻译」中选择。 | 框选文字并翻译。目标语言在“设置 > 取字与翻译”中选择。 | Mac: `capture.action.translate.detail` |
| 截图取字需要「屏幕录制」权限 | 截图取字需要“屏幕录制”权限 | Mac: `capture.text.no_permission` |
| 截图翻译需要「屏幕录制」权限 | 截图翻译需要“屏幕录制”权限 | Mac: `capture.text.translate_no_permission` |
| 无法读取屏幕，请重新授权「屏幕录制」 | 无法读取屏幕，请重新授权“屏幕录制” | Mac: `capture.text.stale` |
| 开启「辅助功能」权限后，卡片的备注会自动粘贴 | 开启“辅助功能”权限后，卡片的备注会自动粘贴 | Mac: `capture.card.ax_follow_up` |
| 没有匹配「%@」的卡片 | 没有匹配“%@”的卡片 | Mac: `cards.search.none` |
| 关闭，仍可在「全部事项」中找到 | 关闭，仍可在“全部事项”中找到 | Mac: `action.wontfix.hint`; Review page: `action.wontfix.hint` |
| 使用%@听写需要「辅助功能」或「输入监控」权限。 | 使用%@听写需要“辅助功能”或“输入监控”权限。 | Mac: `dictation.menu.turn_on.tip` |
| 听写的文字输入后不会保存。想保留，在「设置 → 听写」里选择保留时长。 | 听写的文字输入后不会保存。想保留，在“设置 → 听写”里选择保留时长。 | Mac: `dictation.history.empty.off_body`; Win/Linux: `dictation_page.empty.off_body` |
| 使用 Fn 时不需要（通过「辅助功能」检测）。使用其他键时需要。 | 使用 Fn 时不需要（通过“辅助功能”检测）。使用其他键时需要。 | Mac: `dictation.perm.input_monitoring.why_fn` |
| 按 Fn 时不再触发 macOS 的表情或切换输入法。需要「辅助功能」权限。 | 按 Fn 时不再触发 macOS 的表情或切换输入法。需要“辅助功能”权限。 | Mac: `dictation.fn.capture.detail` |
| macOS「按下地球仪键时」：%@ | macOS“按下地球仪键时”：%@ | Mac: `dictation.fn.usage` |
| 按 Fn 时可能同时触发此操作。建议在系统设置中设为「不执行任何操作」。 | 按 Fn 时可能同时触发此操作。建议在系统设置中设为“不执行任何操作”。 | Mac: `dictation.fn.usage.clash` |
| 已保存。可在「设置 > 听写」中更改。 | 已保存。可在“设置 > 听写”中更改。 | Mac: `dictation.style.learn.done` |
| 保留「吧、呢、啊」这类语气词；只有一句话时不加句号 | 保留“吧、呢、啊”这类语气词；只有一句话时不加句号 | Mac: `dictation.style.cat.chat.detail`; Win/Linux Settings: `dictation.style.cat.chat.detail` |
| 在「模型」里更换… | 在“模型”里更换… | Mac: `dictation.models.change`; Win/Linux Settings: `win.models.change` |
| 去「模型」下载… | 去“模型”下载… | Mac: `dictation.models.get_in_speech` |
| 「全部重跑」按这些分组显示结果 | “全部重跑”按这些分组显示结果 | Mac: `dictation.lab.scenario.tip` |
| 前往「%@」 | 前往“%@” | Mac: `home.row.open` |
| 在 Agent 中说「处理我录的视频」来整理。 | 在 Agent 中说“处理我录的视频”来整理。 | Mac: `home.recording.no_agent`; Win/Linux: `home.recording.no_agent` |
| 口喷鸡没有屏幕录制权限。请在「系统设置」中为口喷鸡打开「屏幕录制」。 | 口喷鸡没有屏幕录制权限。请在“系统设置”中为口喷鸡打开“屏幕录制”。 | Mac: `app.record.failed.permission` |
| 没有找到「%@」 | 没有找到“%@” | Mac: `main.empty.no_results` |
| %1$@ 在「%2$@」里。 | %1$@ 在“%2$@”里。 | Mac: `main.empty.id_in` |
| 「%@」状态下无法执行此操作，按 S 查看可用操作。 | “%@”状态下无法执行此操作，按 S 查看可用操作。 | Mac: `main.state.not_here` |
| 后台整理需要命令行 Agent，请在「设置 > Agent」中安装或登录。也可在装有口喷鸡 skill 的 Agent 中说「处理我录的视频」。 | 后台整理需要命令行 Agent，请在“设置 > Agent”中安装或登录。也可在装有口喷鸡 skill 的 Agent 中说“处理我录的视频”。 | Mac: `main.job.hint.no_agent`; Win/Linux: `main.job.error.no_agent` |
| 没有可在后台整理的 Agent：%@。也可在装有口喷鸡 skill 的 Agent 中说「处理我录的视频」。 | 没有可在后台整理的 Agent：%@。也可在装有口喷鸡 skill 的 Agent 中说“处理我录的视频”。 | Mac: `main.job.no_agent` |
| 把新事项移到「要做」 | 把新事项移到“要做” | Mac: `main.keys.keep.note`; Win/Linux: `main.keys.keep.note` |
| 无法写入「%@」，请选择其他文件夹。 | 无法写入“%@”，请选择其他文件夹。 | Mac: `main.bundle.error.io` |
| 移到「%@」 | 移到“%@” | Mac: `main.move.undo_name`, `main.palette.move_to` |
| 无法打开「%@」 | 无法打开“%@” | Mac: `main.open.failed` |
| 已从口喷鸡移除「%@」，文件夹及其中的事项保持不变 | 已从口喷鸡移除“%@”，文件夹及其中的事项保持不变 | Mac: `main.project.removed` |
| 选择「%@」现在所在的文件夹。 | 选择“%@”现在所在的文件夹。 | Mac: `main.missing.locate.message` |
| 那是「%1$@」的文件夹，不是「%2$@」 | 那是“%1$@”的文件夹，不是“%2$@” | Mac: `main.missing.other` |
| 无法存储到「下载」文件夹。 | 无法存储到“下载”文件夹。 | Mac: `main.toast.download_failed` |
| 已存到「下载」：%@ | 已存到“下载”：%@ | Mac: `main.toast.downloaded` |
| 可在设置的「听写」里打开。 | 可在设置的“听写”里打开。 | Mac: `main.dictation.off.detail`; Win/Linux: `dictation_page.off.detail` |
| 退出口喷鸡时停止了整理。点「重试」重新整理。 | 退出口喷鸡时停止了整理。点“重试”重新整理。 | Mac: `main.job.hint.stopped_at_quit` |
| 口喷鸡还在整理「%@」。 | 口喷鸡还在整理“%@”。 | Mac: `app.quit.organizing.title` |
| 退出会停止整理，之后可以在列表上方的「正在运行」里重试。 | 退出会停止整理，之后可以在列表上方的“正在运行”里重试。 | Mac: `app.quit.organizing.detail` |
| 「选中的事项」下的命令作用于这里。在空的输入框里按删除键可以移除。 | “选中的事项”下的命令作用于这里。在空的输入框里按删除键可以移除。 | Mac: `main.palette.chip.help` |
| 整理「%@」 | 整理“%@” | Mac: `main.job.title.organizing` |
| 已停止整理。点「重试」重新整理。 | 已停止整理。点“重试”重新整理。 | Mac: `main.job.stopped` |
| 「%2$@」里没有找到「%1$@」 | “%2$@”里没有找到“%1$@” | Mac: `main.empty.no_results_in` |
| 找不到「%@」的文件夹 | 找不到“%@”的文件夹 | Mac: `main.missing.title_named` |
| 「%@」的搜索结果 | “%@”的搜索结果 | Mac: `main.search.title` |
| 存到「%@」 | 存到“%@” | Mac: `main.new_item.into` |
| 新建事项，存到「%@」 | 新建事项，存到“%@” | Mac: `main.drop.new_item_in` |
| 加到「%@」 | 加到“%@” | Mac: `main.drop.add_to`, `main.drop.added_undo` |
| 归入「%@」 | 归入“%@” | Mac: `main.drop.file_to` |
| 已加到「%@」 · %@ | 已加到“%@” · %@ | Mac: `main.drop.added` |
| 给「%@」添加图片或文件 | 给“%@”添加图片或文件 | Mac: `main.drop.pick_message` |
| 已把 %#@n@移到「%@」 | 已把 %#@n@移到“%@” | Mac: `main.move.done.NSStringLocalizedFormatKey` |
| 这是 %@ 的 Key。%@ 已添加，可点它的「编辑…」更换 Key。 | 这是 %@ 的 Key。%@ 已添加，可点它的“编辑…”更换 Key。 | Mac: `models.key.custom` |
| 给其他网络的电脑用：在那台电脑的「添加电脑」里粘贴。10 分钟内有效。 | 给其他网络的电脑用：在那台电脑的“添加电脑”里粘贴。10 分钟内有效。 | Mac: `phone.pair.copy.tip` |
| 如果开着 VPN，请让它放行局域网流量，或先关掉试试。并在 Mac 的防火墙和「系统设置 > 隐私与安全性 > 本地网络」中允许口喷鸡。 | 如果开着 VPN，请让它放行局域网流量，或先关掉试试。并在 Mac 的防火墙和“系统设置 > 隐私与安全性 > 本地网络”中允许口喷鸡。 | Mac: `phone.tips.vpn.local` |
| 在那台电脑上打开「添加设备」，点「拷贝链接」。 | 在那台电脑上打开“添加设备”，点“拷贝链接”。 | Mac: `viewer.add.link.detail` |
| 在另一台电脑的口喷鸡里打开「添加设备」，它就会出现在这里。 | 在另一台电脑的口喷鸡里打开“添加设备”，它就会出现在这里。 | Mac: `viewer.add.nearby.empty` |
| 没看到？请在那台电脑的口喷鸡里打开「添加设备」。 | 没看到？请在那台电脑的口喷鸡里打开“添加设备”。 | Mac: `viewer.add.nearby.missing` |
| 如果 %@ 显示相同的数字，请在那台电脑上点「允许」。 | 如果 %@ 显示相同的数字，请在那台电脑上点“允许”。 | Mac: `viewer.add.check` |
| 请在 %@ 上打开「添加设备」，点「拷贝链接」，把新链接粘贴到这里。 | 请在 %@ 上打开“添加设备”，点“拷贝链接”，把新链接粘贴到这里。 | Mac: `viewer.add.new_link` |
| 在「输入监控」中允许口喷鸡之前，系统快捷键仍在本机生效。 | 在“输入监控”中允许口喷鸡之前，系统快捷键仍在本机生效。 | Mac: `viewer.release.app_only.note` |
| 正在被「%@」控制 | 正在被“%@”控制 | Mac: `remote.banner.controlling` |
| 正在被「%@」远程使用\n画面已隐藏 | 正在被“%@”远程使用\n画面已隐藏 | Mac: `remote.privacy.cover` |
| 收到「%@」发来的文件 | 收到“%@”发来的文件 | Mac: `remote.file.received.title` |
| 口喷鸡没法把备注贴在图片后面时（没有「辅助功能」权限、上面的开关关了、App 没到前台，或者拖进了访达），备注会放进剪贴板，⌘V 就能贴上。会替换剪贴板里原来的内容；点刘海下方的「撤销」可以还原。 | 口喷鸡没法把备注贴在图片后面时（没有“辅助功能”权限、上面的开关关了、App 没到前台，或者拖进了访达），备注会放进剪贴板，⌘V 就能贴上。会替换剪贴板里原来的内容；点刘海下方的“撤销”可以还原。 | Mac: `settings.general.drag_copy_note.hint` |
| 拖到「系统设置」的列表里 | 拖到“系统设置”的列表里 | Mac: `settings.perm.drag_hint` |
| 在「听写」页显示用于对比模型的测试台。 | 在“听写”页显示用于对比模型的测试台。 | Mac: `settings.general.dictation_lab.hint`; Win/Linux Settings: `settings.general.dictation_lab.hint` |
| 两种结束方式：再按一次快捷键或点「完成」（最长 10 分钟），或停顿 1.5 秒自动结束。按 Esc 取消。截图上的语音备注总是停顿即结束。 | 两种结束方式：再按一次快捷键或点“完成”（最长 10 分钟），或停顿 1.5 秒自动结束。按 Esc 取消。截图上的语音备注总是停顿即结束。 | Mac: `settings.general.voice_end_on_pause.hint`; Win/Linux Settings: `settings.general.voice_end_on_pause.hint` |
| 之后可在「设置 > 模型」中更改。 | 之后可在“设置 > 模型”中更改。 | Mac: `onboarding.models.later` |
| 在「模型」里选择。 | 在“模型”里选择。 | Mac: `settings.storage.model.footer`; Win/Linux Settings: `settings.storage.model.footer` |
| 在「模型」中选择。Hugging Face 共享缓存中的模型不会被删除。 | 在“模型”中选择。Hugging Face 共享缓存中的模型不会被删除。 | Mac: `settings.storage.model.footer_shared`; Win/Linux Settings: `settings.storage.model.footer_shared` |
| 在「听写」中管理 | 在“听写”中管理 | Mac: `settings.storage.managed_in_dictation`; Win/Linux Settings: `settings.storage.managed_in_dictation` |
| 「%@」的 1 条结果 | “%@”的 1 条结果 | Mac: `settings.search.count.one` |
| 「%2$@」的 %1$ld 条结果 | “%2$@”的 %1$ld 条结果 | Mac: `settings.search.count` |
| 打开「%@」设置 | 打开“%@”设置 | Mac: `settings.search.open_pane` |
| 没有和「%@」相关的设置 | 没有和“%@”相关的设置 | Mac: `settings.search.none.title` |
| 隐藏后，从「聚焦搜索」或「访达」再次打开口喷鸡，即可打开主窗口和设置。 | 隐藏后，从“聚焦搜索”或“访达”再次打开口喷鸡，即可打开主窗口和设置。 | Mac: `settings.general.menu_bar_icon.detail` |
| 关闭时，语音备注录到再次按下快捷键或点按「完成」为止；打开后，静音 1.5 秒自动结束。 | 关闭时，语音备注录到再次按下快捷键或点按“完成”为止；打开后，静音 1.5 秒自动结束。 | Mac: `settings.general.voice_end_on_pause.detail`; Win/Linux Settings: `settings.general.voice_end_on_pause.detail` |
| 卡片拖入聊天 App 时先放入图片，再粘贴备注。需要「辅助功能」权限。 | 卡片拖入聊天 App 时先放入图片，再粘贴备注。需要“辅助功能”权限。 | Mac: `settings.general.smart_paste.detail`; Win/Linux Settings: `settings.general.smart_paste.detail` |
| 按住 Control 点按可打开「系统设置」 | 按住 Control 点按可打开“系统设置” | Mac: `settings.kit.allow_help` |
| 选择「自动」时，录音可能上传至 %@ 识别。 | 选择“自动”时，录音可能上传至 %@ 识别。 | Mac: `settings.privacy.local_asr.off_keys` |
| 「%@」已移到废纸篓 | “%@”已移到废纸篓 | Mac: `settings.storage.trashed` |
| 无法将「%@」放回原处 | 无法将“%@”放回原处 | Mac: `settings.storage.undo_failed` |
| 无法下载语音工具。首次设置需要联网，请连接网络后点按「重试」。 | 无法下载语音工具。首次设置需要联网，请连接网络后点按“重试”。 | Mac: `onboarding.setup.blocked` |
| 语音工具安装失败。如使用代理或 VPN，请检查设置后点按「重试」。 | 语音工具安装失败。如使用代理或 VPN，请检查设置后点按“重试”。 | Mac: `onboarding.setup.blocked_error` |
| 无法更改，请在「系统设置」的「登录项」中修改。 | 无法更改，请在“系统设置”的“登录项”中修改。 | Mac: `settings.general.login_failed` |
| 快捷键可在「%@」中更改。 | 快捷键可在“%@”中更改。 | Mac: `onboarding.use.keys_note` |
| 在手机上安装口喷鸡 App 后，在「%@」页配对。 | 在手机上安装口喷鸡 App 后，在“%@”页配对。 | Mac: `onboarding.use.phone.help` |
| macOS 的地球仪键已设为「不执行任何操作」，Fn 只用来听写。 | macOS 的地球仪键已设为“不执行任何操作”，Fn 只用来听写。 | Mac: `onboarding.fn.ok` |
| 在 macOS 的对话框里点「允许」 | 在 macOS 的对话框里点“允许” | Mac: `onboarding.guide.mic_prompt` |
| 把地球仪键设为「不执行任何操作」 | 把地球仪键设为“不执行任何操作” | Mac: `onboarding.guide.fn_headline` |
| 粘贴备注需要「辅助功能」权限。 | 粘贴备注需要“辅助功能”权限。 | Mac: `settings.general.card_drag.needs_ax`; Win/Linux Settings: `settings.general.card_drag.needs_ax` |
| 已在「系统设置」里关闭。 | 已在“系统设置”里关闭。 | Mac: `settings.privacy.perm.turned_off` |
| 云端服务在「模型」中设置。整理和修复由你选择的 Agent 完成，数据处理遵循其条款。 | 云端服务在“模型”中设置。整理和修复由你选择的 Agent 完成，数据处理遵循其条款。 | Mac: `settings.privacy.local_asr.help`; Win/Linux Settings: `settings.privacy.local_asr.help` |
| 暂无你所用语言的数据。可在该行菜单中选择「实测」。 | 暂无你所用语言的数据。可在该行菜单中选择“实测”。 | Mac: `speech.lib.dash.installed`; Win/Linux Settings: `speech.lib.dash.installed` |
| 下载未完成，请重试，或在「高级」中打开镜像。 | 下载未完成，请重试，或在“高级”中打开镜像。 | Mac: `speech.download.failed`; Win/Linux Settings: `speech.download.failed` |
| 已在「隐私」里关闭 | 已在“隐私”里关闭 | Mac: `speech.cloud.off`; Win/Linux Settings: `speech.cloud.off` |
| 「自动」会根据你的 Mac（%@）、语言和已连接的服务选择模型。 | “自动”会根据你的 Mac（%@）、语言和已连接的服务选择模型。 | Mac: `speech.auto.footer` |
| 云端识别已在「隐私」中关闭 | 云端识别已在“隐私”中关闭 | Mac: `speech.cloud.check.privacy`; Win/Linux Settings: `speech.cloud.check.privacy` |
| 没有匹配「{q}」的事项 | 没有匹配“{q}”的事项 | Win/Linux: `list.empty.search` |
| 没有可在后台整理的 Agent。可在装有口喷鸡 skill 的 Agent 中说「处理我录的视频」。 | 没有可在后台整理的 Agent。可在装有口喷鸡 skill 的 Agent 中说“处理我录的视频”。 | Win/Linux: `error.no_agent`; Win/Linux tray: `error.no_agent` |
| 和「{other}」重复 | 和“{other}”重复 | Win/Linux: `settings.hotkey.duplicate` |
| Wayland 下请在系统设置里添加自定义快捷键，命令为「blurt {url}」 | Wayland 下请在系统设置里添加自定义快捷键，命令为“blurt {url}” | Win/Linux: `settings.hotkey.manual` |
| 修正听错的名字、去掉口头语、按意思加标点。需要连接云端服务（见「云端服务」）；没有时按识别原文输入。 | 修正听错的名字、去掉口头语、按意思加标点。需要连接云端服务（见“云端服务”）；没有时按识别原文输入。 | Win/Linux: `dictation.polish.hint` |
| 要换用其他按键，可在「设置 → 听写」中更改。 | 要换用其他按键，可在“设置 → 听写”中更改。 | Win/Linux: `welcome.key.change` |
| 请在 Windows 设置中开启「允许桌面应用访问你的麦克风」。 | 请在 Windows 设置中开启“允许桌面应用访问你的麦克风”。 | Win/Linux: `welcome.mic.denied_detail` |
| 之后可在「设置 → 模型」中更改。 | 之后可在“设置 → 模型”中更改。 | Win/Linux: `welcome.models.later` |
| 可在「设置 → 听写」中开启。 | 可在“设置 → 听写”中开启。 | Win/Linux: `welcome.try.off_detail` |
| 该事项已是「{a}」，请先重新打开再交给 Agent。 | 该事项已是“{a}”，请先重新打开再交给 Agent。 | Win/Linux: `main.handoff.reopen_first` |
| 没有找到「{a}」 | 没有找到“{a}” | Win/Linux: `main.empty.no_results` |
| 「{b}」里没有找到「{a}」 | “{b}”里没有找到“{a}” | Win/Linux: `main.empty.no_results_in` |
| 选择「{a}」现在所在的文件夹。 | 选择“{a}”现在所在的文件夹。 | Win/Linux: `main.missing.locate.message` |
| 这不是「{a}」的文件夹。请选择它移动或重命名后的文件夹。 | 这不是“{a}”的文件夹。请选择它移动或重命名后的文件夹。 | Win/Linux: `main.missing.not_this` |
| 无法打开「{a}」 | 无法打开“{a}” | Win/Linux: `main.open.failed` |
| 找不到「{a}」的文件夹 | 找不到“{a}”的文件夹 | Win/Linux: `main.missing.title_named` |
| 已把 {n} 条移到「{a}」 | 已把 {n} 条移到“{a}” | Win/Linux: `main.move.done_other` |
| 移到「{a}」 | 移到“{a}” | Win/Linux: `main.move.undo_name`, `main.palette.move_to` |
| 存到「{a}」 | 存到“{a}” | Win/Linux: `main.new_item.into` |
| 已从口喷鸡移除「{a}」，文件夹及其中的事项保持不变 | 已从口喷鸡移除“{a}”，文件夹及其中的事项保持不变 | Win/Linux: `main.project.removed` |
| 「{a}」的搜索结果 | “{a}”的搜索结果 | Win/Linux: `main.search.title` |
| 「{a}」状态下无法执行此操作，按 S 查看可用操作。 | “{a}”状态下无法执行此操作，按 S 查看可用操作。 | Win/Linux: `main.state.not_here` |
| 在「文件」中显示 | 在“文件”中显示 | Win/Linux: `mw.reveal.files`; Win/Linux notch: `rec.show_in_files` |
| 它在「{a}」文件夹里。这个文件夹可能被移走、改了名，或在没有连接的磁盘上。找到它就能再打开。 | 它在“{a}”文件夹里。这个文件夹可能被移走、改了名，或在没有连接的磁盘上。找到它就能再打开。 | Win/Linux: `main.item.folder_missing.detail` |
| 已把 {b} 移到「{a}」 | 已把 {b} 移到“{a}” | Win/Linux: `main.move.done_single` |
| 设备列表在主窗口的「{1}」页。 | 设备列表在主窗口的“{1}”页。 | Win/Linux: `phone.devices.lead` |
| 在「{a}」新建事项 | 在“{a}”新建事项 | Win/Linux: `main.drop.new_in` |
| 加到「{a}」 | 加到“{a}” | Win/Linux: `main.drop.add` |
| 归入「{a}」 | 归入“{a}” | Win/Linux: `main.drop.file_into` |
| 已加到「{a}」 | 已加到“{a}” | Win/Linux: `main.drop.added` |
| {n} 张卡片已归入「{a}」 | {n} 张卡片已归入“{a}” | Win/Linux: `main.drop.filed_other` |
| 前往「{a}」 | 前往“{a}” | Win/Linux: `home.row.open` |
| 没有匹配「{a}」的卡片 | 没有匹配“{a}”的卡片 | Win/Linux: `cards.search.none` |
| 将手机用作电脑的触控板、键盘和麦克风。安装手机 App 后，在「{a}」页配对。 | 将手机用作电脑的触控板、键盘和麦克风。安装手机 App 后，在“{a}”页配对。 | Win/Linux: `welcome.use.phone.detail` |
| 单独设置的：{1}（在「详细信息…」里）。 | 单独设置的：{1}（在“详细信息…”里）。 | Win/Linux Settings: `agents.organize.own` |
| 独立 App。点「连接…」安装 blurt skill 和 MCP（会先列出改动），或在它的设置中通过 Skills / MCP 导入。之后在对话中说「处理我录的视频」即可整理录屏。 | 独立 App。点“连接…”安装 blurt skill 和 MCP（会先列出改动），或在它的设置中通过 Skills / MCP 导入。之后在对话中说“处理我录的视频”即可整理录屏。 | Win/Linux Settings: `agents.state.manual.help` |
| 框选文字并翻译，语言在「取字与翻译」里设 | 框选文字并翻译，语言在“取字与翻译”里设 | Win/Linux Settings: `capture.action.translate.detail` |
|  · 可在「设置 → 快捷键」中更改 |  · 可在“设置 → 快捷键”中更改 | Win/Linux Settings: `capture.keys.change_it` |
| 与「{1}」重复，未生效 | 与“{1}”重复，未生效 | Win/Linux Settings: `capture.keys.duplicate` |
| {1} 无法使用：{2}。可在「设置 → 快捷键」中更改。 | {1} 无法使用：{2}。可在“设置 → 快捷键”中更改。 | Win/Linux Settings: `capture.keys.menu_not_working` |
| 把 {1} 从「{2}」移过来？ | 把 {1} 从“{2}”移过来？ | Win/Linux Settings: `capture.keys.move.ask` |
| 把 {1} 从「{2}」移过来？它将没有快捷键。 | 把 {1} 从“{2}”移过来？它将没有快捷键。 | Win/Linux Settings: `capture.keys.move.ask_outcome` |
| 移过来后「{1}」用 {2}，「{3}」没有快捷键。可按 Ctrl+Z 撤销。 | 移过来后“{1}”用 {2}，“{3}”没有快捷键。可按 Ctrl+Z 撤销。 | Win/Linux Settings: `capture.keys.move.detail` |
| {1} 在所有 App 中都是「{2}」，请加上 Alt 或 Ctrl | {1} 在所有 App 中都是“{2}”，请加上 Alt 或 Ctrl | Win/Linux Settings: `capture.keys.reserved` |
| {1} 在所有 App 中都是「{2}」，请选择其他组合 | {1} 在所有 App 中都是“{2}”，请选择其他组合 | Win/Linux Settings: `capture.keys.reserved_pick` |
| {1} 是「{2}」 | {1} 是“{2}” | Win/Linux Settings: `capture.keys.reserved_short` |
| 与「{1}」互换？ | 与“{1}”互换？ | Win/Linux Settings: `capture.keys.swap.ask` |
| 与「{1}」互换？它改用 {2}。 | 与“{1}”互换？它改用 {2}。 | Win/Linux Settings: `capture.keys.swap.ask_outcome` |
| 互换后「{1}」用 {2}，「{3}」用 {4}。可按 Ctrl+Z 撤销。 | 互换后“{1}”用 {2}，“{3}”用 {4}。可按 Ctrl+Z 撤销。 | Win/Linux Settings: `capture.keys.swap.detail` |
| 已保存。可在「设置 → 听写」中更改。 | 已保存。可在“设置 → 听写”中更改。 | Win/Linux Settings: `dictation.style.learn.done` |
| {1} 报了错。执行的命令在「详细信息」里。 | {1} 报了错。执行的命令在“详细信息”里。 | Win/Linux Settings: `install.row.failed.detail` |
| 这是 {1} 的 Key，请在「自定义模型」中添加。 | 这是 {1} 的 Key，请在“自定义模型”中添加。 | Win/Linux Settings: `models.key.custom` |
| 指能直接读这台电脑上文件的 Agent：Codex、WorkBuddy、QoderWork、Qoder、豆包工作、Kimi Code、Cursor、Trae 等；点「Agent 列表…」查看，也可以自己加程序。图片路径 + 备注：每张卡片是一行，先是图片路径，后面跟它的备注，Agent 按路径打开图片；拖进几张卡片，每张图都和自己的备注挨在一起。和其他 App 一样：按上面那一项来。终端始终是路径 + 备注。 | 指能直接读这台电脑上文件的 Agent：Codex、WorkBuddy、QoderWork、Qoder、豆包工作、Kimi Code、Cursor、Trae 等；点“Agent 列表…”查看，也可以自己加程序。图片路径 + 备注：每张卡片是一行，先是图片路径，后面跟它的备注，Agent 按路径打开图片；拖进几张卡片，每张图都和自己的备注挨在一起。和其他 App 一样：按上面那一项来。终端始终是路径 + 备注。 | Win/Linux Settings: `settings.general.agent_drag.hint` |
| Windows 存到「图片\屏幕截图」的截图（Win+Print Screen、截图工具）也会添加为卡片。 | Windows 存到“图片\屏幕截图”的截图（Win+Print Screen、截图工具）也会添加为卡片。 | Win/Linux Settings: `settings.general.collect.hint` |
| 口喷鸡没法把备注贴在图片后面时（没有「辅助功能」权限、上面的开关关了、App 没到前台，或者拖进了文件资源管理器），备注会放进剪贴板，Ctrl+V 就能贴上。会替换剪贴板里原来的内容；点刘海下方的「撤销」可以还原。 | 口喷鸡没法把备注贴在图片后面时（没有“辅助功能”权限、上面的开关关了、App 没到前台，或者拖进了文件资源管理器），备注会放进剪贴板，Ctrl+V 就能贴上。会替换剪贴板里原来的内容；点刘海下方的“撤销”可以还原。 | Win/Linux Settings: `settings.general.drag_copy_note.hint` |
| 关闭后，仅在录屏、听写或录语音备注时显示。未归入项目的卡片可从托盘菜单的「显示卡片」打开。 | 关闭后，仅在录屏、听写或录语音备注时显示。未归入项目的卡片可从托盘菜单的“显示卡片”打开。 | Win/Linux Settings: `settings.general.island_idle.detail` |
| 无法更改，请在 Windows 设置的「应用 > 启动」中修改。 | 无法更改，请在 Windows 设置的“应用 > 启动”中修改。 | Win/Linux Settings: `settings.general.login_failed` |
| 按住 Control 点按可打开「Windows 设置」 | 按住 Control 点按可打开“Windows 设置” | Win/Linux Settings: `settings.kit.allow_help` |
| 拖到「Windows 设置」的列表里 | 拖到“Windows 设置”的列表里 | Win/Linux Settings: `settings.perm.drag_hint` |
| 选择「自动」时，录音可能上传至 {1} 识别。 | 选择“自动”时，录音可能上传至 {1} 识别。 | Win/Linux Settings: `settings.privacy.local_asr.off_keys` |
| 已在「Windows 设置」里关闭。 | 已在“Windows 设置”里关闭。 | Win/Linux Settings: `settings.privacy.perm.turned_off` |
| 「{2}」的 {1} 条结果 | “{2}”的 {1} 条结果 | Win/Linux Settings: `settings.search.count` |
| 「{1}」的 1 条结果 | “{1}”的 1 条结果 | Win/Linux Settings: `settings.search.count.one` |
| 没有和「{1}」相关的设置 | 没有和“{1}”相关的设置 | Win/Linux Settings: `settings.search.none.title` |
| 打开「{1}」设置 | 打开“{1}”设置 | Win/Linux Settings: `settings.search.open_pane` |
| 「{1}」已移到回收站 | “{1}”已移到回收站 | Win/Linux Settings: `settings.storage.trashed` |
| 无法将「{1}」放回原处 | 无法将“{1}”放回原处 | Win/Linux Settings: `settings.storage.undo_failed` |
| 「自动」会根据你的 Mac（{1}）、语言和已连接的服务选择模型。 | “自动”会根据你的 Mac（{1}）、语言和已连接的服务选择模型。 | Win/Linux Settings: `speech.auto.footer` |
| 在 Wayland 上，请在系统键盘设置中添加运行「blurt {1}」的快捷键 | 在 Wayland 上，请在系统键盘设置中添加运行“blurt {1}”的快捷键 | Win/Linux Settings: `win.keys.manual` |
| {1} 是 Windows 的「{2}」，加上 Alt 或 Ctrl 再试 | {1} 是 Windows 的“{2}”，加上 Alt 或 Ctrl 再试 | Win/Linux Settings: `win.keys.system_named` |
| 所有内容都存在本机，语音也在本机识别。只有在「模型」里连接云端模型后，文字才会发给它。 | 所有内容都存在本机，语音也在本机识别。只有在“模型”里连接云端模型后，文字才会发给它。 | Win/Linux Settings: `win.privacy.lead` |
| 由 GNOME 管理，在「设置 › 应用 › Blurt」里更改。 | 由 GNOME 管理，在“设置 › 应用 › Blurt”里更改。 | Win/Linux Settings: `dictation.key.portal.detail` |
| 无法启动麦克风，请在 GNOME「设置 › 声音」中检查输入设备。 | 无法启动麦克风，请在 GNOME“设置 › 声音”中检查输入设备。 | Win/Linux Settings: `dictation.voiceprint.mic_failed.linux` |
| 没有允许。可以再点一次「允许…」。 | 没有允许。可以再点一次“允许…”。 | Win/Linux Settings: `screentext.allow.denied` |
| 录音会发给{1}，不再在本机识别。之后可在「听写」一行改回。 | 录音会发给{1}，不再在本机识别。之后可在“听写”一行改回。 | Win/Linux Settings: `models.speech.ask.message`, `models.speech.ask.message.linux` |
| 没有可在后台整理的 Agent 可在装有口喷鸡 skill 的 Agent 中说「处理我录的视频」 | 没有可在后台整理的 Agent 可在装有口喷鸡 skill 的 Agent 中说“处理我录的视频” | Win/Linux notch: `error.no_agent` |
| 截图和语音备注会显示在这里，使用后移到「历史」。 | 截图和语音备注会显示在这里，使用后移到“历史”。 | Win/Linux notch: `island.cards.current_empty_hint` |
| 找不到「{name}」的文件夹 · 卡片已保留 | 找不到“{name}”的文件夹 · 卡片已保留 | Win/Linux notch: `island.missing.card_kept` |
| 这不是「{name}」的文件夹 请选择「{name}」移动或重命名后的文件夹。 | 这不是“{name}”的文件夹 请选择“{name}”移动或重命名后的文件夹。 | Win/Linux notch: `island.locate.not_this` |
| 已找到「{name}」，新内容将归入此项目 | 已找到“{name}”，新内容将归入此项目 | Win/Linux notch: `island.locate.found` |
| 录屏已保存 · 未找到可在后台整理的 Agent 可在装有口喷鸡 skill 的 Agent 中说「处理我录的视频」 | 录屏已保存 · 未找到可在后台整理的 Agent 可在装有口喷鸡 skill 的 Agent 中说“处理我录的视频” | Win/Linux notch: `rec.saved_no_agent` |
| 来自「服务」菜单 | 来自“服务”菜单 | Review page: `source.type.service` |
| 要做的 {n} 条在「待处理」和所在项目里。 | 要做的 {n} 条在“待处理”和所在项目里。 | Review page: `done.body_app_todo_other` |
| 退回到「要做」，可以附一句说明给 Agent | 退回到“要做”，可以附一句说明给 Agent | Review page: `work.back.hint` |
| 选择「{name}」现在所在的文件夹。 | 选择“{name}”现在所在的文件夹。 | Win/Linux tray: `island.locate.message` |
| 在电脑上打开 Blurt 的「远程控制」页，点「添加设备…」。 | 在电脑上打开 Blurt 的“远程控制”页，点“添加设备…”。 | Android Remote: `status_unpaired`; iPhone Remote: `On your computer, open Blurt’s Remote Control page and choose Add Device.` |
| 电脑上的 Blurt 还不能按键。请打开它的「远程控制」页。 | 电脑上的 Blurt 还不能按键。请打开它的“远程控制”页。 | Android Remote: `status_control` |
| 电脑上的 Blurt 还不能读取屏幕。请打开它的「远程控制」页。 | 电脑上的 Blurt 还不能读取屏幕。请打开它的“远程控制”页。 | Android Remote: `status_screen_permission_pc` |
| 按回车或「确认并保存」，即确认文字与实际表达一致。 | 按回车或“确认并保存”，即确认文字与实际表达一致。 | Silent-dictation pilot: `reference.submitConsent` |


## D. Long-form text and lines outside the string tables

The same two swaps, nothing else (the Words toast and 这台 Mac lines are in A and above).

| Where | Lines | 复制 → 拷贝 | What reads differently |
|---|---|---|---|
| README.zh-CN.md | 33 | 5 | 点一下拷贝 · 排得和自己拷贝的一样 · 再拷贝指令给你的 Agent · **拷贝指令给 Agent** · 拷贝一行指令；every 「」 → “”, including the quoted vendor claim “about 450ms” and “[Pasted N lines]” |
| docs/guide.md, Chinese half (opened from Help and Settings → General) | 137 | 55 | Every button and toast it quotes now matches the app (“已拷贝 · ⌘V 粘贴”, “拷贝图片”, “拷贝全部 N 张卡片”, ### 5. 拷贝指令给 Agent, ──拷贝指令──▶ …); prose too (单击拷贝, 一次拷贝好几张, 就像拷贝一条图文消息). The data-folder line keeps 复制. English half: only the toast in A. |
| site/index.html (blurt.work, zh) | 15 | 9 | Heading 框一下就拷贝 · 松手，0.2 秒后已拷贝 · 指令已拷贝 · 口喷鸡拷贝一句指令 · 拷贝指令给 Agent · 可以拷贝 · the install box's 拷贝 / 已拷贝. The heading's serif subset was rebuilt (site/fonts/build.py) so 拷贝 renders in the serif. |
| site/main.js, site/en/index.html | 1 + 1 | 1 + 1 | The zh “Copied” label: 已拷贝 |
| site/support/index.html | 3 | 0 | 打开“远程控制” · 选择“添加设备” · 电脑端“远程控制”页面 |
| apps/ios/app-store/metadata.md (zh description) | 1 | 0 | 打开“远程控制”，选择“添加设备” |
| Settings → Agents setup lines (skills/blurt/scripts/agents.json, agents.py) | 6 | 0 | 打开“连接器”→“blurt”，点击“信任” · 点“信任” · 粘贴“其他 Agent…”里的配置 · 按“其他 Agent…”里的步骤设置 |
| Settings → Agents "you can say" examples (AgentsPane.swift, AgentsSettings.tsx) | code | 0 | The examples were wrapped in 「…」 in Chinese, “…” in English; now “…” in both |
| Android Remote deck labels (DeckText.kt) | 1 | 2 | Copy: 复制 → 拷贝 · Copy in Terminal: 终端里复制 → 终端里拷贝 (Duplicate stays 复制一份); the iPhone Remote's catalog has the same two |
| Windows app's dev mock (mock.ts) | 2 | 0 | The WorkBuddy lines, as agents.json |
