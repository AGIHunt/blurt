"""Where a model's files can be (skills/blurt/scripts/model_copies.py): the chosen models folder, the same folder while its
disk isn't connected, and copies LM Studio, ModelScope or the Hugging Face cache already hold. No network.

  uv run --with numpy --with pytest pytest tests/test_model_copies.py -q
"""
from __future__ import annotations

import argparse
import contextlib
import io
import json
import os
import shutil
import sys
import tempfile
import types
import unittest
import urllib.request
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "skills" / "blurt" / "scripts"))

import model_copies as M  # noqa: E402
import polish as P  # noqa: E402
import transcribe as T  # noqa: E402

import test_asr_select as A  # noqa: E402  (it stubs blurt_downloaded for every file that runs after it)

REAL_DOWNLOADED, REAL_INSTALLED = A.REAL_BLURT_DOWNLOADED, T.installed
QWEN = "qwen3-asr-1.7b-mlx"
FILES = {"config.json": "{}", "model.safetensors": "weights", "tokenizer_config.json": "{}", "vocab.json": "{}", "merges.txt": "m"}


def put(d: Path, files: dict[str, str] = FILES) -> Path:
    d.mkdir(parents=True, exist_ok=True)
    for n, body in files.items():
        (d / n).write_text(body)
    return d


def tree(d: Path) -> dict:
    return {str(f.relative_to(d)): (f.stat().st_mtime_ns, f.read_bytes() if f.is_file() else None) for f in d.rglob("*")}


class Copies(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="blurt-copies-"))
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        self.models = self.root / "home" / "models"
        self.models.mkdir(parents=True)
        self.lm, self.ms, self.hub = self.root / "lmstudio", self.root / "modelscope", self.root / "hf"
        for p in (mock.patch.dict(os.environ, {"BLURT_LMSTUDIO_MODELS": str(self.lm), "MODELSCOPE_CACHE": str(self.ms),
                                               "HF_HUB_CACHE": str(self.hub)}),
                  mock.patch.object(T, "MODELS_DIR", self.models), mock.patch.object(P, "MODELS_DIR", self.models),
                  mock.patch.object(P, "POLISH_DIR", self.models / "polish"),
                  mock.patch.object(M, "RECORDS", self.root / "home" / "model-copies.json"),
                  # test_asr_select stubs these for its whole module
                  mock.patch.object(T, "blurt_downloaded", REAL_DOWNLOADED), mock.patch.object(T, "installed", REAL_INSTALLED),
                  mock.patch.object(T, "apple_speech_ok", return_value=True), mock.patch.object(T, "runs_here", return_value=True),
                  mock.patch.object(T, "ensure_package"),
                  # an ordinary Mac, whatever this one is: CI's has 7 GB, where the 1.7B is never picked by itself
                  mock.patch.object(T, "_HW", {**A.hw(ram=16), "fingerprint": "test"}),
                  mock.patch.object(T, "global_config", return_value={"asr": {"languages": ["zh", "en"]}}),
                  mock.patch.object(urllib.request, "urlopen", side_effect=AssertionError("nothing is downloaded"))):
            p.start()
            self.addCleanup(p.stop)
        self.m = T.entry(QWEN)
        self.repo = self.m["install"]["hf"]
        self.org, self.name = self.repo.split("/")

    def choose(self, disk: str = "SSD") -> Path:
        """The chosen folder: models becomes a link to <disk>/Blurt Models."""
        folder = self.root / "Volumes" / disk / "Blurt Models"
        folder.parent.mkdir(parents=True)
        self.models.rename(folder)
        self.models.symlink_to(folder)
        return folder

    def snapshot(self, repo: str) -> Path:
        return put(self.hub / ("models--" + repo.replace("/", "--")) / "snapshots" / "abc123")


