#!/usr/bin/env python3
"""Voice edit: a spoken instruction changes text that is already in the field (docs/design/voice-edit.md).

One implementation for the Mac, Windows and Linux apps, behind `polish.py serve`'s `edit` command. The app finds the text
and writes the answer; what the instruction means is the model's to decide. The model answers in pieces
({"replacements": [{"old", "new", "occurrence" | "all"}]}) or with the whole text ({"rewrite"}); this module asks, places
the pieces, asks once more when a piece isn't in the text, and tells the app the one span to write.

The prompt (voice_edit_prompt.txt) is Blurt Keyboard's, word for word but for "computer": its wording was tuned on that
project's cases (tests/fixtures/voice_edit.jsonl keeps the ones that hold here).
"""
from __future__ import annotations

import difflib
import json
import re
import time
import unicodedata
from pathlib import Path

import dictation_vocab as vocab
import polish_cloud

PROMPT = Path(__file__).resolve().parent / "voice_edit_prompt.txt"
KINDS = ("selection", "lastInsertion", "beforeCursor")
DEADLINE = 10.0         # seconds for both tries together
MIN_TRY = 3.0           # … and a second try isn't started with less than this left
TARGET_MAX = 6000       # characters of a target: longer ones are the app's to cut before it asks
CONTEXT_CHARS = 300     # of the field around the target, for context
WORDS_MAX = 60
PREVIEW_SHARE = 0.5     # pieces that change more than this share of the text's words are shown before they are written
PREVIEW_FLOOR = 6       # … in a text of at least this many words (the one word of a short selection is just a fix)


class Rejected(Exception):
    """An answer that can't be written as it stands; `str(e)` goes back to the model once."""

    def __init__(self, reason: str, code: str):
        super().__init__(reason)
        self.code = code


# ---------------------------------------------------------------- the request

def user_message(target: str, kind: str, instruction: str, before: str = "", after: str = "", just_said: str = "",
                 words: list[str] | None = None) -> str:
    out = []
    if words:
        out.append(f"<words>{', '.join(words)}</words>")
    if before.strip():
        out.append(f"<before>{before[-CONTEXT_CHARS:]}</before>")
    out.append(f'<target kind="{kind}">{target}</target>')
    if just_said and kind == "beforeCursor":
        out.append(f"<just_said>{just_said}</just_said>")
    if after.strip():
        out.append(f"<after>{after[:CONTEXT_CHARS]}</after>")
    out.append(f"<instruction>{instruction}</instruction>")
    return "\n".join(out)


def messages(user: str, rejected: str | None = None) -> list[dict]:
    if rejected:
        user += f"\n<rejected>Your last answer could not be used: {rejected} Answer again.</rejected>"
    return [{"role": "system", "content": PROMPT.read_text("utf-8").strip()}, {"role": "user", "content": user}]


# ---------------------------------------------------------------- the answer

def parse(answer: str) -> dict:
    """The JSON object in an answer, whatever is around it. A raw line break inside a string is read as one (DeepSeek
    Flash writes them in rewrites of text with paragraphs)."""
    s = answer.strip()
    dec = json.JSONDecoder(strict=False)
    i = s.find("{")
    while i >= 0:
        try:
            o, _ = dec.raw_decode(s, i)
        except ValueError:
            i = s.find("{", i + 1)
            continue
        if isinstance(o, dict) and ("replacements" in o or "rewrite" in o):
            return o
        i = s.find("{", i + 1)
    raise Rejected('Reply with one JSON object holding "replacements" or "rewrite".', "bad_answer")


def _splits(text: str, i: int) -> bool:
    """Whether position `i` is inside a character as a person sees it (an accent, an emoji's skin tone or joiner)."""
    if i <= 0 or i >= len(text):
        return False
    c, p = text[i], text[i - 1]
    return (unicodedata.combining(c) != 0 or c in "︎️‍" or p == "‍" or 0x1F3FB <= ord(c) <= 0x1F3FF)


def matches(old: str, text: str) -> list[int]:
    """Where `old` is in `text`, left to right, never overlapping."""
    out, i = [], text.find(old)
    while i >= 0:
        if _splits(text, i) or _splits(text, i + len(old)):
            i = text.find(old, i + 1)
            continue
        out.append(i)
        i = text.find(old, i + len(old))
    return out


