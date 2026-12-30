"""Where a model's files can be besides Blurt's own models folder (docs/design/desktop-app.md §2.3 "模型文件夹").

  Blurt's folder    $BLURT_HOME/models. On the Mac, Settings → Storage → Models folder can make it a link to
                    `<chosen folder>/Blurt Models` (BlurtCore/ModelsFolder.swift moves it). With a chosen folder every
                    download lands in it as plain files; without one Hugging Face downloads go to its shared cache
                    (they stay there when a folder is chosen later, and are still used).
  its disk is away  the link leads nowhere (`away`): what is in the folder isn't installed for now, nothing is
                    downloaded again, and nothing can make a folder under /Volumes (mkdir stops at the link).
  other tools       the Hugging Face cache, LM Studio (~/.lmstudio/models/<org>/<name>) and ModelScope's cache hold the
                    same models under the same repo id. A complete copy there is used in place once the user asks for
                    the model (`adopt`) — never by itself, never changed, never deleted. `release` stops using it; a copy
                    that is gone is simply a model that isn't here.
"""
from __future__ import annotations

import json
import os
import shutil
from pathlib import Path

from _common import (BLURT_HOME, DOWNLOAD_MANIFEST, begin_download, download_path, end_download, file_lock, load_json,
                     safetensors_complete, save_json, write_text_atomic)

HUGGING_FACE, LM_STUDIO, MODELSCOPE = "Hugging Face", "LM Studio", "ModelScope"
RECORDS = BLURT_HOME / "model-copies.json"      # {repo: {"path", "source"}}, or {"stopped": true} after `release`


def away(models: Path) -> bool:
    """The chosen models folder can't be reached (its disk isn't connected)."""
    return models.is_symlink() and not models.exists()


# ------------------------------------------------------------------ other tools' copies
def hf_cache() -> Path:
    if os.environ.get("HF_HUB_CACHE"):
        return Path(os.environ["HF_HUB_CACHE"])
    return Path(os.environ.get("HF_HOME") or Path.home() / ".cache" / "huggingface") / "hub"


def _folders(repo: str) -> list[tuple[str, Path]]:
    """Where LM Studio and ModelScope would have `repo` (ModelScope writes a "." in a name as "___")."""
    org, _, name = repo.partition("/")
    lm = Path(os.environ.get("BLURT_LMSTUDIO_MODELS") or Path.home() / ".lmstudio" / "models")
    out = [(LM_STUDIO, lm / org / name)]
    ms = os.environ.get("MODELSCOPE_CACHE")
    for hub in [Path(ms), Path(ms) / "hub"] if ms else [Path.home() / ".cache" / "modelscope" / "hub"]:
        for root in (hub / "models", hub):
            out += [(MODELSCOPE, root / org / n) for n in dict.fromkeys((name, name.replace(".", "___")))]
    return out


def whole(d: Path) -> bool:
    """A folder nobody listed for us is a whole model: its weights, its config, every shard its index names, and the
    tokenizer its tokenizer_config.json asks for — a download cut short between files leaves one of them out."""
    names = {f.name for f in d.iterdir()} if d.is_dir() else set()
    if not any(f.endswith((".safetensors", ".npz", ".bin")) and not f.startswith("training_args") for f in names):
        return False
    if "config.json" not in names or any(f.endswith((".part", ".incomplete")) for f in names):
        return False
    if any(f.endswith(".safetensors") for f in names) and not safetensors_complete(d):
        return False
    if "tokenizer_config.json" in names and not names & {"tokenizer.json", "vocab.json", "tokenizer.model"}:
        return False
    if "tokenizer_config.json" in names and "vocab.json" in names and "tokenizer.json" not in names \
            and "merges.txt" not in names:          # a BPE tokenizer in two files: both
        return False
    return True


def find(repo: str) -> tuple[Path, str] | None:
    """A complete copy of `repo` in LM Studio's or ModelScope's folder, and whose it is."""
    for source, d in _folders(repo):
        try:
            if whole(d):
                return d, source
        except OSError:
            pass            # a folder we may not read is one that isn't there
    return None


def source_of(repo: str, p: Path) -> str:
    return next((s for s, d in _folders(repo) if d == p), HUGGING_FACE)


# ------------------------------------------------------------------ the ones the user asked Blurt to use
def _record(repo: str) -> dict:
    d = load_json(RECORDS, None)
    r = d.get(repo) if isinstance(d, dict) else None
    return r if isinstance(r, dict) else {}


def _write(repo: str, rec: dict | None) -> None:
    with file_lock(BLURT_HOME / "run" / "model-copies.lock"):
        d = load_json(RECORDS, None)
        d = d if isinstance(d, dict) else {}
        d.pop(repo, None)
        save_json(RECORDS, {**d, **({repo: rec} if rec else {})})


def adopted(repo: str) -> Path | None:
    """The copy the user asked for, while it is still a whole model."""
    p = _record(repo).get("path")
    try:
        return Path(p) if isinstance(p, str) and whole(Path(p)) else None
    except OSError:
        return None


def adopt(repo: str, p: Path) -> None:
    _write(repo, {"path": str(p), "source": source_of(repo, p)})


def stopped(repo: str) -> bool:
    return bool(_record(repo).get("stopped"))


def release(repo: str) -> None:
    """Stop using another tool's copy. Its files stay as they are."""
    _write(repo, {"stopped": True})


def row(repo: str, p: Path) -> dict:
    return {"source": source_of(repo, p), "path": str(p)}


# ------------------------------------------------------------------ Hugging Face, into Blurt's own folder
def own_place(dest: Path) -> None:
    """Before a download into `dest`: it is Blurt's own folder. A model linked in by hand (to LM Studio's folder, say) that
    isn't whole is downloaded in the link's place: the link goes, never the files behind it. A whole kind of models linked
    into another tool's folder is refused (and a link inside `dest`: _common.download_path)."""
    if dest.is_symlink():
        dest.unlink()
    lm = Path(os.environ.get("BLURT_LMSTUDIO_MODELS") or Path.home() / ".lmstudio" / "models")
    ms = Path(os.environ.get("MODELSCOPE_CACHE") or Path.home() / ".cache" / "modelscope")
    real = dest.resolve()
    if any(real.is_relative_to(d.resolve()) for d in (lm, ms, hf_cache())):
        raise OSError(f"{dest.parent} leads to another app's models")


def hub_download(repo: str, dest: Path, **options) -> Path:
    """`repo` from Hugging Face as plain files in `dest`: a model only once every file is in (folder_complete), and a
    download cut short is continued."""
    from huggingface_hub import snapshot_download
    own_place(dest)
    for f in dest.rglob("*") if dest.is_dir() else []:
        download_path(dest, f.relative_to(dest).as_posix())         # raises for one that leads out of it
    begin_download(dest, [])
    snapshot_download(repo, local_dir=str(dest), **options)
    shutil.rmtree(dest / ".cache", ignore_errors=True)          # Hugging Face's notes on what is still to come
    write_text_atomic(dest / DOWNLOAD_MANIFEST, json.dumps(
        [{"path": f.relative_to(dest).as_posix(), "size": f.stat().st_size} for f in sorted(dest.rglob("*"))
         if f.is_file() and not f.name.startswith(".blurt-")]))
    end_download(dest)
    return dest
