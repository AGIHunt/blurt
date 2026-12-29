# /// script
# requires-python = ">=3.10"
# ///
"""Dual-ASR similarity check and diff arbitration (stdlib only, < 2 ms).

Compares a primary speech transcript against a secondary recognizer's transcript of the same audio:
  1. Health gate: rejects empty, hallucinated (Whisper silence/subtitle outros), repetition-looped,
     wrong-script, or severely mismatched secondary transcripts before they can pollute cloud polish
     or polish.py's guard allow-list.
  2. Similarity & diff extraction: aligns the two transcripts at speech-unit level (CJK characters +
     alphanumeric words), computes a digit-normalized similarity score, and extracts divergent spans
     with deterministic hints for vocabulary matches and spoken-number vs compact-digit equivalents
     (e.g. "RK 三五八八" vs "RK3588", "N 一百五" vs "N150").
  3. Prompt formatting: emits a concise hint for polish_cloud.py so the LLM preserves agreed words
     and focuses arbitration on the exact spans where the two recognizers diverged.
"""
from __future__ import annotations

import difflib
import re
from typing import Iterable

TOKEN_RE = re.compile(r"[\u4e00-\u9fff\u3400-\u4dbf]|[A-Za-z0-9]+(?:[-._/][A-Za-z0-9]+)*")
CJK_RE = re.compile(r"[\u4e00-\u9fff\u3400-\u4dbf]")
ZH_NUM_RE = re.compile(r"[零〇一二两三四五六七八九十百千万点]+")

FILLERS = frozenset({"嗯", "呃", "啊", "哦", "唉", "哎", "um", "uh", "er", "ah", "hmm"})
# Spoken discourse markers frequently omitted by one recognizer in one-sided deletions
DISCOURSE_FILLERS = ("就是说", "那个", "这个", "就是", "然后", "反正")
# Structural particles that mark phrase boundaries (do not expand CJK diff context across them)
_CJK_BOUNDARY = frozenset("的了是在和也就不都把被给跟对到比从向于着过吗呢吧啊嘛呀哇")

# Known Whisper silence/outro subtitle hallucinations (lowercased for matching).
HALLUCINATION_PHRASES = (
    "请不吝点赞",
    "订阅转发",
    "打赏支持",
    "字幕由",
    "字幕提供",
    "感谢观看",
    "谢谢收看",
    "优优独播剧场",
    "中文字幕",
    "amara.org",
    "subtitles by",
    "mbc 뉴스",
    "ご視聴ありがとう",
)