def place(reps, target: str) -> list[tuple[int, int, str]]:
    """The replacements as (start, end, new) in `target`, left to right. Raises Rejected when one can't be placed."""
    if not isinstance(reps, list):
        raise Rejected('"replacements" must be a list.', "bad_answer")
    spans: set[tuple[int, int, str]] = set()
    for r in reps:
        if not isinstance(r, dict) or not isinstance(r.get("old"), str) or not isinstance(r.get("new"), str):
            raise Rejected('Every replacement needs "old" and "new" as text.', "bad_answer")
        old, new = r["old"], r["new"]
        if not old or old == new:
            continue
        at = matches(old, target)
        if r.get("all") is not True:
            n = r.get("occurrence", 1)
            n = n if isinstance(n, int) and not isinstance(n, bool) and n >= 1 else 1
            at = at[n - 1:n]
        if not at:
            raise Rejected(f'"{old}" is not in the target text. Copy "old" character for character from the target.', "not_found")
        spans |= {(i, i + len(old), new) for i in at}
    out = sorted(spans)
    for a, b in zip(out, out[1:]):
        if b[0] < a[1]:
            raise Rejected("Two replacements cover the same characters. Give each place one replacement.", "overlapping")
    return out


_WORD = re.compile(r"[぀-ヿ㐀-鿿豈-﫿]|[^\W_぀-ヿ㐀-鿿豈-﫿]+(?:['’.\-][^\W_]+)*|\S|\s+")


def _tokens(s: str) -> list[str]:
    return _WORD.findall(s)


def _is_word(t: str) -> bool:
    return any(c.isalnum() for c in t)


def changes(old: str, new: str) -> list[dict]:
    """What differs between two texts, as the words that went and the words that came."""
    a, b = _tokens(old), _tokens(new)
    out = []
    for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
        if op != "equal":
            out.append({"old": "".join(a[i1:i2]), "new": "".join(b[j1:j2])})
    return out


def brief(pairs: list[dict], most: int = 2, width: int = 16) -> list[dict]:
    """The first changes short enough for one line: “3 点 → 4 点”. A long one is cut down to the words that differ and one on each side."""
    out: list[dict] = []
    for c in pairs:
        a, b = (" ".join(c[k].split()) for k in ("old", "new"))
        if max(len(a), len(b)) > width:
            x, y, lo = _tokens(a), _tokens(b), 0
            while lo < min(len(x), len(y)) and x[lo] == y[lo]:
                lo += 1
            hi = 0
            while hi < min(len(x), len(y)) - lo and x[-1 - hi] == y[-1 - hi]:
                hi += 1
            lo, hi = max(0, lo - 1), max(0, hi - 1)
            a, b = ("".join(t[lo:len(t) - hi]).strip() for t in (x, y))
            a, b = (s if len(s) <= width else s[:width - 1].rstrip() + "…" for s in (a, b))
        if (a or b) and a != b and {"old": a, "new": b} not in out:
            out.append({"old": a, "new": b})
        if len(out) == most:
            break
    return out


def _changed_share(old: str, new: str) -> tuple[float, int]:
    total = sum(map(_is_word, _tokens(old)))
    gone = sum(_is_word(t) for c in changes(old, new) for t in _tokens(c["old"]))
    return (gone / total if total else 0.0), total


def _u16(s: str) -> int:
    return len(s.encode("utf-16-le")) // 2