class OtherToolsCopies(Copies):
    def test_found_under_the_same_repo_id_and_only_whole(self):
        self.assertIsNone(M.find(self.repo))
        put(self.lm / self.org / (self.name + "-other"))
        d = put(self.lm / self.org / self.name, {k: v for k, v in FILES.items() if k != "merges.txt"})
        self.assertIsNone(M.find(self.repo))                                    # a file is missing
        (d / "merges.txt").write_text("m")
        (d / "downloading_model-2.safetensors.part").write_text("half")
        self.assertIsNone(M.find(self.repo))                                    # LM Studio is still downloading it
        (d / "downloading_model-2.safetensors.part").unlink()
        self.assertEqual(M.find(self.repo), (d, "LM Studio"))
        shutil.rmtree(d)
        ms = put(self.ms / "models" / self.org / self.name.replace(".", "___"))     # ModelScope's spelling of "."
        self.assertEqual(M.find(self.repo), (ms, "ModelScope"))

    def test_never_used_by_itself(self):
        put(self.lm / self.org / self.name)
        self.assertTrue(T.found_elsewhere(self.m))
        d = T.dictation_models()
        self.assertEqual(d["selected"], T.APPLE)
        row = next(r for r in d["models"] if r["id"] == QWEN)
        self.assertFalse(row["installed"])
        self.assertEqual(row["found"]["source"], "LM Studio")
        self.assertNotIn(QWEN, T.auto_plan(False)["models"].values())
        polish = P.registry()["models"][0]
        put(self.lm / polish["repo"])
        self.assertIsNone(P.model_path(polish))
        self.assertEqual(P.copy_state(polish)["found"]["source"], "LM Studio")

    def test_a_download_uses_the_copy_and_changes_nothing_in_it(self):
        d = put(self.lm / self.org / self.name)
        polish = P.registry()["models"][0]
        put(self.lm / polish["repo"])
        before = tree(self.lm)
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(T.install_model(self.m), d)
            P._download(polish)
        self.assertEqual(T.dictation_models()["selected"], QWEN)
        self.assertEqual(T.used_copy(self.m)["source"], "LM Studio")
        self.assertEqual(P.model_path(polish), self.lm / polish["repo"])
        self.assertFalse((self.models / "asr" / self.name).exists())
        # Stop Using: not Blurt's any more, still there to use again
        with contextlib.redirect_stdout(io.StringIO()):
            T.cmd_release(argparse.Namespace(model_id=QWEN))
            P.cmd_release(argparse.Namespace(model_id=polish["id"]))
        self.assertEqual(T.dictation_models()["selected"], T.APPLE)
        self.assertIsNone(T.used_copy(self.m))
        self.assertIsNone(P.model_path(polish))
        self.assertEqual(T.found_copy(self.m)["source"], "LM Studio")
        self.assertEqual(tree(self.lm), before)
        T.install_model(self.m)
        self.assertEqual(T.dictation_models()["selected"], QWEN)

    def test_a_copy_that_is_gone_is_a_model_not_downloaded(self):
        d = put(self.lm / self.org / self.name)
        T.install_model(self.m)
        shutil.rmtree(d)
        self.assertIsNone(T.model_path(self.m))
        self.assertEqual(T.dictation_models()["selected"], T.APPLE)
        # another tool's copy that turns up later was not asked for
        put(self.ms / self.org / self.name)
        self.assertTrue(T.found_elsewhere(self.m))

    def test_stop_using_a_copy_adopted_before_and_dictated_with(self):
        self.snapshot(self.repo)
        rec = T._hf_record(self.repo)
        rec.parent.mkdir(parents=True)
        rec.write_text(json.dumps({"snapshot": "abc123", "files": list(FILES), "adopted": True}))
        self.assertEqual(T.used_copy(self.m)["source"], "Hugging Face")
        with mock.patch.object(T, "_dictated_with", return_value=frozenset({QWEN})):
            self.assertTrue(T.blurt_downloaded(self.m))
            M.release(self.repo)
            self.assertFalse(T.blurt_downloaded(self.m))


