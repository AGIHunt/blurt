# Windows: speech and polish models on a CPU-only PC (2026-11-02)

The question: what does Blurt run out of the box on a typical Windows PC — about ¥5,000, no discrete GPU, a recent
8-core CPU, 16 GB — and does polish need the cloud there?

## Answers

- **Windows has no built-in recogniser Blurt can use.** Win+H voice typing is not callable from other apps. The
  callable WinRT `Windows.Media.SpeechRecognition` is the old generation, and its dictation depends on Microsoft's
  online speech service. Blurt brings its own model, as on Linux.
- **Speech runs locally on the CPU** (sherpa-onnx int8, the backend `transcribe.py` already uses on every OS):
  - **Fun-ASR-Nano int8** is the accurate default for people who speak zh / en / ja, and the slower one.
  - **SenseVoice** is the fast one: the first-minutes model and the model for weak machines.
  - **Qwen3-ASR 0.6B int8** covers the other languages.
- **Polish is cloud-only on Windows.** No local LLM: on the Mac, local polish was already neutral on words on weaker
  machines (dictation.md §Defaults by Mac, ±0.2 points) and blind judges gave it 4.2 / 10 against DeepSeek Flash's 7.2.
  A CPU only adds seconds to that. Without a cloud key, dictation types the recogniser's text (both models write
  punctuation).

## Speed on the CPU

**Machine:** Alibaba Cloud ecs.c8ae.4xlarge in Hangzhou, Windows Server 2025 24H2 (build 26100, Windows 11's
kernel). It has an AMD EPYC 9T34 (Zen 4) with 8 cores / 16 threads and 32 GB. That's comparable to a Ryzen 7
8845H-class laptop: the laptop boosts higher but throttles under sustained load.

**Setup:** sherpa-onnx 1.13.8 on Python 3.12. Clips are cut from AISHELL / ASCEND / LibriSpeech, 6 per length. The
time measured is one window's decode, warm.

| Model | Threads | 5 s | 10 s | 20 s | RTF | Memory |
|---|---:|---:|---:|---:|---:|---:|
| Fun-ASR-Nano int8 | 4 | 0.60 s | 1.12 s | 2.38 s (one 6.2 s) | 0.12 | 2.4 GB |
| Fun-ASR-Nano int8 | 8 | 0.56 s | 1.08 s | 2.32 s | 0.11 | 2.4 GB |
| Qwen3-ASR 0.6B int8 | 4 | 0.82 s | 1.49 s | 3.42 s | 0.16 | 3.1 GB |
| SenseVoice int8 | 4 | 0.12 s | 0.23 s | 0.45 s | 0.023 | 0.46 GB |
| SenseVoice int8 | 8 | 0.08 s | 0.16 s | 0.29 s | 0.016 | 0.46 GB |

- **Threads.** Fun-ASR-Nano is an LLM decoder (Qwen3-0.6B), so 8 threads buy almost nothing over 4. Use 4.
- **Wait after key-up.** The wait is the decode of the last piece not yet heard. With pieces of 3–10 s, that's
  0.4–1.1 s for Fun-ASR-Nano and 0.1–0.25 s for SenseVoice. On an M5 Max with MLX, Fun-ASR-Nano takes 0.07–0.17 s
  (dictation.md §Fun-ASR-Nano).
- **Hearing again while the user talks.** Each 10–20 s re-decode keeps about half a core busy (RTF 0.12 × 4 threads).
- **Qwen3-ASR 0.6B int8 is a third slower than Fun-ASR-Nano** (RTF 0.16 against 0.12, the same with 8 threads), and it
  handles 30 s windows. It isn't on hf-mirror or ModelScope under its release name, so the VM got it from the Mac.

## Accuracy of the int8 ONNX builds

**The founder's 95 takes** (the 2026-10-31 eval's hand-written references; audio from the
`~/Blurt-backup-2026-10-31` copy, `EVAL_DICTATION` in the harness). Each take is cut at its own pauses into pieces of
at most 20 s (10 s for SenseVoice), and the custom words go in as hotwords. The ONNX models ran on the Mac's CPU, with
the same weights as on Windows.

| Recogniser | Error | Names / terms |
|---|---:|---:|
| Qwen3-ASR 0.6B int8 (CPU) | **3.51 %** | 71 % |
| Fun-ASR-Nano int8 (CPU) | 3.69 % | 69 % |
| SenseVoice int8 (CPU) | 5.21 % | 55 % |
| *Mac, for reference:* Fun-ASR-Nano MLX, 20 s windows | 2.94 % | 76 % |
| *Mac:* Qwen3-ASR 0.6B MLX, 20 s windows | 3.34 % | 75 % |

