"""-thread_queue_size goes only to an ffmpeg that takes it for an input (#185): newer builds refuse it before -i."""
import shutil
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parent.parent / "skills/blurt/scripts"))
import _common  # noqa: E402

# what a build of October 2026 does (the report): the option is an output's
NEW = """#!/bin/sh
for a in "$@"; do
  [ "$a" = -thread_queue_size ] && { echo "Option thread_queue_size cannot be applied to input url desktop" >&2; exit 234; }
done
exit 0
"""


@pytest.fixture(autouse=True)
def fresh(monkeypatch):
    monkeypatch.setattr(_common, "_QUEUE", {})


@pytest.mark.skipif(sys.platform == "win32", reason="a shell script stands in for ffmpeg")
@pytest.mark.parametrize("body,want", [(NEW, []), ("#!/bin/sh\nexit 0\n", ["-thread_queue_size", "1024"])])
def test_only_where_it_is_taken(tmp_path, body, want):
    ff = tmp_path / "ffmpeg"
    ff.write_text(body)
    ff.chmod(0o755)
    assert _common.ffmpeg_queue_args(str(ff)) == want
    ff.unlink()                                             # asked once
    assert _common.ffmpeg_queue_args(str(ff)) == want


def test_an_ffmpeg_that_is_not_there():
    assert _common.ffmpeg_queue_args("/nowhere/ffmpeg") == []


@pytest.mark.skipif(not shutil.which("ffmpeg"), reason="no ffmpeg")
def test_this_ffmpeg_still_runs_with_what_it_gets():
    ff = shutil.which("ffmpeg")
    r = _common.run([ff, "-v", "error", *_common.ffmpeg_queue_args(ff), "-f", "lavfi", "-i", "nullsrc=s=16x16:r=1",
                     "-frames:v", "1", "-f", "null", "-"], check=False)
    assert r.returncode == 0, r.stderr