def outcome(answer: dict, target: str) -> dict:
    """An answer → what the app does with it:
      {"kind": "replace" | "rewrite", "start", "end", "text", "result", "changes": [{"old", "new"}], "brief": the same, for a line}
      {"kind": "none"}: nothing in the text is what the instruction is about.
    `start` and `end` (UTF-16, as the apps count) are the one span of the target to write `text` over, the smallest that
    holds every change: one paste, one undo. "rewrite" waits for the user's yes."""
    spans: list[tuple[int, int, str]] = []
    if isinstance(answer.get("rewrite"), str) and not answer.get("replacements"):
        result, kind = answer["rewrite"], "rewrite"
        if not result.strip() and target.strip():
            raise Rejected("The rewrite is empty.", "bad_answer")
        # the text's own edges: a line break it ended with stays, one it didn't have doesn't come
        core = target.strip()
        lead = target[:len(target) - len(target.lstrip())]
        tail = target[len(lead) + len(core):]
        result = lead + result.strip() + tail
    else:
        spans = place(answer.get("replacements"), target)
        out, at = [], 0
        for s, e, new in spans:
            out += [target[at:s], new]
            at = e
        result = "".join(out) + target[at:]
        share, total = _changed_share(target, result)
        kind = "rewrite" if total >= PREVIEW_FLOOR and share > PREVIEW_SHARE else "replace"
    if result == target:
        return {"kind": "none"}
    if spans:
        lo, hi = spans[0][0], spans[-1][1]
        end = len(result) - (len(target) - hi)
        what = [{"old": target[s:e], "new": new} for s, e, new in spans]
    else:
        lo, hi, end, what = 0, len(target), len(result), changes(target, result)
    return {"kind": kind, "start": _u16(target[:lo]), "end": _u16(target[:hi]), "text": result[lo:end], "result": result,
            "changes": what, "brief": brief(what) if kind == "replace" else []}


def remembered(answer: dict, words: list[str]) -> list[str]:
    """Names the recognizer got wrong and the edit put right, less the ones already in the word list."""
    have = {w.casefold() for w in words}
    out: list[str] = []
    for w in answer.get("remember") or [] if isinstance(answer.get("remember"), list) else []:
        w = " ".join(w.split()) if isinstance(w, str) else ""
        if w and len(w) <= 40 and w.casefold() not in have and w not in out:
            out.append(w)
    return out


# ---------------------------------------------------------------- asking

def edit(req: dict) -> dict:
    """{"target", "kind", "instruction", "before", "after", "just_said", "vocab", "cloud", "timeout"} → `outcome` plus
    {"ok", "remember", "instruction", "ms", "model", "tries"}. Nothing that can be written after two tries is
    {"kind": "none", "reason"}. Raises polish_cloud.CloudError (the app says which: key, quota, offline)."""
    target, instruction = str(req.get("target") or ""), " ".join(str(req.get("instruction") or "").split())
    kind = req.get("kind") if req.get("kind") in KINDS else "beforeCursor"
    t0 = time.perf_counter()
    res = {"ok": True, "kind": "none", "instruction": instruction, "remember": [], "tries": 0, "ms": 0}
    if not target.strip() or not instruction:
        return {**res, "reason": "empty"}
    if len(target) > TARGET_MAX:
        return {**res, "reason": "too_long"}
    cfg = polish_cloud.settings(req.get("cloud"))
    listed = vocab.normalize(req.get("vocab") or [])
    near = [str(req.get(k) or "") for k in ("before", "after")]
    said = target + "\n" + instruction         # as in polish: only the words this text may need leave the computer
    words = [t["term"] for t in vocab.ranked(vocab.relevant(listed, said, "\n".join(near)), said, "\n".join(near))][:WORDS_MAX]
    user = user_message(target, kind, instruction, near[0], near[1], str(req.get("just_said") or ""), words)
    limit = min(max(float(req.get("timeout") or DEADLINE), MIN_TRY), 60.0)
    room = min(8000, max(400, int(len(target) * 2 + len(instruction) * 2) + 300))
    rejected = None
    while res["tries"] < 2:
        left = limit - (time.perf_counter() - t0)
        if rejected and left < MIN_TRY:
            break
        res["tries"] += 1
        r = polish_cloud.complete(cfg, messages(user, str(rejected) if rejected else None), left, room, json_object=True)
        try:
            answer = parse(r["text"])
            res.update(outcome(answer, target))
            if res["kind"] != "none":
                res["remember"] = remembered(answer, [t["term"] for t in listed])
            else:
                res["reason"] = "no_change"
            rejected = None
            break
        except Rejected as e:
            rejected = e
    if rejected:
        res.update(kind="none", reason=rejected.code)
    return {**res, "ms": int((time.perf_counter() - t0) * 1000), "model": cfg["provider"] + ":" + cfg["model"]}