On the founder's own speech the two CPU LLM recognisers are level: 0.18 points apart, which is within the spread of
one take. The public sets below favour Fun-ASR-Nano in Chinese and mixed speech. Fun-ASR-Nano stays the default for
zh / en / ja speakers. Qwen3-ASR 0.6B is the default for every other language and is offered to everyone.

**Public sets:** the eval's public sets and scorer, also run on the Mac's CPU.

| Set (error %) | Fun-ASR-Nano int8 | Fun-ASR-Nano MLX | Qwen3-ASR 0.6B int8 | Qwen3-ASR 0.6B MLX | SenseVoice int8 |
|---|---:|---:|---:|---:|---:|
| AISHELL-1 | **2.11** | 2.46 | 4.10 | 3.17 | 4.34 |
| ASCEND (zh-en mixed) | 7.39 | **6.59** | 9.43 | 8.86 | 8.98 |
| LibriSpeech clean | 13.89* | 1.62 | **1.39** | 1.54 | 2.31 |
| LibriSpeech other | **3.70** | 3.70 | 4.49 | 3.93 | 5.95 |

\* **The 512-token cap.** The sherpa-onnx export caps prompt + audio at 512 tokens. That is about 25 s of audio
without hotwords, and less with them. Two 28–30 s clips came back empty or cut short, and every 30 s VM clip came
back empty. Without those two clips the set is at the MLX build's level. So on Windows, Fun-ASR-Nano windows are at
most 20 s (`rehear_window_s` 20; the Mac's MLX build uses 30) and the Words list stays short. The alternative is a
re-export with a larger `max_total_len`, from Wasser1462/FunASR-nano-onnx.

The int8 Fun-ASR-Nano matches its MLX build. On the founder's takes the MLX build measured 2.92 %, against 5.74 % for
SenseVoice (dictation.md §Defaults by Mac). It is the best CPU model for Chinese and mixed speech. The int8 Qwen3-ASR
0.6B is worse than its MLX build in Chinese.

## Windows defaults (implemented: `transcribe.cpu_recognizer`)

| PC | Recogniser | Polish |
|---|---|---|
| first minutes, while the recogniser downloads | SenseVoice (228 MB) | cloud if a key is set |
| ≥ 8 GB and ≥ 4 cores, speaks only zh / en / ja, a processor Fun-ASR-Nano hears on (§Processors) | Fun-ASR-Nano int8 (950 MB, 20 s windows, 4 threads) | cloud if a key is set, else none |
| the same without AVX-512 VNNI (most Intel before Ice Lake, AMD before Zen 4), or any other language | Qwen3-ASR 0.6B int8 (940 MB) | as above |
| < 8 GB or ≤ 2 cores | SenseVoice | as above |

## The words (2026-12-20)

Fun-ASR-Nano takes at most 24 words, and they are built into the recogniser: another list is another recogniser, ~3 s on a
CPU. Every dictation piece used to build two, one with the words and one without (issue #157: 0.5 s became 7 s). PR #177
kept one fixed list, which is fast but leaves out what the user is about to say once there are more than 24 words.

So the list is kept, and chosen anew only when the user's words change or a word that is on the screen (the window's title,
the text around the cursor) isn't in it (`transcribe.request_words`). The text said so far doesn't start a change, so a take
costs one rebuild at most, on its first piece. The choice itself is `dictation_vocab.ranked`, as for every model.

Replayed on the founder's history (3,288 takes, the 36 words in use; the Mac's takes, so a model of the choice, not of
Windows): how many of the words that were said were in the list.