class ChosenFolder(Copies):
    def test_a_download_lands_in_it_as_plain_files(self):
        folder = self.choose()

        def snapshot_download(repo, local_dir=None, **_):
            put(Path(local_dir))
            put(Path(local_dir) / ".cache" / "huggingface", {"x.metadata": "m"})
            self.assertFalse(T.folder_complete(Path(local_dir), legacy=M.whole), "not a model until every file is in")
            return local_dir

        fake = types.SimpleNamespace(snapshot_download=snapshot_download)
        polish = P.registry()["models"][0]
        with mock.patch.dict(sys.modules, {"huggingface_hub": fake}), mock.patch.object(P, "mirror_on", return_value=False), \
                mock.patch("importlib.util.find_spec", return_value=object()), contextlib.redirect_stderr(io.StringIO()):
            T._install_unlocked(self.m)
            P._huggingface(polish)
        self.assertEqual(T.model_path(self.m).resolve(), (folder / "asr" / self.name).resolve())
        self.assertTrue(T.blurt_downloaded(self.m))
        self.assertTrue((folder / "polish" / polish["repo"].split("/")[-1] / "config.json").is_file())
        self.assertFalse(self.hub.exists())
        self.assertFalse((folder / "asr" / self.name / ".cache").exists())
        (folder / "asr" / self.name / "merges.txt").unlink()
        self.assertIsNone(T.model_path(self.m))                 # a file of its list is gone

    def test_models_in_the_default_cache_are_still_found(self):
        snap = self.snapshot(self.repo)
        rec = T._hf_record(self.repo)
        rec.parent.mkdir(parents=True)
        rec.write_text(json.dumps({"snapshot": "abc123", "files": list(FILES)}))
        self.choose()
        self.assertEqual(T.model_path(self.m), snap)
        self.assertEqual(T.dictation_models()["selected"], QWEN)


    def test_a_download_never_writes_through_a_link(self):
        """asr/<name> linked by hand to LM Studio's folder (half a model there), or a file of it linked there."""
        lm = put(self.lm / self.org / self.name, {"config.json": "LM Studio's"})
        folder = self.choose()
        (folder / "asr").mkdir()
        dest = self.models / "asr" / self.name
        before = tree(self.lm)
        fake = types.SimpleNamespace(snapshot_download=lambda repo, local_dir=None, **_: put(Path(local_dir)))
        with mock.patch.dict(sys.modules, {"huggingface_hub": fake}):
            dest.symlink_to(lm)
            M.hub_download(self.repo, dest)
            self.assertEqual(tree(self.lm), before)
            self.assertTrue(T.folder_complete(dest))
            shutil.rmtree(dest)
            dest.mkdir()
            (dest / "config.json").symlink_to(lm / "config.json")
            with self.assertRaises(ValueError):
                M.hub_download(self.repo, dest)
            self.assertEqual(tree(self.lm), before)
            # the whole kind of models linked into another tool's folder: refused, nothing written
            shutil.rmtree(folder / "asr")
            (folder / "asr").symlink_to(self.lm / self.org)
            with self.assertRaises(OSError):
                M.hub_download(self.repo, dest)
            self.assertEqual(tree(self.lm), before)


