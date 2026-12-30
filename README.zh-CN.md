<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="assets/peep-readme-dark.png"><img src="assets/peep-readme.png" width="132" alt="Blurt"></picture></p>
<h1 align="center">Blurt</h1>
<p align="center"><b>Agent 时代的输入法</b><br>
用语音、截图和录屏，告诉 Agent 你想要什么。本地运行，免费开源。<br>
<a href="https://blurt.work">官网</a> · <a href="README.md">English</a> · <a href="docs/guide.md#中文">使用指南</a> · <a href="https://github.com/AGIHunt/blurt/issues">Issues</a> · <a href="#交流群">微信交流群</a></p>

<p align="center"><a href="https://blurt.work/#film"><img src="assets/film-poster.jpg" width="720" alt="观看一分钟介绍视频"></a></p>
<p align="center"><sub><a href="https://blurt.work/#film">观看一分钟介绍视频</a> · <a href="https://github.com/AGIHunt/blurt/releases/latest/download/Blurt.dmg">下载 Mac 版</a></sub></p>

---

Blurt 配合你在用的 Agent，比如 Claude Code、Codex、Cursor、Claude 和 ChatGPT。它把你说的、看到的、录下的，放进 Agent 的输入框。
它不是 Agent，也不取代你的 Agent。

## 亮点

- **免费听写，在你的 Mac 上运行。** 在任意 App 中按一下 `Fn` 开始说话，再按一下结束。使用本机语音模型时，说话 1 分钟，停下后 0.39 秒完成。
  不限字数，无需账号。双击 `Fn` 可直接发送。
- **截图并说明，比打字更清楚。** 按 `⌥A` 框选屏幕，说出哪里不对，再把卡片拖进 Claude Code 或聊天窗口，图片和文字会一起放入。
- **录屏，Agent 整理成事项。** 按 `⌥R` 边操作边讲，你的 Agent 会整理成事项，每条包含截图、步骤和相关代码。每段约 2 美元，计入你的
  Agent 用量。
- **用手机控制电脑。** 手机可以用作 Mac、Windows 或 Linux 电脑的触控板、键盘和麦克风，并显示电脑屏幕，跨网络也能连接。

## 平台

