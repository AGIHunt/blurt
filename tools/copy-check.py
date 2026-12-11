#!/usr/bin/env python3
"""Print every user-facing string this branch adds or changes, and fail on words docs/design/copy.md bans.

    python3 tools/copy-check.py [base]      # base defaults to origin/main

Read every printed line in both languages before sending a change (docs/design/copy.md).
Chinese quote marks are checked in every zh-Hans string, not only the changed ones: “…” (nested ‘…’), never 「」, and no space
between a quote mark and the Chinese next to it. 复制 is flagged in added zh lines: the Copy action is 拷贝, as in macOS and iOS.
"""
import json
import re
import subprocess
import sys

FILES = ["*.strings", "*.stringsdict", "*/locales/*.json", "*strings.xml", "*.xcstrings", "README*.md", "site/*.html",
         "docs/guide.md"]
# words that never belong in Blurt's UI (docs/design/copy.md); matched in added lines only. On the phones 这台 Mac names the Mac
# being shown, so PHONE_OK lifts that one there.
BANNED = ["牵线", "一键", "赋能", "丝滑", "随手", "递给", "就出字", "这台 Mac", "这台Mac",
          "seamless", "supercharge", "unleash", "magic", "go-between", "Go-between",
          "那边", "这边", "那里", "Someone at",
          "口喷"]   # the old Chinese name: the app is Blurt in every language (founder, 2026-12-11)
# product name inside a status or error line: allowed in names like 欢迎使用 Blurt, so only flagged next to these words
PHONE_OK = {"这台 Mac", "这台Mac"}
PHONE_PATHS = ("apps/ios/", "apps/android/")
PRODUCT_IN_STATUS = re.compile(r"(未经|已被|无法|不能|正在)[^\"<]{0,6}Blurt(?! ?技能| MCP| ?Remote| Test|之外)")

# zh-Hans quotes (founder, 2026-12-01, for both products): “设置”, nested ‘…’; never 「」 or 『』; no space between a quote
# mark and the Chinese next to it: 在“设置”中.
CORNER_QUOTES = re.compile(r"[「」『』]")
CJK = "[\u3000-\u303f\u3400-\u9fff\uff00-\uffef]"  # CJK punctuation, ideographs, full-width forms
SPACED_QUOTE = re.compile(rf"(?<={CJK}) [“‘]|[”’] (?={CJK})")
# the Copy action is 拷贝 (founder, 2026-12-03). 复制 stays where it means something else: Duplicate (复制一份), the
# Windows app copying its data folder (win.storage, 数据文件夹), and search keywords, which list both words so either finds
# the setting.
COPY_OK = re.compile(r"复制一份|win\.storage|数据文件夹|\.kw\.")


def zh_quote_problems(text):
    problems = []
    if CORNER_QUOTES.search(text):
        problems.append("「」 in zh-Hans: use “…” (nested ‘…’)")
    if SPACED_QUOTE.search(text):
        problems.append("space between Chinese and a quote mark: 在“设置”中")
    return problems


def zh_values(path, text):
    """Every zh-Hans string in one tracked file."""
    if path.endswith(".xcstrings"):
        def walk(node):
            if isinstance(node, dict):
                for k, v in node.items():
                    yield from ([v] if k == "value" and isinstance(v, str) else walk(v))
            elif isinstance(node, list):
                for v in node:
                    yield from walk(v)
        for key, entry in json.loads(text).get("strings", {}).items():
            yield from walk(entry.get("localizations", {}).get("zh-Hans"))
    elif path.endswith(".json"):
        yield from (v for v in json.loads(text).values() if isinstance(v, str))
    elif path.endswith(".strings"):
        yield from (m.group(1) for m in re.finditer(r'^\s*".*?"\s*=\s*"(.*)";\s*$', text, re.M))
    else:  # .stringsdict, strings.xml
        yield from re.findall(r"<string[^>]*>([^<]*)</string>", text)


def quote_problems():
    tracked = subprocess.run(["git", "ls-files", "*.xcstrings", "*zh-Hans.lproj/*.strings", "*zh-Hans.lproj/*.stringsdict",
                              "*/locales/*zh-Hans.json", "*/values-b+zh+Hans/strings.xml"],
                             capture_output=True, text=True, check=True).stdout.split()
    out = []
    for path in tracked:
        for value in zh_values(path, open(path, encoding="utf-8").read()):
            out += [f"{path}: {value}  ← {p}" for p in zh_quote_problems(value)]
    return out


def main() -> None:
    BASE = sys.argv[1] if len(sys.argv) > 1 else "origin/main"
    diff = subprocess.run(["git", "diff", "-U0", BASE, "--", *FILES], capture_output=True, text=True, check=True).stdout
    current, bad, shown = None, [], 0
    for line in diff.splitlines():
        if line.startswith("+++ "):
            current = line[6:]
            continue
        if not line.startswith("+") or line.startswith("+++"):
            continue
        text = line[1:].strip()
        if not text or text.startswith(("//", "/*", "<!--", "#")):
            continue
        if current and current.endswith("strings.xml") and "<string" not in text:
            continue
        print(f"{current}: {text}")
        shown += 1
        # the guide is long-form prose: 那里 and the like are fine there; it is checked for 复制 only
        hits = [w for w in BANNED if w in text and not (w == "口喷" and "狂喷群" in text) and current != "docs/guide.md" and not (current.startswith(PHONE_PATHS) and w in PHONE_OK)] + (["product name in status"] if PRODUCT_IN_STATUS.search(text) else [])
        if "复制" in text and not COPY_OK.search(text):
            hits.append("复制: the Copy action is 拷贝")
        if hits:
            bad.append(f"{current}: {text}  ← {', '.join(hits)}")

    print(f"\n{shown} added or changed lines against {BASE}. Read each one (docs/design/copy.md).")
    quotes = quote_problems()
    if bad:
        print("\nBanned words:\n" + "\n".join(bad))
    if quotes:
        print("\nzh-Hans quote marks (every string, not only changed ones):\n" + "\n".join(quotes))
    if bad or quotes:
        sys.exit(1)


if __name__ == "__main__":
    main()
