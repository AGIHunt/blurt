"""Cloud polish (scripts/polish_cloud.py, polish.cloud_polish; docs/design/dictation.md §Cloud polish): the request
shapes (OpenAI- and Anthropic-compatible), the errors, the guard's cloud allowance, and the fall-back to the local
model. A fake API on 127.0.0.1: nothing leaves the machine.

  uv run --with pytest pytest tests/test_polish_cloud.py -q
"""
from __future__ import annotations

import io
import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "skills" / "blurt" / "scripts"))
import polish  # noqa: E402
import polish_cloud as C  # noqa: E402


class Fake:
    """A chat API: answers `reply` (or `status`), remembers what it was sent."""

    def __init__(self):
        self.reply, self.status, self.said, self.seen = "OK", 200, "", []
        fake = self

        class H(BaseHTTPRequestHandler):
            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                fake.seen.append({"path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()}, "body": body})
                if fake.status != 200:
                    self.send_response(fake.status); self.end_headers(); self.wfile.write(fake.said.encode()); return
                if self.path.endswith("/messages"):
                    out = {"content": [{"type": "text", "text": fake.reply}], "usage": {"input_tokens": 9, "output_tokens": 3}}
                else:
                    out = {"choices": [{"message": {"content": fake.reply}}], "usage": {"prompt_tokens": 9, "completion_tokens": 3}}
                d = json.dumps(out).encode()
                self.send_response(200); self.send_header("Content-Length", str(len(d))); self.end_headers(); self.wfile.write(d)

            def log_message(self, *a):
                pass

        self.srv = HTTPServer(("127.0.0.1", 0), H)
        self.url = f"http://127.0.0.1:{self.srv.server_port}"
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()


@pytest.fixture()
def api(tmp_path, monkeypatch):
    monkeypatch.setenv("BLURT_HOME", str(tmp_path))
    f = Fake()
    yield f
    f.srv.shutdown()


def cloud(api, protocol="openai", provider="openai"):
    return {"provider": provider, "base_url": api.url + ("/v1" if protocol == "openai" else ""), "model": "m",
            "protocol": protocol, "key": "sk-test"}


def test_settings_fill_the_preset_and_need_a_key():
    s = C.settings({"provider": "deepseek", "key": "k"})
    assert (s["base_url"], s["model"], s["protocol"]) == ("https://api.deepseek.com", "deepseek-flash", "openai")
    with pytest.raises(C.CloudError) as e:
        C.settings({"provider": "deepseek"})
    assert e.value.code == "config"
    with pytest.raises(C.CloudError):
        C.settings({"provider": "openai", "key": "k"})          # no model


def test_openai_and_anthropic_requests(api):
    api.reply = "好的"
    r = C.complete(C.settings(cloud(api)), [{"role": "system", "content": "s"}, {"role": "user", "content": "u"}], 5, 50)
    assert r["text"] == "好的"
    seen = api.seen[-1]
    assert seen["path"] == "/v1/chat/completions" and seen["headers"]["authorization"] == "Bearer sk-test"
    assert seen["body"]["messages"][0]["role"] == "system"
    C.complete(C.settings(cloud(api, "anthropic", "anthropic")), [{"role": "system", "content": "s"}, {"role": "user", "content": "u"}], 5, 50)
    seen = api.seen[-1]
    assert seen["path"] == "/v1/messages" and seen["headers"]["x-api-key"] == "sk-test"
    assert seen["body"]["system"] == "s" and [m["role"] for m in seen["body"]["messages"]] == ["user"]


def test_subscription_addresses_build_the_right_url():
    # a coding plan used as a Custom Model: OpenCode Go (OpenAI-compatible) and MiniMax's Anthropic-compatible address
    def url(base, protocol):
        cfg = C.settings({"provider": "custom-" + protocol, "base_url": base, "model": "m", "protocol": protocol, "key": "k"})
        return C.request(cfg, [{"role": "user", "content": "u"}], 10)[0]
    assert url("https://opencode.ai/zen/go/v1", "openai") == "https://opencode.ai/zen/go/v1/chat/completions"
    assert url("https://api.minimax.io/anthropic", "anthropic") == "https://api.minimax.io/anthropic/v1/messages"
    assert url("https://api.minimax.io/v1", "openai") == "https://api.minimax.io/v1/chat/completions"
    assert url("https://api.anthropic.com/v1/", "anthropic") == "https://api.anthropic.com/v1/messages"


def test_errors_have_codes_and_never_the_key(api):
    api.status = 401
    r = C.check(cloud(api))
    assert r == {"ok": False, "code": "auth", "error": "HTTP 401"}
    api.status = 402                                                    # DeepSeek with no balance: the key is fine
    assert C.check(cloud(api))["code"] == "balance"
    api.status = 429
    assert C.check(cloud(api))["code"] == "rate_limited"
    r = C.check({**cloud(api), "base_url": "http://127.0.0.1:9/v1"})     # nothing listens
    assert r["code"] in ("network", "timeout") and "sk-test" not in json.dumps(r)


def test_a_custom_models_test_runs_its_own_job(api):
    # Settings → Models → Custom Model…: Save runs the job itself and saves only when its answer is there
    api.reply = "We meet at 3 pm tomorrow."
    assert C.check(cloud(api), job="translate")["ok"]
    assert C.check(cloud(api), job="polish")["ok"]
    sent = api.seen[-1]["body"]["messages"]
    assert sent[0]["role"] == "system" and C.CHECK_SPEECH in sent[-1]["content"]
    api.reply = ""                                              # thought, wrote nothing: never put on a job
    assert C.check(cloud(api), job="polish")["code"] == "empty"
    assert C.check(cloud(api))["ok"]                            # the service's own Test still takes it


def test_a_custom_models_vision_test_must_read_the_picture(api):
    api.reply = "Blurt 4721"
    assert C.check(cloud(api), job="vision")["ok"]
    part = api.seen[-1]["body"]["messages"][0]["content"][1]
    assert part["image_url"]["url"].startswith("data:image/png;base64,iVBOR")
    api.reply = "I can't see any image."
    assert C.check(cloud(api), job="vision") == {"ok": False, "code": "vision", "error": "the answer doesn't say what the picture says"}
    api.reply = "Blurt 4721"
    assert C.check(cloud(api, protocol="anthropic", provider="anthropic"), job="vision")["ok"]
    assert api.seen[-1]["body"]["messages"][0]["content"][0]["source"]["media_type"] == "image/png"
    api.status = 400                                            # a model that takes no pictures
    assert C.check(cloud(api), job="vision")["code"] == "vision"


def test_a_model_the_service_doesnt_know_says_so(api):
    api.status = 404
    assert C.check(cloud(api), job="polish")["code"] == "model"
    api.status = 400
    assert C.check(cloud(api), job="translate")["code"] == "model"
    api.status = 401
    assert C.check(cloud(api), job="translate")["code"] == "auth"


def new_api(message, code=""):
    """New API's error body (its middleware/utils.go, abortWithOpenAiMessage)."""
    return json.dumps({"error": {"message": message, "type": "new_api_error", "code": code}}, ensure_ascii=False)


@pytest.mark.parametrize("status,said,code", [
    (401, new_api("无效的令牌"), "auth"),
    (403, new_api("该令牌无权访问模型 m"), "denied"),
    (403, new_api("无权访问 vip 分组"), "denied"),
    (403, new_api("用户额度不足", "insufficient_user_quota"), "balance"),
    (403, "error code: 1010", "server"),                        # Cloudflare in front of it: not the key
    (503, new_api("当前分组 default 下对于模型 m 无可用渠道", "model_not_found"), "model"),
    (503, new_api("system disk overloaded"), "server"),
    (404, new_api("The model `m` does not exist", "model_not_found"), "model"),
    (404, json.dumps({"error": "model 'm' not found"}), "model"),                   # an error that is only a sentence
    (404, new_api("Invalid URL (POST /v1/x/chat/completions)"), "server"),
    (404, json.dumps({"detail": "Not Found"}), "server"),
    (404, "<html><title>404 Not Found</title></html>", "server"),
])
def test_a_relays_refusal_says_what_it_was(api, status, said, code):
    # issue #148: every 403 read "Invalid key", every 404 "Model ID not found"
    api.status, api.said = status, said
    r = C.check(cloud(api), job="polish")
    assert r == {"ok": False, "code": code, "error": f"HTTP {status}"}


def test_requests_dont_carry_urllibs_name(api):
    # Cloudflare's browser check answers Python-urllib/3.x with 403 "error code: 1010"
    C.check(cloud(api))
    assert api.seen[-1]["headers"]["user-agent"] == "blurt"


@pytest.mark.parametrize("tail,protocol,path", [
    ("/v1/chat/completions", "openai", "/v1/chat/completions"), ("/v1/chat/completions/", "openai", "/v1/chat/completions"),
    ("/v1/", "openai", "/v1/chat/completions"), ("/v1/messages", "anthropic", "/v1/messages")])
def test_a_whole_endpoint_pasted_as_the_address_works(api, tail, protocol, path):
    api.reply = "OK"
    assert C.check({**cloud(api, protocol=protocol), "base_url": api.url + tail}, job="polish")["ok"]
    assert api.seen[-1]["path"] == path


def test_the_curated_list_is_one_file_in_the_skill_and_on_the_site():
    # BlurtCore CloudCurated reads it (schema 1); the app fetches the site's copy at most once a day
    skill = ROOT / "skills" / "blurt" / "scripts" / "curated_models.json"
    site = ROOT / "site" / "models" / "curated.json"
    assert skill.read_bytes() == site.read_bytes()
    d = json.loads(skill.read_text(encoding="utf-8"))
    assert d["schema"] == 1 and set(d["jobs"]) == {"polish", "translate", "vision", "speech"}
    for job, opts in d["jobs"].items():
        assert 1 <= len(opts) <= 3, job
        for o in opts:
            # a speech-only service (Volcengine Speech: transcribe.py's backend) has no text preset here
            known = o["service"] in C.PRESETS or (job == "speech" and o["service"] == "volcengine-speech")
            assert known and "base_url" not in o and o["measured"] <= d["updated"], o
    # the measured best first (dictation-eval-2026-10-31.md §2.3): DeepSeek V4.1 Flash on Model Studio, then DeepSeek's own
    assert [o["model"] for o in d["jobs"]["polish"]] == ["deepseek-v4.1-flash", "deepseek-flash"]


def test_the_message_names_words_app_recent_and_continues_the_text_so_far():
    ctx = {"app": "飞书", "recent": ["这篇文章讲豆包的电脑软件。"], "dictated": "我们先把发票的部分写完，"}
    m = C.messages("然后是外卖的那个 case", ["Claude Code"], ctx, "chat")
    last = m[-1]["content"]
    assert "Words: Claude Code" in last and "App: 飞书 (a chat message" in last
    assert "Recent dictations:\n- 这篇文章讲豆包的电脑软件。" in last and last.endswith("Dictation: 然后是外卖的那个 case")
    assert m[-3]["content"] == "Dictation: 我们先把发票的部分写完，" and m[-2]["content"] == "我们先把发票的部分写完，"


def test_a_second_transcript_goes_as_also_heard_with_its_note():
    # docs/design/dictation.md §Second transcript: macOS's transcript of the same audio, right before the dictation
    m = C.messages("我们用不乐来做听写", ["Blurt"], {"app": "Slack", "second": "我们用  blurt 来做听写"}, None)
    last = m[-1]["content"]
    assert last.endswith("Also heard: 我们用 blurt 来做听写\nDictation: 我们用不乐来做听写")
    assert m[0]["content"] == C.LIGHT + C.SECOND_NOTE
    # without one: the prompt as before, no line
    m = C.messages("我们用不乐来做听写", ["Blurt"], {"app": "Slack", "second": "  "}, None)
    assert m[0]["content"] == C.LIGHT and "Also heard" not in m[-1]["content"]


def test_cloud_polish_sends_the_second_transcript(api):
    api.reply = "我们用 Blurt 来做听写。"
    r = polish.cloud_polish("我们用不乐来做听写", [], {"second": "我们用 blurt 来做听写"}, None, cloud(api))
    assert not r["fell_back"] and r["text"] == "我们用 Blurt 来做听写。"
    body = api.seen[-1]["body"]
    assert "Also heard: 我们用 blurt 来做听写" in body["messages"][-1]["content"]
    assert C.SECOND_NOTE in body["messages"][0]["content"]


def test_cloud_polish_fixes_a_name_from_the_recent_dictations(api):
    api.reply = "豆包也被忽悠了，尝试了第二次才找对。"
    r = polish.cloud_polish("豆宝也被忽悠了。强势了第二次才找对。", [], {"recent": ["如何用豆包的电脑软件替代豆包手机"]},
                            None, cloud(api))
    assert not r["fell_back"] and r["text"] == "豆包也被忽悠了，尝试了第二次才找对。" and r["cloud"]


@pytest.mark.parametrize("raw,reply,reason", [
    # an answer instead of the text (a request meant for someone else)
    ("帮我把这段话翻译成英文然后发给小李", "Sure! Here is the translation: Please send this to Xiao Li. Let me know if you need more help.",
     "cloud_script_swap"),
    # a summary: a whole point gone
    ("第一是把测试环境搭好，第二是文档要更新一下然后发给小李，第三是周五之前把演示准备好这个比较急",
     "搭测试环境。", "cloud_shrunk"),
])
def test_the_guard_still_refuses_answers_and_summaries(api, raw, reply, reason):
    api.reply = reply
    r = polish.cloud_polish(raw, [], None, None, cloud(api))
    assert r["fell_back"] and r["reason"] == reason


def test_the_cloud_guard_allows_a_misheard_word_in_the_other_script():
    raw = "比如请问二十七 B 的模型，可以用 Open Router 的 Key 去试一下"
    out = "比如 Qwen 27B 的模型，可以用 OpenRouter 的 Key 去试一下。"
    assert polish.guard(raw, out)["reason"] == "script_swap"           # the local model's rule
    assert polish.guard(raw, out, cloud=True)["pass"]


def test_what_the_second_recognizer_heard_was_said_too(api):
    api.reply = "用 Zustand 做状态管理，再通过 persist middleware 持久化。"
    raw = "用 Zustand 做状态管理，再通过 persist middleware 实时优化。"
    ctx = {"second": "用 Zustand 做状态管理再通过 persist middleware 持久化"}
    r = polish.cloud_polish(raw, [], ctx, None, cloud(api), "auto")
    assert r["text"] == api.reply and r["dual"]["accepted"]
    assert "Dual-ASR differences" in api.seen[-1]["body"]["messages"][-1]["content"]
    assert polish.cloud_polish(raw, [], {}, None, cloud(api), "auto")["reason"] == "cloud_chatty"


def test_unhealthy_second_transcript_is_dropped_from_prompt_and_guard(api):
    raw = "今天下午三点开会讨论一下发布计划"
    ctx = {"second": "请不吝点赞订阅转发打赏支持"}
    m = C.messages(raw, [], ctx, None)
    assert m[0]["content"] == C.LIGHT and "Also heard:" not in m[-1]["content"]
    # Rejected hallucination must not enter polish.py's guard allowed units either
    api.reply = "请不吝点赞订阅转发打赏支持。"
    r = polish.cloud_polish(raw, [], ctx, None, cloud(api))
    assert r["fell_back"] and r["dual"]["reject_reason"] == "hallucination"


def test_three_way_context_sends_cloud_heard_and_allows_third_units(api):
    raw = "我用来跑那个软无油的，计算效率比N一百高一些。"
    ctx = {
        "second": "我用来跑那个软无油的计算效率比N100高一些",
        "third": "我用来跑那个软路由的，计算效率比N100高一些。",
    }
    api.reply = "我用来跑那个软路由的，计算效率比 N100 高一些。"
    r = polish.cloud_polish(raw, [], ctx, None, cloud(api))
    assert not r["fell_back"] and r["text"] == api.reply
    assert r["dual"]["ways"] == 3 and r["dual"]["third_accepted"]
    sent = api.seen[-1]["body"]["messages"][-1]["content"]
    assert "Tri-ASR differences" in sent and "Cloud heard:" in sent and "Also heard:" in sent


def test_shared_homophone_fix_passes_cloud_guard(api):
    raw = "这一招应该发邮件算非常高明吧？你既然怀疑脑子用 AI，我明确告诉你，我就是用了 AI。"
    api.reply = "这一招应该发邮件算非常高明吧？你既然怀疑老子用 AI，我明确告诉你，我就是用了 AI。"
    ctx = {"second": raw, "third": raw}
    r = polish.cloud_polish(raw, [], ctx, None, cloud(api), "auto")
    assert not r["fell_back"] and "怀疑老子用 AI" in r["text"]


def test_auto_asks_for_the_layout_and_the_chat_gets_no_list(api):
    api.reply = "第一段。\n\n第二段。"
    r = polish.cloud_polish("第一段 第二段", [], {"app": "Notes"}, None, cloud(api), "auto")
    assert (r["text"], r["list"]) == (api.reply, False)
    system = api.seen[-1]["body"]["messages"][0]["content"]
    assert C.AUTO_LAYOUT in system and C.AUTO_CHAT not in system
    polish.cloud_polish("第一段 第二段", [], {}, "chat", cloud(api), "auto")
    assert C.AUTO_CHAT in api.seen[-1]["body"]["messages"][0]["content"]


def test_a_short_terminal_command_is_written_as_one(api):
    api.reply = "git status"
    r = polish.cloud_polish("Git status.", [], {"title": "app — -zsh", "before": "% "}, "terminal", cloud(api))
    assert r["text"] == "git status" and "Window: app" in api.seen[-1]["body"]["messages"][-1]["content"]
    api.reply = "git status --short"                                # an option nobody said
    assert polish.cloud_polish("Git status.", [], {}, "terminal", cloud(api))["fell_back"]


def test_a_failed_cloud_call_falls_back_to_the_local_model(api, monkeypatch):
    api.status = 500
    eng = polish.Engine()
    monkeypatch.setattr(eng, "_light", lambda *a, **k: {"ok": True, "text": "本机的", "fell_back": False, "ms": 5})
    monkeypatch.setattr(eng, "cased", lambda res, *a: res)
    r = eng.polish("我们明天下午开会讨论一下方案", terms=[], cloud=cloud(api))
    assert r["text"] == "本机的" and r["cloud_error"] == "cloud_server"


def test_a_failed_cloud_call_without_local_model_preserves_cloud_error(api, monkeypatch):
    api.status = 402
    eng = polish.Engine()
    monkeypatch.setattr(polish, "selected", lambda: None)
    text = "我们明天下午开会讨论一下方案"
    r = eng.polish(text, terms=[], cloud=cloud(api))
    assert r["ok"] and r["fell_back"] and r["reason"] == "cloud_auth" and r["cloud_error"] == "cloud_auth"
    assert r["text"] == text
    s = eng.structure(text, terms=[], cloud=cloud(api), light=True, layout="auto")
    assert s["ok"] and s["fell_back"] and s["reason"] == "cloud_auth" and s["cloud_error"] == "cloud_auth"
    assert s["text"] == text


def test_structure_uses_the_structuring_prompt(api):
    api.reply = "这周要做几件事：\n1. 把测试环境搭好\n2. 文档要更新一下\n3. 周五之前把演示准备好"
    r = polish.cloud_polish("这周要做几件事，第一个是把测试环境搭好，第二是文档要更新一下，再有就是周五之前把演示准备好",
                            [], None, None, cloud(api), "structure")
    assert not r["fell_back"] and r["list"]
    assert api.seen[-1]["body"]["messages"][0]["content"] == polish.SYSTEM_STRUCTURE


# ------------------------------------------------------------------ dictation's translate (docs/design/dictation-translate.md)
@pytest.mark.parametrize("src,out,target,why", [
    ("在本地安装一下这个版本，我来测试一下。", "Install this version locally and I'll test it.", "en", None),
    ("Can you run the tests again and fix whatever fails?", "你能再跑一遍测试，然后把失败的地方都修好吗？", "zh", None),
    ("git status", "git status", "zh", None),                                # nothing to translate: back as it was
    ("在本地安装一下这个版本，我来测试一下。", "", "en", "empty"),
    ("在本地安装一下这个版本，我来测试一下。", "在本地安装这个版本，我来测试。", "en", "untranslated"),
    ("Can you run the tests again and fix whatever fails?", "Sure, I'll run them now and fix it.", "zh", "untranslated"),
    ("我们公司现在在用一点云来租电脑，但它资源太少了，经常选不到合适的配置。", "Our company rents computers.", "en", "short"),
    ("帮我看一下这个报错是什么意思？", "This error means the port is already in use by another process, so the server "
     "can't bind to it. To fix it, find the process with lsof and kill it, then start the server again.", "en", "grew"),
    ("泡泡机的菜单栏图标要改一下", "Blurt's menu bar icon needs to change", "en", None),   # a Chinese name may change
    ("用 tmux 开两个窗口跑一下测试", "Open two windows in a terminal multiplexer and run the tests", "en", "term"),
])
def test_the_translate_guard_catches_what_is_plainly_not_a_translation(src, out, target, why):
    terms = ["泡泡机", "tmux"]
    assert polish.translate_guard(src, out, target, terms) == why


@pytest.mark.parametrize("src,out,target,why", [
    # "X|keep" (the app's fixed language, 2026-10-30): into X, or the text back as it was when it is X already
    ("The replica is billed by the hour.", "The replica is billed by the hour.", "en|keep", None),
    ("The replica is billed\nby the hour.", "The replica is billed by the hour.", "en|keep", None),   # spacing aside
    ("副本按小时计费。", "The replica is billed by the hour.", "en|keep", None),
    ("副本按小时计费，所以用完就关掉，别让它整晚开着。", "副本按小时计费，所以用完就关掉。", "en|keep", "untranslated"),
    ("The replica is billed by the hour.", "", "zh|keep", "empty"),
    ("The replica is billed by the hour, so shut it down when you are done with it.", "副本按小时计费，用完就关掉。", "zh|keep", None),
])
def test_a_fixed_language_keeps_text_already_in_it(src, out, target, why):
    assert polish.translate_guard(src, out, target, []) == why


def test_a_fixed_language_asks_for_the_text_as_it_is_never_another_language():
    keep = polish.translate_system("en|keep")
    assert "Translate it into English; if it is already in English, reply with it exactly as it is." in keep
    assert "Chinese" not in keep                     # v1.0.6's "X|home" sent English text into the user's Chinese
    # v1.0.6's form is still understood
    assert "translate it into Simplified Chinese" in polish.translate_system("en|zh")
    assert polish.translate_system("ja|keep").startswith("You translate") and "into Japanese" in polish.translate_system("ja|keep")


def test_auto_names_the_users_pair_global_first():
    # "auto:H|O" (2026-10-30): text in the user's own language into the other one, anything else into theirs
    ja = polish.translate_system("auto:ja|en")
    assert "If the text is mostly Japanese, translate it into English; otherwise translate it into Japanese." in ja
    assert "Chinese" not in ja
    en = polish.translate_system("auto:en|de")
    assert "If the text is mostly English, translate it into German; otherwise translate it into English." in en
    # the old "auto" (an app before 2026-10-30) is still Chinese ↔ English
    assert "mostly Simplified Chinese, translate it into English" in polish.translate_system("auto")
    assert polish.auto_pair("auto:ja|en") == ("ja", "en") and polish.auto_pair("auto") == ("zh", "en")
    assert polish.auto_pair("en|keep") is None and polish.auto_pair("auto:ja|") is None
    # the guard checks only the plain failures, as for "auto"
    assert polish.translate_guard("お疲れさまです。明日の会議は十時からです。", "Good work today. Tomorrow's meeting starts at ten.",
                                  "auto:ja|en") is None
    assert polish.translate_guard("お疲れさまです。", "", "auto:ja|en") == "empty"


def test_screen_translate_sends_the_fixed_language_as_asked(api):
    api.reply = "The replica is billed by the hour."
    r = polish.Engine().translate("The replica is billed by the hour.", "en|keep", cloud=cloud(api))
    assert r["text"] == "The replica is billed by the hour."
    assert "reply with it exactly as it is" in api.seen[-1]["body"]["messages"][0]["content"]


def test_dictation_sends_its_words_and_says_it_was_spoken(api):
    api.reply = "Blurt's menu bar icon needs to change"
    r = polish.Engine().translate("泡泡机的菜单栏图标要改一下", "en", cloud=cloud(api), terms=[{"term": "泡泡机"}, {"term": "tmux"}],
                                  spoken=True, check=True)
    assert r["text"] == "Blurt's menu bar icon needs to change" and not r["fell_back"]
    sys_, user = api.seen[-1]["body"]["messages"]
    assert user["content"] == "Words: 泡泡机\nText: 泡泡机的菜单栏图标要改一下"      # only the words in it
    assert "Words:" in sys_["content"] and "hesitations" in sys_["content"]
    # ⌥⇧T's prompt is untouched: no Words line, no hesitations
    assert polish.translate_messages("x", "auto") == [{"role": "system", "content": polish.translate_system("auto")},
                                                      {"role": "user", "content": "x"}]
    assert "Words:" not in polish.translate_system("auto") and "hesitations" not in polish.translate_system("auto")


def test_a_refused_cloud_translation_asks_the_local_model(api, monkeypatch):
    api.reply = "在本地安装这个版本"                                       # the same language back
    eng = polish.Engine()
    monkeypatch.setattr(eng, "_ready", lambda res, m: res.update(model="gemma"))
    monkeypatch.setattr(eng, "on_model_thread", lambda fn, *a: ("Install this version locally and I'll test it.", False))
    r = eng.translate("在本地安装一下这个版本，我来测试一下。", "en", cloud=cloud(api), spoken=True, check=True)
    assert r["text"].startswith("Install") and r["cloud_error"] == "refused_untranslated" and not r["fell_back"]


def test_no_cloud_and_no_local_model_types_the_text_as_said(api, monkeypatch):
    api.status = 401
    eng = polish.Engine()
    monkeypatch.setattr(polish, "selected", lambda: None)
    r = eng.translate("在本地安装一下这个版本，我来测试一下。", "en", cloud=cloud(api), check=True)
    assert r["fell_back"] and r["reason"] == "auth" and r["text"] == "在本地安装一下这个版本，我来测试一下。"
    r = eng.translate("在本地安装一下这个版本，我来测试一下。", "en", check=True)
    assert r["fell_back"] and r["reason"] == "model_missing"
    with pytest.raises(polish.Fail):                                       # ⌥⇧T still says what failed
        eng.translate("在本地安装一下这个版本", "en")


# Settings → Models → Cloud services (2026-10-31): every preset speaks one of the two protocols; the fields that differ
# by service, and the one retry without them when a model refuses one.

@pytest.mark.parametrize("base, field, value", [
    ("https://api.deepseek.com", "thinking", {"type": "disabled"}),
    ("https://dashscope-intl.aliyuncs.com/compatible-mode/v1", "enable_thinking", False),
    ("https://ark.cn-beijing.volces.com/api/v3", "thinking", {"type": "disabled"}),
    ("https://open.bigmodel.cn/api/paas/v4", "thinking", {"type": "disabled"}),
    ("https://api.z.ai/api/paas/v4", "thinking", {"type": "disabled"}),
    ("https://api.xiaomimimo.com/v1", "thinking", {"type": "disabled"}),
    ("https://openrouter.ai/api/v1", "reasoning", {"enabled": False}),
])
def test_thinking_is_turned_off_where_the_service_allows_it(base, field, value):
    url, body, _ = C.request({"base_url": base, "model": "m", "protocol": "openai", "key": "k"}, [], 50)
    assert url == base + "/chat/completions" and body[field] == value and body["max_tokens"] == 50


@pytest.mark.parametrize("provider, field, value", [
    ("deepseek", "thinking", {"type": "disabled"}),
    ("dashscope", "enable_thinking", False),
    ("volcengine", "thinking", {"type": "disabled"}),
    ("zhipu", "thinking", {"type": "disabled"}),
    ("xiaomi", "thinking", {"type": "disabled"}),
    ("openrouter", "reasoning", {"enabled": False}),
])
def test_thinking_is_turned_off_for_presets_on_custom_relay_urls(provider, field, value):
    cfg = {"provider": provider, "base_url": "https://relay.example.com/v1", "model": "m", "protocol": "openai", "key": "k"}
    url, body, _ = C.request(cfg, [], 50)
    assert url == "https://relay.example.com/v1/chat/completions" and body[field] == value
    # host match still takes precedence when a custom host isn't used
    _, host_body, _ = C.request({**cfg, "base_url": "https://dashscope.aliyuncs.com/compatible-mode/v1"}, [], 50)
    assert host_body["enable_thinking"] is False and ("thinking" not in host_body)
    # a preset pointed at this computer gets the local servers' fields, not the preset's as well
    _, local_body, _ = C.request({**cfg, "base_url": "http://localhost:8080/v1"}, [], 50)
    assert local_body["reasoning_effort"] == "none" and "thinking" not in local_body and "enable_thinking" not in local_body


def test_openai_and_fixed_temperature_services_get_no_temperature():
    _, body, _ = C.request({"base_url": "https://api.openai.com/v1", "model": "m", "protocol": "openai", "key": "k"}, [], 50)
    assert "temperature" not in body and body["max_completion_tokens"] == 50 and "max_tokens" not in body
    for base in ("https://api.moonshot.ai/v1", "https://api.minimax.io/v1"):
        _, body, _ = C.request({"base_url": base, "model": "m", "protocol": "openai", "key": "k"}, [], 50)
        assert "temperature" not in body
    _, body, h = C.request({"base_url": "https://api.anthropic.com", "model": "m", "protocol": "anthropic", "key": "k"}, [], 50)
    assert "temperature" not in body and h["x-api-key"] == "k"


@pytest.mark.parametrize("code", [400, 422])
def test_a_refused_field_is_dropped_once_and_remembered(api, code):
    calls = []
    orig = C._send

    def send(url, body, headers, timeout):
        calls.append(dict(body))
        if "temperature" in body:
            raise C.urllib.error.HTTPError(url, code, "bad", {}, None)
        return orig(url, body, headers, timeout)
    C._send = send
    try:
        cfg = C.settings(cloud(api))
        assert C.complete(cfg, [{"role": "user", "content": "u"}], 5, 50)["text"] == "OK"
        assert "temperature" in calls[0] and "temperature" not in calls[1]
        C.complete(cfg, [{"role": "user", "content": "u"}], 5, 50)
        assert len(calls) == 3 and "temperature" not in calls[2]          # remembered: one request
    finally:
        C._send = orig
        C._bare.clear()


def test_a_relay_that_refuses_the_thinking_field_with_422_still_answers(monkeypatch):
    calls = []

    def send(url, body, headers, timeout):
        calls.append(dict(body))
        if "thinking" in body or "response_format" in body:
            raise C.urllib.error.HTTPError(url, 422, "extra fields not permitted", {}, None)
        return {"choices": [{"message": {"content": "OK"}}]}
    monkeypatch.setattr(C, "_send", send)
    monkeypatch.setattr(C, "_bare", set())
    monkeypatch.setattr(C, "_no_json", set())
    cfg = {"provider": "deepseek", "base_url": "https://relay.example.com/v1", "model": "m", "protocol": "openai", "key": "k"}
    assert C.complete(cfg, [{"role": "user", "content": "u"}], 5, 50, json_object=True)["text"] == "OK"
    # JSON mode is given up first, then the optional fields; the last one has neither
    assert [("response_format" in b, "thinking" in b) for b in calls] == [(True, True), (False, True), (False, False)]


def test_a_second_refusal_says_what_was_wrong_and_drops_nothing_for_good(monkeypatch):
    def send(url, body, headers, timeout):
        first = "temperature" in body
        raise C.urllib.error.HTTPError(url, 422 if first else 401, "refused", {}, io.BytesIO(b"{}"))
    monkeypatch.setattr(C, "_send", send)
    monkeypatch.setattr(C, "_bare", set())
    cfg = {"provider": "deepseek", "base_url": "https://relay.example.com/v1", "model": "m", "protocol": "openai", "key": "k"}
    with pytest.raises(C.CloudError) as e:
        C.complete(cfg, [{"role": "user", "content": "u"}], 5, 50)
    assert e.value.code == "auth"           # the second answer's, not the first one's
    assert not C._bare                      # the fields weren't what was wrong: the next request has them


def test_check_counts_an_answer_that_only_thought(api):
    api.reply = ""
    assert C.check(cloud(api))["ok"] is True
    with pytest.raises(C.CloudError):
        C.complete(C.settings(cloud(api)), [{"role": "user", "content": "u"}], 5, 50)


def test_a_key_no_header_can_carry_is_an_auth_failure_that_never_shows_the_key(api):
    # the founder's key ended in two "ç" as ⌥C types them: c + U+0327, which no header can carry
    r = C.check({**cloud(api), "key": "sk-test" + "c\u0327" * 2})
    assert r["ok"] is False and r["code"] == "auth" and "sk-test" not in json.dumps(r)


def test_a_server_without_a_model_waits_for_the_service_beside_its_loop(api, tmp_path, monkeypatch):
    """Windows, Linux, an Intel Mac: the polish server only passes on what a service answers. While it waits, it answers the
    app's ping (a server that doesn't is taken for a stuck one) and asks for another text (a long dictation's part, then its
    end)."""
    import socket
    import time
    gate = threading.Event()
    post = api.srv.RequestHandlerClass.do_POST

    def slow(self):
        gate.wait(10)
        post(self)
    monkeypatch.setattr(api.srv.RequestHandlerClass, "do_POST", slow)
    monkeypatch.setattr(api.srv, "process_request", lambda r, a: threading.Thread(
        target=lambda: (api.srv.finish_request(r, a), api.srv.shutdown_request(r)), daemon=True).start())
    api.reply = "把登录页的按钮改成紫色。"
    monkeypatch.setattr(polish, "RUN_DIR", tmp_path / "run")
    monkeypatch.setattr(polish, "SERVE_FILE", tmp_path / "run" / "polish-serve.json")
    monkeypatch.setattr(polish, "supported", lambda: False)
    a = polish.argparse.Namespace(model_id=None, priority="normal", parent=None, preload=False, idle=600.0, exit_after=600.0)
    server = threading.Thread(target=polish.cmd_serve, args=(a,), daemon=True)
    server.start()
    until = time.time() + 10
    while not polish.SERVE_FILE.exists() and time.time() < until:
        time.sleep(0.02)
    info = json.loads(polish.SERVE_FILE.read_text())

    def send(req):
        c = socket.create_connection(("127.0.0.1", info["port"]), timeout=10)
        c.sendall((json.dumps({"token": info["token"], **req}) + "\n").encode())
        return c

    def answer(c):
        with c, c.makefile() as f:
            return json.loads(f.readline())
    req = {"cmd": "structure", "text": "嗯把登录页的那个按钮改成紫色", "light": True, "layout": "auto", "local_fallback": False,
           "cloud": cloud(api), "vocab": []}
    first, second = send(req), send({**req, "cmd": "polish"})
    t0 = time.time()
    assert answer(send({"cmd": "ping"}))["ok"] and time.time() - t0 < 2
    gate.set()
    r = answer(first)
    assert (r["text"], r["layout"], r["fell_back"]) == (api.reply, "auto", False)
    assert answer(second)["text"] == api.reply
    assert answer(send({"cmd": "exit"}))["ok"]
    server.join(5)
    assert not server.is_alive()


def test_memory_pressure_exit_keeps_a_cloud_only_polish_server(tmp_path, monkeypatch):
    """MemoryPressure asks idle servers to give back 1–4 GB of MLX weights; a server holding no local model stays up."""
    import socket
    import threading
    import time

    monkeypatch.setattr(polish, "RUN_DIR", tmp_path / "run")
    monkeypatch.setattr(polish, "SERVE_FILE", tmp_path / "run" / "polish-serve.json")
    monkeypatch.setattr(polish, "supported", lambda: False)
    a = polish.argparse.Namespace(model_id=None, priority="normal", parent=None, preload=False, idle=600.0, exit_after=600.0)
    server = threading.Thread(target=polish.cmd_serve, args=(a,), daemon=True)
    server.start()
    until = time.time() + 10
    while not polish.SERVE_FILE.exists() and time.time() < until:
        time.sleep(0.02)
    info = json.loads(polish.SERVE_FILE.read_text())

    def call(req):
        with socket.create_connection(("127.0.0.1", info["port"]), timeout=5) as c:
            c.sendall((json.dumps({"token": info["token"], **req}) + "\n").encode())
            with c.makefile() as f:
                return json.loads(f.readline())

    kept = call({"cmd": "exit", "reason": "memory_pressure"})
    assert (kept["ok"], kept.get("ended")) == (True, False)
    assert call({"cmd": "ping"})["ok"] is True

    ended = call({"cmd": "exit"})
    assert (ended["ok"], ended.get("ended")) == (True, True)
    server.join(5)
    assert not server.is_alive()


def test_frontmost_app_name_is_not_injected_into_words_on_unrelated_dictation(api):
    """App: Antigravity alone must not pull Antigravity into Words: when raw has no match,
    otherwise cloud polish gets double-primed and overwrites unrelated nouns (e.g. 蓝卡 → Antigravity)."""
    terms = [{"term": "Antigravity", "sounds_like": ["反重力"]}, {"term": "Claude Code"}]
    api.reply = "蓝卡我到时候登录一下。"
    r = polish.cloud_polish(
        "蓝卡我到时候登录一下。", terms, {"app": "Antigravity"}, None, cloud(api), mode="auto"
    )
    assert not r["fell_back"] and r["text"] == "蓝卡我到时候登录一下。"
    user_msg = api.seen[-1]["body"]["messages"][-1]["content"]
    assert "App: Antigravity" in user_msg
    assert "Words:" not in user_msg


def test_vocab_still_selected_via_alias_field_text_title_or_second_transcript(api):
    terms = [{"term": "Antigravity", "sounds_like": ["反重力"]}]
    api.reply = "看一下 Antigravity 的配置。"
    # 1. Alias in raw still selects Antigravity
    polish.cloud_polish("看一下反重力的配置。", terms, {"app": "Antigravity"}, None, cloud(api), mode="auto")
    assert "Words: Antigravity" in api.seen[-1]["body"]["messages"][-1]["content"]
    # 2. Mention in second transcript (Also heard) still selects Antigravity
    polish.cloud_polish(
        "看一下配置。", terms, {"app": "Antigravity", "second": "看一下 Antigravity 配置"}, None, cloud(api), mode="auto"
    )
    assert "Words: Antigravity" in api.seen[-1]["body"]["messages"][-1]["content"]
    # 3. Mention in field text before cursor still selects Antigravity
    polish.cloud_polish(
        "再看下配置。", terms, {"app": "Antigravity", "before": "打开 Antigravity "}, None, cloud(api), mode="auto"
    )
    assert "Words: Antigravity" in api.seen[-1]["body"]["messages"][-1]["content"]

def test_the_time_limit_set_in_settings_holds_for_the_cloud(monkeypatch):
    # #181: whatever Settings said, a cloud answer had 4 s, and 2.6 s with a local model beside it
    import polish as P
    conf = {}
    monkeypatch.setattr(P, "dictation_config", lambda: conf)
    given = []

    def complete(cfg, msgs, limit, max_tokens=0):
        given.append(limit)
        raise C.CloudError("timeout", "slow")
    monkeypatch.setattr(C, "complete", complete)
    text = "我们明天下午三点开会讨论一下这个方案"
    ask = {"provider": "deepseek", "key": "k"}

    def limits():
        P.cloud_polish(text, [], None, None, ask)
        return given[-1], P.cloud_patience(text)[1]
    light, beside = limits()
    assert 4 <= light < 5 and beside < 3                    # not set: as before
    conf["polish_timeout_ms"] = 30000
    light, beside = limits()
    assert 30 <= light < 31 and beside == 30
    conf["polish_timeout_ms"] = 1000                        # a short one never makes the cloud's shorter
    light, beside = limits()
    assert 4 <= light < 5 and beside < 3
