"""Tests for dual_asr similarity check, health gate, and diff arbitration.

  uv run --with pytest pytest tests/test_dual_asr.py -q
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "skills" / "blurt" / "scripts"))
import dual_asr as D  # noqa: E402


def test_health_gate_rejects_empty_hallucination_loop_and_mismatch():
    assert D.compare("今天开会讨论一下发布计划", "")["reject_reason"] == "empty"
    assert D.compare("今天开会讨论一下发布计划", "请不吝点赞订阅转发打赏支持")["reject_reason"] == "hallucination"
    assert D.compare("今天开会讨论一下发布计划", "今天开会 字幕由 Amara.org 提供")["reject_reason"] == "hallucination"
    loop = "这个这个" * 6
    assert D.compare("我们今天把测试环境搭好然后再发版", loop)["reject_reason"] == "repetition_loop"
    assert D.compare("我们今天把测试环境搭好然后再发版", "We will set up the test environment today")["reject_reason"] == "script_mismatch"
    assert D.compare("我们今天把测试环境搭好然后再发版并且检查一下监控指标", "我们今天")["reject_reason"] == "length_mismatch"


def test_high_agreement_keeps_agreed_words():
    r = D.compare("我们今天下午三点开会，讨论一下发布计划。", "我们今天下午三点开会讨论一下发布计划")
    assert r["accepted"] and r["agreement"] == "high" and r["similarity"] >= 0.95 and r["diffs"] == []
    hint = D.format_prompt_hint(r)
    assert "high agreement" in hint and "keep agreed words as-is" in hint


def test_compact_digits_prefers_alphanumeric_model_names():
    # Real recording case: Qwen3 wrote "RK 三五八八" and "N 一百到 N 一百五", Whisper wrote "RK3588" and "N100到N150"
    pri = "像 RK 三五八八 这种开发板，还有 N 一百到 N 一百五 的软如油"
    sec = "像 RK3588 这种开发板，还有 N100到N150 的软路由"
    r = D.compare(pri, sec, vocab=["软路由"])
    assert r["accepted"] and r["similarity"] >= 0.80
    by_sec = {d["secondary"]: d for d in r["diffs"]}
    assert by_sec["RK3588"]["prefer"] == "secondary" and by_sec["RK3588"]["reason"] == "compact digits"
    assert by_sec["N100"]["prefer"] == "secondary" and by_sec["N100"]["reason"] == "compact digits"
    assert by_sec["N150"]["prefer"] == "secondary" and by_sec["N150"]["reason"] == "compact digits"
    assert by_sec["软路由"]["prefer"] == "secondary" and "软路由" in by_sec["软路由"]["reason"]
    hint = D.format_prompt_hint(r)
    assert 'prefer "RK3588"' in hint and 'prefer "软路由"' in hint


def test_vocab_hit_prefers_primary_when_whisper_mishears_terms():
    # Real recording cases: Qwen3 got memfw / ORCA / 口喷机 / 统一内存架构 right, Whisper misheard them
    pri = "我们在 memfw 和 ORCA 里测试口喷机，利用统一内存架构做召回"
    sec = "我们在 M1MFW 和 ORC 里测试口碰基，利用统一绿团架构做照回"
    r = D.compare(pri, sec, vocab=[{"term": "memfw"}, {"term": "ORCA"}, {"term": "口喷机"}])
    assert r["accepted"] and r["agreement"] == "partial"
    by_pri = {d["primary"]: d for d in r["diffs"]}
    assert by_pri["memfw"]["prefer"] == "primary" and "memfw" in by_pri["memfw"]["reason"]
    assert by_pri["ORCA"]["prefer"] == "primary" and "ORCA" in by_pri["ORCA"]["reason"]
    assert by_pri["口喷机"]["prefer"] == "primary" and "口喷机" in by_pri["口喷机"]["reason"]


def test_short_utterance_with_single_name_diff_is_accepted():
    r = D.compare("我们用不乐来做听写", "我们用 blurt 来做听写", vocab=["Blurt"])
    assert r["accepted"]
    assert any(d["primary"] == "不乐" and d["secondary"] == "blurt" and d.get("prefer") == "secondary" for d in r["diffs"])


def test_filler_only_differences_are_ignored_in_diffs():
    r = D.compare("双路 呃 ASR 方案很好", "双路 ASR 方案很好")
    assert r["accepted"] and r["diffs"] == [] and r["agreement"] == "high"
    # Discourse-filler one-sided deletions ("就是呃", "然后", "那个") should not clutter diffs
    r2 = D.compare(
        "然后这个东西我觉得还有一个点就是呃我们现在那个口喷机能不能做双路ASR然后做相似度比对然后保证那个更加的合适",
        "还有一个点我们现在的口喷机能不能做双路SR相似度比对保证更加的合适",
    )
    assert r2["accepted"]
    assert not any(d["primary"] in ("就是呃", "然后", "那个") and d["secondary"] == "" for d in r2["diffs"])


def test_subspan_compact_digits_and_cjk_compound_context_expansion():
    # Real Take 1: "那个三五八八" vs "3588" (filler glued to spoken digits) and "软无油" vs "软路由" (no vocab needed)
    pri = "我家里那个三五八八是轻量化的三五八八S，我用来跑那个软无油的"
    sec = "我家里3588是轻量化的3588S，我用来跑那个软路由的"
    r = D.compare(pri, sec)
    assert r["accepted"]
    by_sec = {d["secondary"]: d for d in r["diffs"]}
    assert by_sec["3588"]["prefer"] == "secondary" and by_sec["3588"]["reason"] == "compact digits"
    assert by_sec["3588S"]["prefer"] == "secondary" and by_sec["3588S"]["reason"] == "compact digits"
    # Even without "软路由" in vocab, CJK context expansion shows "软无油" vs "软路由" (stopping before "的")
    assert "软路由" in by_sec and by_sec["软路由"]["primary"] == "软无油"
