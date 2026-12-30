"""-thread_queue_size goes only to an ffmpeg that takes it for an input (#185): newer builds refuse it before -i."""
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).parent.parent / "skills/blurt/scripts"))
import _common  # noqa: E402

OLD = "-thread_queue_size   set the maximum number of queued packets from the demuxer\n"
NEW = "-thread_queue_size   set the maximum number of queued packets to the muxer\n"


@pytest.mark.parametrize("text,want", [(OLD, ["-thread_queue_size", "1024"]), (NEW, []), (NEW + OLD, ["-thread_queue_size", "1024"]), ("", [])])
def test_only_where_it_is_taken(monkeypatch, text, want):
    asked = []
    monkeypatch.setattr(_common, "_QUEUE", {})
    monkeypatch.setattr(_common, "run", lambda cmd, check=True: asked.append(cmd) or SimpleNamespace(stdout=text))
    assert _common.ffmpeg_queue_args("ffmpeg") == want
    assert _common.ffmpeg_queue_args("ffmpeg") == want
    assert len(asked) == 1


def test_an_ffmpeg_that_cannot_run(monkeypatch):
    monkeypatch.setattr(_common, "_QUEUE", {})

    def gone(cmd, check=True):
        raise FileNotFoundError(cmd[0])
    monkeypatch.setattr(_common, "run", gone)
    assert _common.ffmpeg_queue_args("nowhere") == []