_ZH_DIGIT = {"零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9}
_ZH_UNIT = {"十": 10, "百": 100, "千": 1000, "万": 10000}

MAX_DIFFS = 8


def tokenize(text: str) -> list[str]:
    """Split text into speech units: single CJK characters and alphanumeric/identifier tokens."""
    return TOKEN_RE.findall(text or "")


def _join_tokens(tokens: list[str]) -> str:
    """Re-join speech tokens naturally (spaces between adjacent Latin/digit tokens, none around CJK)."""
    if not tokens:
        return ""
    out = [tokens[0]]
    for tok in tokens[1:]:
        prev = out[-1]
        if not CJK_RE.match(prev[-1]) and not CJK_RE.match(tok[0]):
            out.append(" ")
        out.append(tok)
    return "".join(out)


def _zh_num_to_arabic(s: str) -> str | None:
    """Convert a spoken Chinese number phrase to Arabic digits.

    Handles both digit-by-digit ("三五八八" -> "3588") and place-value ("一百五" -> "150",
    "二十七" -> "27", "三点五" -> "3.5"). Returns None if not convertible.
    """
    if not s:
        return None
    if "点" in s:
        parts = s.split("点")
        if len(parts) != 2 or not parts[0] or not parts[1]:
            return None
        left = _zh_num_to_arabic(parts[0])
        right = "".join(str(_ZH_DIGIT[c]) for c in parts[1] if c in _ZH_DIGIT)
        if left is None or len(right) != len(parts[1]):
            return None
        return f"{left}.{right}"
    # Pure digit-by-digit string (e.g. "三五八八", "零九")
    if all(c in _ZH_DIGIT for c in s):
        return "".join(str(_ZH_DIGIT[c]) for c in s)
    # Place-value number (e.g. "十", "二十七", "一百", "一百五", "两千零五")
    total = 0
    section = 0
    num = 0
    last_unit = 0
    saw_digit = False
    for ch in s:
        if ch in _ZH_DIGIT:
            num = _ZH_DIGIT[ch]
            saw_digit = True
        elif ch in _ZH_UNIT:
            unit = _ZH_UNIT[ch]
            if unit == 10000:
                section = (section + num) * unit
                total += section
                section = 0
            else:
                if not saw_digit and unit == 10:
                    num = 1
                elif not saw_digit:
                    return None
                section += num * unit
            num = 0
            saw_digit = False
            last_unit = unit
        else:
            return None
    if saw_digit:
        # Colloquial shorthand: "一百五" -> 150, "两千五" -> 2500 (when no trailing zero before last digit)
        if last_unit >= 100 and not s.endswith("零" + s[-1]) and not s.endswith("〇" + s[-1]):
            section += num * (last_unit // 10)
        else:
            section += num
    val = total + section
    return str(val)


def _normalize_spoken_numbers(text: str) -> str:
    """Replace spoken Chinese number runs with Arabic digits (for similarity & compact-digit matching)."""
    def repl(m: re.Match[str]) -> str:
        raw = m.group(0)
        # Don't turn standalone single-char "一" (often "一下", "一个") unless next to ASCII/digit
        if len(raw) == 1 and raw in ("一", "二", "两", "万"):
            start, end = m.span()
            left_ascii = start > 0 and text[start - 1].isascii() and text[start - 1].isalnum()
            right_ascii = end < len(text) and text[end].isascii() and text[end].isalnum()
            if not (left_ascii or right_ascii):
                return raw
        conv = _zh_num_to_arabic(raw)
        return conv if conv is not None else raw

    return ZH_NUM_RE.sub(repl, text)


def _compact_key(text: str) -> str:
    """Lowercased, whitespace-stripped, spoken-digit-normalized key for equivalence checks."""
    norm = _normalize_spoken_numbers(text)
    return re.sub(r"[\s\-._/]+", "", norm).lower()


def _has_arabic_digit(text: str) -> bool:
    return any("0" <= c <= "9" for c in text)


def _has_zh_digit(text: str) -> bool:
    return any(c in _ZH_DIGIT or c in _ZH_UNIT for c in text)


def _has_repetition_loop(tokens: list[str], baseline: list[str]) -> bool:
    """Detect Whisper decode loops (an n-gram repeated >= 4x consecutively, or collapsed diversity)."""
    n = len(tokens)
    if n < 8:
        return False
    for size in range(2, min(9, n // 4 + 1)):
        for i in range(0, n - size * 4 + 1):
            gram = tokens[i : i + size]
            reps = 1
            j = i + size
            while j + size <= n and tokens[j : j + size] == gram:
                reps += 1
                j += size
            if reps >= 4:
                # Only reject if primary didn't genuinely repeat the same phrase >= 3 times
                if _max_consecutive_repeats(baseline, gram) < 3:
                    return True
    if n >= 24:
        sec_div = len(set(tokens)) / n
        pri_div = len(set(baseline)) / max(1, len(baseline))
        if sec_div < 0.25 and pri_div >= 0.45:
            return True
    return False


def _max_consecutive_repeats(tokens: list[str], gram: list[str]) -> int:
    size = len(gram)
    best = 0
    i = 0
    n = len(tokens)
    while i + size <= n:
        if tokens[i : i + size] == gram:
            reps = 1
            j = i + size
            while j + size <= n and tokens[j : j + size] == gram:
                reps += 1
                j += size
            best = max(best, reps)
            i = j
        else:
            i += 1
    return best


def _extract_vocab_terms(vocab: Iterable[str | dict] | None) -> list[str]:
    if not vocab:
        return []
    out: list[str] = []
    seen: set[str] = set()
    for item in vocab:
        term = item.get("term") if isinstance(item, dict) else item
        if not isinstance(term, str):
            continue
        t = term.strip()
        if len(t) < 2:
            continue
        low = t.lower()
        if low not in seen:
            seen.add(low)
            out.append(t)
    return out


def _speech_char_len(text: str) -> int:
    return len("".join(tokenize(text)))


def check_health(primary: str, secondary: str) -> tuple[bool, str | None]:
    """Validate secondary transcript before aligning or injecting into polish."""
    pri_tokens = tokenize(primary)
    sec_tokens = tokenize(secondary)
    if not sec_tokens:
        return False, "empty"
    if not pri_tokens:
        return False, "primary_empty"

    pri_low = (primary or "").lower()
    sec_low = (secondary or "").lower()
    for phrase in HALLUCINATION_PHRASES:
        if phrase in sec_low and phrase not in pri_low:
            return False, "hallucination"

    pri_norm = [t.lower() for t in pri_tokens]
    sec_norm = [t.lower() for t in sec_tokens]
    if _has_repetition_loop(sec_norm, pri_norm):
        return False, "repetition_loop"

    # Script mismatch: predominantly CJK primary vs zero-CJK secondary (e.g. Whisper English translation)
    pri_cjk = sum(1 for t in pri_tokens if CJK_RE.match(t))
    sec_cjk = sum(1 for t in sec_tokens if CJK_RE.match(t))
    if pri_cjk >= 8 and pri_cjk / len(pri_tokens) >= 0.6 and sec_cjk == 0:
        return False, "script_mismatch"

    # Length mismatch on speech characters (immune to "三五八八" vs "3588" token count collapse)
    pri_chars = _speech_char_len(primary)
    sec_chars = _speech_char_len(secondary)
    if pri_chars >= 10:
        ratio = sec_chars / pri_chars
        if ratio < 0.40 or ratio > 2.30:
            return False, "length_mismatch"

    return True, None


def _similarity(primary: str, secondary: str) -> float:
    """Compute speech similarity (0.0-1.0) on spoken-digit-normalized units."""
    p_toks = [t.lower() for t in tokenize(_normalize_spoken_numbers(primary))]
    s_toks = [t.lower() for t in tokenize(_normalize_spoken_numbers(secondary))]
    if not p_toks or not s_toks:
        return 0.0
    # Split mixed alphanumeric runs like "rk3588" into chars only if comparing across collapsed spaces
    tok_ratio = difflib.SequenceMatcher(None, p_toks, s_toks, autojunk=False).ratio()
    p_chars = re.sub(r"[\s\-._/]+", "", "".join(p_toks))
    s_chars = re.sub(r"[\s\-._/]+", "", "".join(s_toks))
    char_ratio = difflib.SequenceMatcher(None, p_chars, s_chars, autojunk=False).ratio()
    return round(max(tok_ratio, char_ratio), 3)


def _vocab_hit_in_context(
    tokens: list[str], start: int, end: int, terms: list[str]
) -> tuple[str, int, int] | None:
    """Find the longest vocab term overlapping tokens[start:end], returning (term, tok_start, tok_end)."""
    if not terms or start >= end:
        return None
    win_start = max(0, start - 4)
    win_end = min(len(tokens), end + 4)
    # Build window string and char -> token-index mapping
    parts: list[str] = []
    spans: list[tuple[int, int]] = []
    pos = 0
    for idx in range(win_start, win_end):
        tok = tokens[idx]
        if parts and not CJK_RE.match(parts[-1][-1]) and not CJK_RE.match(tok[0]):
            parts.append(" ")
            pos += 1
        s0 = pos
        parts.append(tok)
        pos += len(tok)
        spans.append((s0, pos))
    win_str = "".join(parts)
    diff_c0 = spans[start - win_start][0]
    diff_c1 = spans[end - 1 - win_start][1]

    low = win_str.lower()
    best: tuple[str, int, int] | None = None
    for term in terms:
        t_low = term.lower()
        t_compact = re.sub(r"[\s\-._/]+", "", t_low)
        if not t_compact:
            continue
        # Search occurrences of term in window (direct or space-collapsed)
        matches: list[tuple[int, int]] = []
        if CJK_RE.search(term):
            idx = -1
            while (idx := low.find(t_low, idx + 1)) >= 0:
                matches.append((idx, idx + len(t_low)))
        else:
            pat = rf"(?<![a-z0-9]){re.escape(t_low)}(?![a-z0-9])"
            for m in re.finditer(pat, low):
                matches.append((m.start(), m.end()))
            if not matches and len(t_compact) >= 3:
                # Try matching compactly across adjacent diff tokens (e.g. "i shot" vs "iShot")
                diff_str = win_str[diff_c0:diff_c1]
                if re.sub(r"[\s\-._/]+", "", diff_str.lower()) == t_compact:
                    matches.append((diff_c0, diff_c1))
        for m0, m1 in matches:
            if m1 <= diff_c0 or m0 >= diff_c1:
                continue  # does not overlap the divergent span
            # Map char bounds back to token bounds
            ts = win_start
            te = win_end
            for k, (c0, c1) in enumerate(spans):
                if c1 > m0:
                    ts = win_start + k
                    break
            for k in range(len(spans) - 1, -1, -1):
                c0, c1 = spans[k]
                if c0 < m1:
                    te = win_start + k + 1
                    break
            if best is None or len(term) > len(best[0]):
                best = (term, ts, te)
    return best


def _is_pure_filler_span(tokens: list[str]) -> bool:
    """True when a one-sided deleted/inserted span consists solely of spoken fillers or discourse markers."""
    if not tokens:
        return True
    s = "".join(t.lower() for t in tokens)
    # Greedily strip known fillers and discourse markers
    i = 0
    n = len(s)
    pieces = sorted(list(DISCOURSE_FILLERS) + list(FILLERS), key=len, reverse=True)
    while i < n:
        matched = False
        for p in pieces:
            if s.startswith(p, i):
                i += len(p)
                matched = True
                break
        if not matched:
            return False
    return True


def _strip_edge_fillers(text: str) -> str:
    """Strip leading/trailing spoken fillers/discourse markers for sub-span compact-digit comparison."""
    s = text.strip()
    pieces = sorted(list(DISCOURSE_FILLERS) + list(FILLERS), key=len, reverse=True)
    changed = True
    while changed and s:
        changed = False
        for p in pieces:
            if s.startswith(p):
                s = s[len(p):].strip()
                changed = True
            if s.endswith(p):
                s = s[:-len(p)].strip()
                changed = True
    return s


def _compact_digit_preference(p_str: str, s_str: str) -> tuple[str, str] | None:
    """Detect spoken Chinese digits vs compact Arabic digits, even with adjacent fillers ("那个三五八八" vs "3588")."""
    for p_cand, s_cand in ((p_str, s_str), (_strip_edge_fillers(p_str), _strip_edge_fillers(s_str))):
        if not p_cand or not s_cand:
            continue
        p_key = _compact_key(p_cand)
        s_key = _compact_key(s_cand)
        if p_key and p_key == s_key:
            if _has_arabic_digit(s_cand) and not _has_arabic_digit(p_cand) and _has_zh_digit(p_cand):
                return "secondary", "compact digits"
            if _has_arabic_digit(p_cand) and not _has_arabic_digit(s_cand) and _has_zh_digit(s_cand):
                return "primary", "compact digits"
    return None


def _extract_diffs(pri_tokens: list[str], sec_tokens: list[str], terms: list[str]) -> list[dict]:
    pri_norm = [t.lower() for t in pri_tokens]
    sec_norm = [t.lower() for t in sec_tokens]
    sm = difflib.SequenceMatcher(None, pri_norm, sec_norm, autojunk=False)
    diffs: list[dict] = []
    for tag, i1, i2, j1, j2 in sm.get_opcodes():
        if tag == "equal":
            continue
        p_slice = pri_tokens[i1:i2]
        s_slice = sec_tokens[j1:j2]
        # Skip one-sided pure filler / discourse-marker insertions or deletions
        if (not p_slice and _is_pure_filler_span(s_slice)) or (not s_slice and _is_pure_filler_span(p_slice)):
            continue

        p_hit_info = _vocab_hit_in_context(pri_tokens, i1, i2, terms)
        s_hit_info = _vocab_hit_in_context(sec_tokens, j1, j2, terms)

        # Expand both sides symmetrically when a vocab hit extends into shared prefix/suffix tokens
        ei1, ei2, ej1, ej2 = i1, i2, j1, j2
        if p_hit_info and not s_hit_info:
            pre = max(0, i1 - p_hit_info[1])
            post = max(0, p_hit_info[2] - i2)
            ei1, ei2 = i1 - pre, i2 + post
            ej1, ej2 = max(0, j1 - pre), min(len(sec_tokens), j2 + post)
        elif s_hit_info and not p_hit_info:
            pre = max(0, j1 - s_hit_info[1])
            post = max(0, s_hit_info[2] - j2)
            ej1, ej2 = j1 - pre, j2 + post
            ei1, ei2 = max(0, i1 - pre), min(len(pri_tokens), i2 + post)
        elif (
            tag == "replace"
            and 1 <= len(p_slice) <= 3
            and 1 <= len(s_slice) <= 3
            and all(CJK_RE.match(t) for t in p_slice)
            and all(CJK_RE.match(t) for t in s_slice)
        ):
            # Short CJK homophone replacement: pull 1 shared non-boundary CJK char on left/right so compound words
            # stay visible (e.g. "无油" vs "路由" -> "软无油" vs "软路由")
            if (
                i1 > 0
                and j1 > 0
                and pri_tokens[i1 - 1] == sec_tokens[j1 - 1]
                and CJK_RE.match(pri_tokens[i1 - 1])
                and pri_tokens[i1 - 1] not in _CJK_BOUNDARY
            ):
                ei1 -= 1
                ej1 -= 1
            if (
                i2 < len(pri_tokens)
                and j2 < len(sec_tokens)
                and pri_tokens[i2] == sec_tokens[j2]
                and CJK_RE.match(pri_tokens[i2])
                and pri_tokens[i2] not in _CJK_BOUNDARY
            ):
                ei2 += 1
                ej2 += 1

        p_str = _join_tokens(pri_tokens[ei1:ei2])
        s_str = _join_tokens(sec_tokens[ej1:ej2])
        if p_str.lower() == s_str.lower():
            continue

        prefer: str | None = None
        reason: str | None = None

        p_hit = p_hit_info[0] if p_hit_info else None
        s_hit = s_hit_info[0] if s_hit_info else None
        if p_hit and not s_hit:
            prefer, reason = "primary", f"matches Words: {p_hit}"
        elif s_hit and not p_hit:
            prefer, reason = "secondary", f"matches Words: {s_hit}"
        elif p_str and s_str:
            if hit := _compact_digit_preference(p_str, s_str):
                prefer, reason = hit

        item: dict[str, str | None] = {"primary": p_str, "secondary": s_str}
        if prefer:
            item["prefer"] = prefer
            item["reason"] = reason
        diffs.append(item)
        if len(diffs) >= MAX_DIFFS:
            break
    return diffs


def compare(
    primary: str,
    secondary: str,
    vocab: Iterable[str | dict] | None = None,
    model: str | None = None,
) -> dict:
    """Compare primary and secondary ASR transcripts and produce arbitration metadata."""
    pri = " ".join((primary or "").split())
    sec = " ".join((secondary or "").split())
    ok, reason = check_health(pri, sec)
    if not ok:
        return {
            "accepted": False,
            "reject_reason": reason,
            "similarity": 0.0,
            "agreement": "rejected",
            "diffs": [],
            "model": model,
        }

    sim = _similarity(pri, sec)
    pri_tokens = tokenize(pri)
    sec_tokens = tokenize(sec)
    floor = 0.25 if len(pri_tokens) >= 8 else 0.15
    if sim < floor:
        return {
            "accepted": False,
            "reject_reason": "low_similarity",
            "similarity": sim,
            "agreement": "rejected",
            "diffs": [],
            "model": model,
        }

    terms = _extract_vocab_terms(vocab)
    diffs = _extract_diffs(pri_tokens, sec_tokens, terms)

    if sim >= 0.90 and len(diffs) <= 1 and not any(d.get("prefer") == "secondary" for d in diffs):
        agreement = "high"
    elif sim >= 0.55:
        agreement = "partial"
    else:
        agreement = "low"

    return {
        "accepted": True,
        "reject_reason": None,
        "similarity": sim,
        "agreement": agreement,
        "diffs": diffs,
        "model": model,
    }


def format_prompt_hint(dual: dict | None) -> str:
    """Format a compact prompt hint for polish_cloud.py from compare()'s result."""
    if not isinstance(dual, dict) or not dual.get("accepted"):
        return ""
    diffs = dual.get("diffs") or []
    sim = dual.get("similarity")
    sim_str = f"{sim:.2f}" if isinstance(sim, (int, float)) else "?"
    if dual.get("agreement") == "high" and not diffs:
        return f"Dual-ASR check: high agreement ({sim_str}) — keep agreed words as-is."
    if not diffs:
        return f"Dual-ASR check: similarity {sim_str}."
    lines = [f"Dual-ASR differences (similarity {sim_str}; keep agreed words as-is, resolve these spans):"]
    for d in diffs[:MAX_DIFFS]:
        p = d.get("primary") or "∅"
        s = d.get("secondary") or "∅"
        prefer = d.get("prefer")
        reason = d.get("reason")
        if prefer == "primary" and d.get("primary"):
            note = f' (prefer "{p}": {reason})' if reason else f' (prefer "{p}")'
        elif prefer == "secondary" and d.get("secondary"):
            note = f' (prefer "{s}": {reason})' if reason else f' (prefer "{s}")'
        else:
            note = ""
        lines.append(f'- "{p}" vs "{s}"{note}')
    return "\n".join(lines)