| | 功能 | 获取 |
|---|---|---|
| **Mac**（macOS 13 及以上） | 下面的全部功能 | [下载](https://github.com/AGIHunt/blurt/releases/latest/download/Blurt.dmg)，已签名并经过 Apple 公证，可在 App 内更新 |
| **Windows** 10（1903 及以上）和 11 | 听写、截图、语音备注、截图取字和翻译、录屏、远程控制。润色使用云端模型。 | [Releases](https://github.com/AGIHunt/blurt/releases)，可在 App 内更新。安装包还没有签名，SmartScreen 提示时点“更多信息 → 仍要运行”。 |
| **Linux**（Ubuntu 24.04 及以上、Debian 13 及以上） | 与 Windows 相同 | [Releases](https://github.com/AGIHunt/blurt/releases) 上的 `.deb` 或 AppImage，可在 App 内更新 |
| **安卓** 8 及以上 | 远程控制 | [Releases](https://github.com/AGIHunt/blurt/releases) 上的 APK，可在 App 内更新 |
| **iPhone、iPad**（iOS 17 及以上） | 远程控制 | [App Store](https://apps.apple.com/app/blurt-remote/id6837930182) 上的 Blurt Remote。目前未在中国大陆上架，请使用其他国家或地区的 Apple 账户下载。 |

<table align="center"><tr>
<td align="center"><a href="https://apps.apple.com/app/blurt-remote/id6837930182"><img src="site/assets/qr/ios.svg" width="132" alt="二维码：在 App Store 下载 iPhone 和 iPad 版"></a><br><sub>下载 iPhone 和 iPad 版</sub></td>
<td align="center"><a href="https://blurt.work/android"><img src="site/assets/qr/android.svg" width="132" alt="二维码：下载安卓版 APK"></a><br><sub>下载安卓版</sub></td>
</tr></table>

Mac 上也可以在终端运行下面的命令，或者让你的 Agent 来运行：

```bash
curl -fsSL https://blurt.work/install.sh | sh
```

macOS 26 安装后即可听写，使用系统自带的语音识别。若要更准或离线使用，可在“设置 → 模型与 API”里下载语音模型（2.5 GB）。
macOS 13–15 上要先下载模型，或添加云端模型的 Key。本机模型需要 Apple 芯片；8 GB 的 Mac 用较小的语音模型，不在本机润色。

## 功能

| | 按键 | |
|---|---|---|
| **听写** | `Fn` | 在任意 App 里按一下开始说话，再按一下，文字打在光标处；双击会同时发送。去掉语气词、加上标点，不改写你的话。说话时双击 `⇧` 排成清单，双击 `⌘` 翻译。 |
| **截图** | `⌥A` | 框选屏幕，说一句哪里不对，也可以在图上画。截好的图会变成一张卡片，拖进 Agent、聊天窗口或终端，图和话一起进去。 |
| **语音备注** | `⌥V` | 和截图一样，只是没有图。 |
| **截图取字** | `⌥C` | 框选截图、视频、网页或终端里选不中的文字。约 0.2 秒后进入剪贴板，并粘贴到前台的 App；列表、表格和代码缩进保持原样。 |
| **截图翻译** | `⌥T` | 同样框选，翻译后粘贴或拷贝。 |
| **录屏** | `⌥R` | 边操作边讲。Agent 把录屏整理成事项，每条带截图、标出的位置、复现步骤和相关代码。逐条审核后交给 Agent，或打包发给同事。 |
| **远程控制** | | 手机可以用作电脑的触控板、键盘和麦克风，也能显示电脑屏幕。一台电脑也能控制另一台。见[下文](#远程控制)。 |

按键以 Mac 为例。Windows 上 ⌥ 对应 Alt+Shift，听写是右 Alt；Linux 上第一次使用时自己选听写键。快捷键都可以在设置里更改。

听写还有词库，手动改正的名字可以马上加入。打开“只识别我的声音”后，旁边其他人说的话不会被输入。每个 App 单独保存清单和翻译的开关。
模型可以用 macOS 自带的识别、本机模型，或者十几家服务的云端模型，比如 OpenAI、Anthropic、Gemini、DeepSeek、Kimi 和阿里云百炼。

## 配合 Agent

在“设置 → Agent”里点“连接…”，Blurt 会把 skill 和 MCP 装进你的 Agent，比如 Claude Code、Codex、Cursor、Gemini CLI、Kimi Code、
OpenCode、WorkBuddy。之后在 Agent 里说“开始 Blurt”，或者让它查你的事项。

- 审核完的事项可以拷贝成一条指令（`⌘↩`）粘贴给 Agent。Agent 通过 MCP 回报进度，你确认后事项才算完成。
- 整理录屏使用你自己 Agent 的额度，每段约 2 美元。
- Blurt 只写文件，没有 Slack、Linear、GitHub 这类连接器。要发到这些地方，请让你的 Agent 去做。

不装 App 也能用 skill：`npx skills add AGIHunt/blurt -g`。

## 远程控制

在被控的电脑上打开“远程控制 → 添加设备…”，用手机扫码，或在另一台电脑上粘贴配对链接。两边显示相同的数字时，在被控的电脑上点“允许”。

- **手机控制电脑**：iPhone、iPad、安卓手机和平板，控制 Mac、Windows 或 Linux。手机上的说话键可以在电脑上听写，和 Fn 一样；键盘按所控电脑的系统显示。
- **电脑控制电脑**：Mac、Windows、Linux 之间都可以，每台电脑一个窗口。
- **剪贴板和文件**：两个方向都能传，收到的文件放在“下载/Blurt”里。
- **锁屏**：Mac 锁屏时，可在手机上输入密码解锁。在 Windows 上打开“允许在锁屏和登录界面连接”后，可操作登录界面和 UAC 弹窗。

**怎么连上。** 在同一网络时直接连接。不在同一网络时，公共连接服务会尝试建立直连；无法直连时，改由香港的公共中转服务器转发。
这台服务器免费、多人共用，不保证可用。画质限于“省流量”，晚上可能较慢。繁忙时只有指针和按键，没有画面。
若要连接更快、更稳定，请在电脑上设置[自建中转](tools/remote-relay/README.md)。

**安全。** 只有配对过、并在电脑上点过“允许”的设备能连接。画面、按键、语音和文件端到端加密，密钥只保存在配对的两台设备上，
任何中转（包括 Blurt 的服务器）都无法读取或篡改。中转能看到两台设备的 IP 地址、连接时间和数据量，Blurt 的服务器不把这些写入磁盘。
被控的电脑会一直显示是哪台设备在控制它，随时可以断开。不要把配对二维码或链接发给别人。原理见
[remote-protocol.md](docs/design/remote-protocol.md)。

## 隐私

- 听写、截图取字和录屏转写默认在你的设备上处理。只有填了云端 Key 并打开对应功能，那部分内容才会发给你选的服务。
- 不用注册账号。
- 截图、录屏和事项存在你的文件夹里（`~/Blurt`，或项目里的 `.blurt/`）。听写历史保留 30 天，可在设置里更改，也可以不保留录音。
- 你的 Agent 整理录屏时，文字稿和几张截图会发给这个 Agent 的服务商，和你交给它的其他内容一样。
- “发送反馈”只发送你勾选的听写。只有 Blurt 的开发者能看到，14 天内删除。

更多：

- [使用指南](docs/guide.md#中文)：所有功能的说明。
- [常见问题](docs/faq.zh-CN.md)：模型和大小、费用、完整的隐私说明、与同类产品的对比。
- [SKILL.md](skills/blurt/SKILL.md)：给 Agent 读的说明。

## 交流群

使用问题、反馈和新版本消息都在微信群“Blurt 用户群”。在微信公众号“AGI Hunt”回复“blurt”即可进群。Bug 和建议也可以提 [GitHub Issue](https://github.com/AGIHunt/blurt/issues)。

<p align="center"><sub>MIT · <a href="https://github.com/AGIHunt">AGI Hunt</a> 出品</sub></p>
