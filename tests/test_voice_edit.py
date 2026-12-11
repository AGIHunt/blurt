"""Voice edit (scripts/voice_edit.py, polish.py serve's `edit`; docs/design/voice-edit.md): reading the model's answer,
placing its pieces, the span the app writes, the second try, and what goes out. A fake API on 127.0.0.1.

  uv run --with pytest pytest tests/test_voice_edit.py -q
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "skills" / "blurt" / "scripts"))
sys.path.insert(0, str(ROOT / "tests"))
import polish_cloud as C  # noqa: E402
import voice_edit as V  # noqa: E402
from test_polish_cloud import Fake  # noqa: E402


def written(target: str, o: dict) -> str:
    """The target after the app wrote the span, counting as the app does (UTF-16)."""
    b = target.encode("utf-16-le")
    return (b[:o["start"] * 2] + o["text"].encode("utf-16-le") + b[o["end"] * 2:]).decode("utf-16-le")


def test_one_span_holds_every_change():
    t = "下午三点和阿灵一起去见客户，记得提醒阿灵带合同。"
    o = V.outcome({"replacements": [{"old": "阿灵", "new": "阿玲", "all": True}]}, t)
    assert o["kind"] == "replace" and o["result"] == "下午三点和阿玲一起去见客户，记得提醒阿玲带合同。"
    assert o["changes"] == [{"old": "阿灵", "new": "阿玲"}] * 2
    assert o["text"].startswith("阿玲") and o["text"].endswith("阿玲") and written(t, o) == o["result"]


def test_offsets_count_as_the_apps_do():
    t = "生日快乐🎂🎉！晚上七点在老地方见👋"
    o = V.outcome({"replacements": [{"old": "七点", "new": "八点"}]}, t)
    assert (o["start"], o["end"]) == (11, 13) and written(t, o) == o["result"] == "生日快乐🎂🎉！晚上八点在老地方见👋"


def test_occurrence_and_overlap():
    t = "首付 3500，月供 3500，共 24 期。"
    assert V.outcome({"replacements": [{"old": "3500", "new": "3800", "occurrence": 2}]}, t)["result"] == "首付 3500，月供 3800，共 24 期。"
    with pytest.raises(V.Rejected) as e:
        V.place([{"old": "3500", "new": "1", "occurrence": 3}], t)
    assert e.value.code == "not_found"
    with pytest.raises(V.Rejected) as e:
        V.place([{"old": "月供 3500", "new": "x"}, {"old": "3500，共", "new": "y"}], t)
    assert e.value.code == "overlapping"
    # the same piece twice is one piece
    assert len(V.place([{"old": "月供", "new": "每月"}] * 2, t)) == 1


def test_never_half_an_emoji_or_an_accented_letter():
    assert V.matches("👍", "👍🏽 ok 👍") == [6]
    assert V.matches("e", "é e") == [3]


def test_rewrites_wait_and_big_pieces_count_as_one():
    t = "你到底什么时候能把文件发过来？已经拖了三天了，今天必须给我。"
    assert V.outcome({"rewrite": "方便的话，今天能把文件发给我吗？"}, t)["kind"] == "rewrite"
    o = V.outcome({"replacements": [{"old": t, "new": "今天能发文件吗？"}]}, t)
    assert o["kind"] == "rewrite", "a piece that is the whole text is a rewrite, whatever the model called it"
    # the one word of a short selection is a fix; what is put in doesn't count, only what was there
    assert V.outcome({"replacements": [{"old": "TBD", "new": "we ship on Thursday afternoon"}]}, "TBD")["kind"] == "replace"
    long = "周五我们去喜茶开个会。"
    assert V.outcome({"replacements": [{"old": "喜茶", "new": "国贸三期二楼那家星巴克，靠近电梯口、有大桌子的那家"}]}, long)["kind"] == "replace"


def test_a_rewrite_keeps_the_texts_own_edges():
    o = V.outcome({"rewrite": "Please send the invoice."}, "\nsend invoice\n")
    assert o["result"] == "\nPlease send the invoice.\n"


def test_nothing_to_change():
    assert V.outcome({"replacements": []}, "好的，明天见。") == {"kind": "none"}
    assert V.outcome({"rewrite": "好的。"}, "好的。") == {"kind": "none"}


def test_parse_takes_what_models_write():
    assert V.parse('```json\n{"replacements": []}\n```') == {"replacements": []}
    assert V.parse('Sure: {"rewrite": "一\n\n二"}')["rewrite"] == "一\n\n二", "a raw line break inside a string"
    with pytest.raises(V.Rejected):
        V.parse("I changed it.")


def test_remember_leaves_out_listed_words():
    assert V.remembered({"remember": ["阿玲", "Anker", "阿玲", 3]}, ["anker"]) == ["阿玲"]
    assert V.remembered({"remember": "阿玲"}, []) == []


@pytest.fixture
def api():
    f = Fake()
    C._no_json.clear(); C._bare.clear()
    yield f
    f.srv.shutdown()


def ask(api, **kw):
    return V.edit({"target": "明天让阿灵发报价单。", "kind": "beforeCursor", "instruction": "阿灵是王字旁那个玲",
                   "cloud": {"provider": "custom", "base_url": api.url, "model": "m", "key": "k"}, **kw})


def test_what_is_sent(api):
    api.reply = '{"replacements": [{"old": "阿灵", "new": "阿玲", "all": true}], "remember": ["阿玲"]}'
    r = ask(api, before="昨天的事。", after="好吗", just_said="发报价单。",
            vocab=[{"term": "阿玲"}, {"term": "Kubernetes"}])
    body = api.seen[0]["body"]
    user = body["messages"][1]["content"]
    assert body["response_format"] == {"type": "json_object"}
    assert '<target kind="beforeCursor">明天让阿灵发报价单。</target>' in user and "<just_said>发报价单。</just_said>" in user
    assert "<before>昨天的事。</before>" in user and "<after>好吗</after>" in user and user.endswith("<instruction>阿灵是王字旁那个玲</instruction>")
    assert "阿玲" in user and "Kubernetes" not in user, "only the words this text may need"
    assert r["ok"] and r["kind"] == "replace" and r["result"] == "明天让阿玲发报价单。" and r["tries"] == 1
    assert r["remember"] == [], "it is in the list already"


def test_a_piece_that_is_not_there_is_asked_again_once(api):
    api.reply = '{"replacements": [{"old": "阿林", "new": "阿玲"}]}'
    r = ask(api)
    assert len(api.seen) == 2 and "<rejected>" in api.seen[1]["body"]["messages"][1]["content"]
    assert r["ok"] and r["kind"] == "none" and r["reason"] == "not_found" and r["tries"] == 2


def test_no_second_try_without_time_for_it(api, monkeypatch):
    api.reply = "no json here"
    clock = iter([0.0, 0.0] + [8.0] * 20)
    monkeypatch.setattr(V.time, "perf_counter", lambda: next(clock))
    monkeypatch.setattr(C, "complete", lambda *a, **k: {"text": "no json here", "usage": {}, "ms": 1})
    r = ask(api)
    assert r["tries"] == 1 and r["reason"] == "bad_answer"


def test_json_mode_refused_costs_only_json_mode(api):
    """A service without JSON mode answers 400: sent again without that field, and polish keeps its own fields."""
    sent = []
    import urllib.error

    def send(url, body, headers, timeout):
        sent.append(dict(body))
        if "response_format" in body:
            raise urllib.error.HTTPError(url, 400, "no", {}, None)
        return {"choices": [{"message": {"content": '{"replacements": []}'}}]}

    old, C._send = C._send, send
    try:
        assert ask(api)["reason"] == "no_change" and ask(api)["reason"] == "no_change"
    finally:
        C._send = old
    assert ["response_format" in b for b in sent] == [True, False, False]
    assert all("temperature" in b for b in sent) and not C._bare


def test_errors_say_which(api):
    for status, code in ((401, "auth"), (429, "rate_limited"), (500, "server")):
        api.status = status
        with pytest.raises(C.CloudError) as e:
            ask(api)
        assert e.value.code == code
    with pytest.raises(C.CloudError) as e:
        V.edit({"target": "a b", "instruction": "x", "cloud": None})
    assert e.value.code == "config"


def test_empty_and_too_long_never_leave(api):
    assert ask(api, target="  ")["reason"] == "empty" and ask(api, instruction=" ")["reason"] == "empty"
    assert ask(api, target="字" * (V.TARGET_MAX + 1))["reason"] == "too_long"
    assert api.seen == []


def test_the_cases_are_well_formed():
    """tests/fixtures/voice_edit.jsonl (tools/voice-edit-eval.py runs them against a real model): an expected text is
    reachable and differs from the target."""
    cases = [json.loads(x) for x in (ROOT / "tests/fixtures/voice_edit.jsonl").read_text("utf-8").splitlines()]
    assert len({c["id"] for c in cases}) == len(cases) >= 90
    for c in cases:
        assert c["vars"]["target_kind"] in V.KINDS, c["id"]
        js = c["vars"].get("just_said")
        assert not js or c["vars"]["target_text"].endswith(js), c["id"]


def test_brief_says_what_changed_in_one_line():
    assert V.brief([{"old": "3 点", "new": "4 点"}]) == [{"old": "3 点", "new": "4 点"}]
    long = [{"old": "明天下午三点在二楼的会议室里开会请大家准时", "new": "明天下午四点在二楼的会议室里开会请大家准时"}]
    assert V.brief(long) == [{"old": "午三点", "new": "午四点"}]
    assert V.brief([{"old": "嗯，", "new": ""}]) == [{"old": "嗯，", "new": ""}]
    assert len(V.brief([{"old": str(i), "new": "x"} for i in range(5)])) == 2
    assert V.brief([{"old": "a", "new": "b"}] * 3) == [{"old": "a", "new": "b"}]      # the same fix in three places, once
    assert all(len(v) <= 16 for c in V.brief([{"old": "一" * 40, "new": "二" * 40}]) for v in c.values())


def test_outcome_carries_the_brief_of_a_replacement_only():
    r = V.outcome({"replacements": [{"old": "三点", "new": "四点"}]}, "明天下午三点开会，别迟到。")
    assert r["brief"] == [{"old": "三点", "new": "四点"}]
    assert V.outcome({"rewrite": "各位好。"}, "明天下午三点开会。")["brief"] == []