| The list | Said words in it | Rebuilds |
|---|---:|---:|
| chosen for every piece (until 1.4.0) | 53 % | two a piece |
| fixed (#177) | 16 % | 0 |
| kept until a word on the screen is missing | **72 %** | 144 |

It is the share in the list, not the share recognised. With 24 words or fewer all three are the same list.

**On Windows with the real model** (GitHub's runners with VNNI: EPYC 9V45 and 9V74, Xeon 8573C, two of each; Windows' own
English voice; 27 words, three of them low in the order and on the screen in half the takes; 10 pieces in 4 takes):

| The list | Recognisers built | A piece after the first | The three words right |
|---|---:|---:|---:|
| chosen for every piece (until 1.4.0) | 21 | 15.6–16.5 s (Xeon) | 2 of 6 |
| fixed (#177) | 1 | 2.5–2.9 s | 0 of 6 |
| kept until a word on the screen is missing | 2 | 2.5–2.9 s, once 9.4–9.6 s | 2 of 6 |

The same counts on all six machines. One build took 3.0–3.2 s (9V45), 4.2–4.7 s (9V74) and 5.4–6.8 s (Xeon). Only Supabase was
ever heard right; being in the list doesn't make a word sure.

## Processors: Fun-ASR-Nano needs VNNI (2026-11-26)

A user's Windows PC (Intel i7-8700 class, 6 cores, 16 GB; phone mic through Blurt Remote) never got a word: every take
`asr_failed:timeout`, Retry too (feedback report 6sy4tpjycxm3meshyxpqoed7a4). The recording was fine — this Mac's
model wrote it out. sherpa-onnx's Fun-ASR-Nano int8 export (LLM `int8_mode=u8u8`, `reduce_range=0`) decodes **0 tokens**
for any audio on an x86 processor without VNNI. The same files, the same runtime, the same VM with its machine type
changed (blurt-win3, Windows Server 2022):

| Processor | AVX-512 VNNI | Fun-ASR-Nano int8 | SenseVoice | Qwen3-ASR 0.6B int8 |
|---|---|---|---|---|
| Intel Xeon 2.2 GHz (e2), AVX2 only | no | empty (TTS clip, the user's take, louder, shorter) | — | — |
| AMD EPYC 7B13 (Zen 3), AVX2 only | no | empty | right, 4.8 s for the 29.5 s take | right, 11 s |
| Intel Ice Lake (n2) | yes | right | — | — |

sherpa-onnx 2.0.3 is no different. The measurements above (§Speed) were all on a Zen 4, which has VNNI, so this was
never seen. A likely cause is the AVX2 / AVX-512BW u8×u8 path saturating 16-bit sums, which VNNI's instructions don't;
that is a guess — what matters is the measured split.

What runs now (`transcribe.fun_cpu_state`):
- **The flags first**, where they tell: Linux `/proc/cpuinfo` (`avx512_vnni` → yes; neither it nor `avx_vnni` → no),
  macOS `hw.optional.avx512vnni`; Windows only has a flag for AVX-512 itself (`IsProcessorFeaturePresent(41)`), so
  without it the answer is "unknown" (Intel's 12th gen and later have AVX-VNNI without AVX-512; untested).
- **A probe** when the model loads and nothing is known: it hears `skills/blurt/assets/asr-probe.wav` (2.7 s, 这个
  feature 下周上线。, the mix09 fixture) and fewer than two letters back means it can't hear here. The answer is kept in
  `~/.blurt/asr-cpu-check.json` per model, sherpa-onnx version and processor, and wins over the flags.
- **"ok"** (VNNI, or the probe heard it): picked and offered as before. **"unknown"**: never picked by itself — Auto
  recommends Qwen3-ASR 0.6B (3.51 % against Fun-ASR's 3.69 % on the founder's takes, a third slower) — but one already
  downloaded still runs, and its probe decides. **"no"**: not offered, not run (`runs_here`).
- **The take that finds out is not lost:** the probe failing raises `cpu_unsupported`, and the server loads dictation's
  next model for the same request (`NoteEngine.note`). On the Zen 3 VM with Fun-ASR and SenseVoice installed (the
  user's set): the first take 20.8 s (Fun-ASR loaded, probed, then SenseVoice), the next 6.5 s, Settings without
  Fun-ASR and recommending the 0.6B. On Ice Lake the probe heard the clip and Fun-ASR kept the take.

## Cloud recognition on a weak PC (2026-11-11)

The CPU defaults above are fine on a mid-range PC, but a weak one (< 8 GB or ≤ 2 cores) gets SenseVoice: fast, 5.2 %
on the founder's takes. Cloud recognition needs no download and is more accurate: Qwen3-ASR Flash 2.15 %, Qwen Audio
3.1 ASR 1.60 % (dictation.md §Cloud recognition, same takes). It was only reachable by first adding a Model Studio key
for polish and then finding it in dictation's pop-up; Auto never picks it.

What changed (never switched on by itself — the recording leaves the PC):
- **Welcome, model step (Windows):** a "Cloud recognition (optional)" row beside the download. On a weak PC
  (`dictation_models` `weak`: the CPU rules gave SenseVoice) its line says why it is offered; elsewhere it offers to
  skip the 950 MB download. "Use Cloud Recognition…" opens the key sheet with only the services that recognise speech
  (Model Studio; Volcengine where it is offered) and a line that the recording goes there; once connected, dictation
  uses that service's measured default. The download then stops being the step's main button, the step's subtitle says
  the recordings go to the chosen service, and "Use This PC" switches back.
- **Settings → Models & API → Dictation (Windows, Linux):** every measured cloud recogniser whose service has no key is listed
  as "· Add Key", as the text jobs are; it is offered even with no local model (the pop-up was disabled then).
- Not offered when Privacy keeps recognition on this computer (`cloud_allowed`).
- Linux's Welcome has no dictation steps yet (linux-port.md §Not done), so there it is Settings only.

## A connected service: Edit… (2026-12-10)

A user who had added their API couldn't find where to change it, and two simulated Windows users got stuck on the service's
row, whose only button was Remove. Every connected service's row now has Edit…, as on the Mac (`EditCloudSheet`,
`cloud_edit`), also one whose key is missing.

- **Same service, same jobs.** The edit is saved to the same id and place in `record.cloud.services`: Automatic takes the
  first connected service, so removing and adding again could have moved a job to another model.
- **The key is never shown back.** The page only knows `has_key`; the field says one is saved. Left empty, the saved key
  stays. A typed key is tried first and replaces the saved one only when it works (the Mac saves it as typed). An address,
  region or name alone is saved without a check, as on the Mac, but the address must be https (or this computer).
- **Test** asks the model a job on the service has, else Blurt's measured one, and saves nothing. A service with neither (an
  address of the user's own, on no job) has nothing to ask: Test is off and a typed key is saved as typed. Model Studio and
  OpenAI get a second line for their speech recogniser.
- **The other region** reaches speech recognition too: a Model Studio at its international address was used by the text
  jobs only, and recordings went to the mainland one.
- Remove, with its question, is in the sheet. A connected service has no Recommended badge: it read as "not added yet".

- **Add asks for the region too.** Model Studio has two addresses and a key works only at its own. Both Add sheets (a cloud
  model, cloud recognition) had no Region row and always tried the mainland one, so an international key was refused with
  nothing to change. The row is the Mac's, starting at the system's region; the key is tried there and the service saved
  with it (`cloud::added`), for the text jobs and the speech server alike.

**A refused key** says to check the region only where the service has one to choose, else to paste it again. A good key on an
account with nothing left (HTTP 402, DeepSeek) says so (code `balance`); it isn't saved either, as it wouldn't work.

## Copy Text from Screen's second reading: a switch (2026-12-10)

Settings → Text & Translation had only a model pop-up for More accurate recognition, but `screen_text/flow.rs` asks a model
only when `record.screen_text.refine` is on, and nothing on Windows or Linux turned it on. Picking a model did nothing, and
the Models page named a model that was never asked. Now it is the Mac's switch:

- **Off by default,** and nobody's setting changed: turning it on sends pictures to a service, so only the user's own click
  on the switch does it. Picking a model on the Models page never does. While it is off the job's model isn't even looked up
  (`screen_text::second_reader`).
- **Off,** the row says the text is read on this computer and what the first use downloads (120 MB on Windows, 150 MB on
  Linux). The Mac's line says the system's recognition is used with nothing to download; that isn't true here, where
  RapidOCR reads and Windows' own recognition only stands in while RapidOCR isn't ready.
- **On,** it names the model that reads, with Change… to the Models page. With no service that reads pictures (DeepSeek
  doesn't), it says what to add, with Add… to the services list; until then the first reading is what is copied.

## An NVIDIA GPU for dictation (not decided, not built)

`probe()` finds an NVIDIA GPU (`_nvidia_gpu`, VRAM) and the voice-note / recording tiers use it (faster-whisper,
Whisper large-v3-turbo on CUDA), but dictation's recogniser ignores it: `cpu_recognizer` looks at RAM and cores only.
The candidate is the recogniser the Mac uses on fast machines, Qwen3-ASR 1.7B (2.50 % on the founder's takes with
30 s windows and field context, against 3.5–3.7 % for the CPU models), or Fun-ASR-Nano on onnxruntime-gpu.

What would decide it, on a consumer card (an RTX 3060 / 4060, 8 GB) and an L4 (the GCP g2 rig):
- the founder's 95 takes through the app's path (windows, words, field text) — error and names, against the CPU
  models and cloud recognition;
- key-up latency for 5 s and 60 s takes, warm and after the card idled; VRAM held next to a game or a browser;
- what has to be installed: the CUDA runtime wheels are ~2–3 GB, several times the model, and driver versions vary.

Ship a GPU recogniser only if it is clearly better than the CPU default (≤ 2.6 %) at ≤ 0.5 s after key-up and the
install stays reasonable; otherwise cloud recognition (above) is the better upgrade for people who want accuracy.

## Copy Text's reader (2026-11-11)

Copy Text reads on the PC with `screen_ocr.py` (Windows and Linux; the Mac uses Apple Vision). It now runs
PP-OCRv6 tiny through RapidOCR 3.10, at the picture's own size. Before, it ran PP-OCRv4 mobile
(`rapidocr-onnxruntime` 1.4.4) and enlarged small selections 2×.

The test set is `tests/fixtures/screen_ocr` (13 images, 1,754 characters):

- 4 crops from the GNOME 50.1 VM: gedit in Ubuntu Mono with Chinese and English, Blurt's Settings, and GNOME's
  screenshot dialog;
- 3 crops from the Windows 11 VM: Notepad and Blurt;
- 6 renders in macOS fonts at screen size: Chinese, English, code, and mixed text.

The error rate is character edits against the true text, with runs of whitespace counted as one space. Speed is warm,
on an M-series Mac limited to 4 onnxruntime threads.

| reader | error rate | models | warm time per read |
|---|---|---|---|
| PP-OCRv4 mobile at 2× (shipped until now) | 8.55% | 15 MB in the wheel | — |
| PP-OCRv4 mobile at 1× | 3.93% | | 0.37–0.54 s |
| PP-OCRv5 mobile at 2× | 3.82% | 21 MB | |
| **PP-OCRv6 tiny at 1×** | **0.74%** | **6.3 MB** | **0.15–0.22 s** |
| PP-OCRv6 tiny at 2× | 0.97% | | |
| PP-OCRv6 small at 1× | 0.63% | 31 MB | 0.39–0.72 s |

The same 13 images, laid out by the app's own rules (`screen_text/rules.rs`), went from 8.4% to 0.8% errors.

**What went wrong before.** v4 at 2× dropped the spaces between English words in UI text ("Withacloud model
set,itreads", "AllowBlurttoTakeScreenshots?"). It also read the same letters twice where two boxes overlapped ("CsV f
fails", "t then s submit"). This contradicts the earlier Notepad test that led to the 2× setting. v5 got English right,
but in Chinese lines it gave ASCII "," and "." in place of "，" and "。".

**What v6 tiny still gets wrong:**
- "claude" for "Claude" in Ubuntu Mono;
- "›" read as ">";
- in rendered Menlo code, "fix:handle" and "refused(port";
- one "macOS15" missing its space.

**Where the files come from.** The models are PaddlePaddle's own ONNX exports, pinned by commit and checked by
SHA-256. They come from Hugging Face, or from ModelScope first when the mirror is on. They are stored in
`$BLURT_HOME/models/ocr/PP-OCRv6-tiny`, and the recogniser's character list comes from its `inference.yml`.

**If the models can't be downloaded,** it reads with the v6 small models that RapidOCR's wheel already contains. That is
as accurate but 2.5× slower.

**The first-use download is mostly Python packages.** RapidOCR's wheel is 27 MB because it carries v6 small. With it
come onnxruntime, opencv-python-headless (44 MB on Windows, 61 MB on Linux) and numpy. That is about 120 MB on Windows
and 150 MB on Linux, plus Python itself on a fresh PC. Settings said "about 15 MB" on Linux and said nothing on
Windows; both now give these sizes.

## Downloads from mainland China

- From the Hangzhou VM, GitHub release downloads failed.
- ModelScope mirrors only Fun-ASR-Nano (`csukuangfj/asr-models`).
- hf-mirror has SenseVoice but not the Qwen3-ASR int8 release.
- Python came from npmmirror and packages from mirrors.aliyun.com.

So the Windows app's model downloads need a mirror Blurt controls for Qwen3-ASR, or Qwen3-ASR stays unavailable from
mainland China.

Scripts and raw rows: `/Users/john/blurt-eval-2026-10-31/win/` (`bench_onnx.py`, `speed_out.jsonl`) and
`raw/{aishell,ascend,ls-clean,ls-other}.jsonl` (engines `onnx-fun`, `onnx-q06`, `onnx-sv`), not in git.
