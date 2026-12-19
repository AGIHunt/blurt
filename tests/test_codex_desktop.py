"""Windows Codex desktop CLI lookup, with fake files and probes on every CI platform."""
from __future__ import annotations

import os
import sys
from pathlib import Path
from unittest.mock import Mock

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "skills" / "blurt" / "scripts"))
import agents  # noqa: E402


@pytest.fixture
def desktop(tmp_path, monkeypatch):
    monkeypatch.setattr(agents, "os_key", lambda: "windows")
    monkeypatch.setattr(agents.shutil, "which", lambda *a, **kw: None)
    monkeypatch.setattr(agents, "probe", Mock(return_value=(0, "codex-cli 1.0", "")))
    local = tmp_path.resolve() / "Local AppData"
    env = {"LocalAppData": str(local), "SystemRoot": str(tmp_path), "PSModulePath": "pwsh"}
    return agents.definitions({})["codex"], env


def candidate(env, build, mtime):
    path = Path(env["LocalAppData"]) / "OpenAI" / "Codex" / "bin" / build / "codex.exe"
    path.parent.mkdir(parents=True)
    path.touch()
    os.utime(path, (mtime, mtime))
    return str(path)


def test_desktop_after_update(desktop, tmp_path):
    codex, env = desktop
    old = candidate(env, "bbb", 1000000000)
    assert agents.find_bin(codex, env) == old
    signature, version = agents.probe.call_args_list
    assert signature.args[0][0].endswith("powershell.exe")
    assert signature.args[1]["BLURT_CODEX_CANDIDATE"] == old
    assert Path(signature.args[1]["PSMODULEPATH"]) == Path(signature.args[0][0]).parent / "Modules"
    assert version.args[0] == [old, "--version"]
    assert env["PSModulePath"] == "pwsh"

    new = candidate(env, "aaa", 1100000000)
    assert agents.find_bin(codex, env) == new
    Path(old).unlink()
    cmd = agents.command("codex", "headless", "test", tmp_path, cfg={}, env=env, mcp=False)
    assert cmd["argv"][:2] == [new, "exec"]


@pytest.mark.parametrize("failure", ["signature", "version"])
def test_reject_bad_candidate(desktop, failure):
    codex, env = desktop
    good = candidate(env, "old", 1000000000)
    bad = candidate(env, "new", 1100000000)
    ok = (0, "codex-cli 1.0", "")
    reject = [(1, "", "")] if failure == "signature" else [ok, (0, "not codex", "")]
    agents.probe.side_effect = [*reject, ok, ok]
    assert agents.find_bin(codex, env) == good
    if failure == "signature":
        assert all(call.args[0][0] != bad for call in agents.probe.call_args_list)


def test_detect_resolves_once(desktop, monkeypatch):
    _, env = desktop
    path = candidate(env, "build", 1000000000)
    monkeypatch.setattr(agents, "found_apps", lambda *args: {})
    monkeypatch.setattr(agents, "app_path", lambda *args: None)
    monkeypatch.setattr(agents, "linked", lambda *args: False)
    monkeypatch.setattr(agents, "home_of", lambda *args: None)
    result = agents.detect(["codex"], login=False, env=env)
    assert result["agents"][0]["path"] == path
    assert sum(call.args[0][0].endswith("powershell.exe") for call in agents.probe.call_args_list) == 1


def test_respect_path_and_explicit_bins(desktop, monkeypatch):
    codex, env = desktop
    assert agents.find_bin(codex, env) is None
    candidate(env, "build", 1000000000)
    assert agents.find_bin(dict(codex, bins=["custom.exe"]), env) is None
    assert agents.find_bin({"id": "other"}, env) is None
    monkeypatch.setattr(agents.shutil, "which", lambda *a, **kw: "preferred.exe")
    assert agents.find_bin(codex, env) == "preferred.exe"
    agents.probe.assert_not_called()