class DiskNotConnected(Copies):
    def cloud_mac(self, asr: dict, dictation: dict | None = None):
        """A Mac without macOS speech, with a cloud key, and this config."""
        for p in (mock.patch.object(T, "apple_speech_ok", return_value=False), mock.patch.dict(os.environ, {"DASHSCOPE_API_KEY": "k"}),
                  mock.patch.object(T, "global_config", return_value={
                      "asr": {"languages": ["zh", "en"], **asr}, "record": {"dictation": dictation or {}}})):
            p.start()
            self.addCleanup(p.stop)

    def test_never_the_cloud_by_itself(self):
        put(self.models / "asr" / self.name)
        folder = self.choose()
        for asr, dictation in (({"auto": False, "models": {"note": QWEN}, "backend": "qwen3-asr-mlx"}, {"asr_model": QWEN}),
                               ({}, {}),                                                     # automatic: the local model ran
                               ({"auto": False, "models": {"note": "qwen3-asr-flash"}}, {"asr_model": QWEN})):    # cloud for notes only
            with self.subTest(asr=asr):
                self.cloud_mac(asr, dictation)
                self.assertEqual(T.dictation_models()["selected"], QWEN)
                note = T.select("note")["id"]
                folder.parent.rename(self.root / "unplugged")
                d = T.dictation_models()
                self.assertTrue(d["away"])
                self.assertFalse(d["selected_cloud"], d["selected"])
                if note == QWEN:
                    self.assertTrue(T.select("note").get("local", True))
                (self.root / "unplugged").rename(folder.parent)

    def test_the_cloud_that_ran_before_a_local_model_was_picked(self):
        folder = self.choose()
        self.cloud_mac({})
        self.assertTrue(T.dictation_models()["selected_cloud"])
        put(folder / "asr" / self.name)
        self.cloud_mac({}, {"asr_model": QWEN})
        self.assertEqual(T.dictation_models()["selected"], QWEN)
        folder.parent.rename(self.root / "unplugged")
        self.assertFalse(T.dictation_models()["selected_cloud"])

    def test_an_install_ends_the_cloud_for_every_job(self):
        """The cloud ran by itself, then a model was installed: no job goes back to it once the disk is gone, though only
        dictation looked since."""
        folder = self.choose()
        self.cloud_mac({})
        for p in T.PURPOSES:
            self.assertFalse(T.select(p).get("local", True), p)
        with mock.patch.object(T, "_install_unlocked", side_effect=lambda m: put(folder / "asr" / self.name)), \
                mock.patch.object(T, "download", return_value=folder / "silero_vad.onnx"):
            T.install_model(self.m)
        T.dictation_models()
        folder.parent.rename(self.root / "unplugged")
        for p in T.PURPOSES:
            self.assertTrue(T.select(p).get("local", True), p)

    def test_the_cloud_that_ran_before_still_runs(self):
        folder = self.choose()
        self.cloud_mac({})
        self.assertEqual(T.dictation_models()["selected"], "qwen3-asr-flash")       # automatic, nothing local
        folder.parent.rename(self.root / "unplugged")
        self.assertEqual(T.dictation_models()["selected"], "qwen3-asr-flash")
        self.cloud_mac({}, {"asr_model": "qwen3-asr-flash"})                          # chosen
        self.assertEqual(T.dictation_models()["selected"], "qwen3-asr-flash")

    def test_dictation_runs_on_what_is_here_until_the_disk_is_back(self):
        put(self.models / "asr" / self.name)
        folder = self.choose()
        self.assertEqual(T.dictation_models()["selected"], QWEN)
        away = folder.parent.rename(self.root / "unplugged")
        d = T.dictation_models()
        self.assertEqual((d["away"], d["selected"], d["ready"]), (True, T.APPLE, True))
        # a model picked by hand is on the disk too
        with mock.patch.object(T, "global_config", return_value={
                "asr": {"auto": False, "models": {"note": QWEN}, "languages": ["zh", "en"]},
                "record": {"dictation": {"asr_model": QWEN}}}):
            self.assertEqual(T.dictation_models()["selected"], T.APPLE)
        # another model that is here (LM Studio's, asked for) runs: the VAD is the skill's own
        put(self.lm / self.org / self.name)
        T.install_model(self.m)
        self.assertEqual(T.dictation_models()["selected"], QWEN)
        self.assertIsNone(T.backend_ready("qwen3-asr-mlx", QWEN))
        M.release(self.repo)
        shutil.rmtree(self.lm)
        away.rename(folder.parent)
        d = T.dictation_models()
        self.assertEqual((d["away"], d["selected"]), (False, QWEN))

    def test_nothing_is_downloaded_or_made_in_its_place(self):
        folder = self.choose()
        folder.parent.rename(self.root / "unplugged")
        with self.assertRaises(T.Fail) as e:
            T.install_model(self.m)
        self.assertEqual(e.exception.code, "models_away")
        with self.assertRaises(P.Fail) as e:
            P._download(P.registry()["models"][0])
        self.assertEqual(e.exception.code, "models_away")
        self.assertEqual(T.auto_plan(False)["needs_download"], [])
        for write in (lambda: M.begin_download(self.models / "asr" / "x", []), lambda: T.write_text_atomic(self.models / "asr/x", "")):
            with self.assertRaises(OSError):
                write()
        self.assertEqual(list((self.root / "Volumes").iterdir()), [])


if __name__ == "__main__":
    unittest.main()
