# Personal model (专属模型)

A speech model trained on one person's own recordings, so dictation hears the words they keep saying: names, products, the
terms of their work. Off by default: Settings → Dictation → Advanced → Personal Model (`record.dictation.personal_model_on`).
Mac with Apple silicon only: it is made from the Qwen3-ASR 1.7B or 0.6B that dictation already runs (MLX).

The app's side is in this repository. Training and the service are not; this page says everything that leaves the Mac.

## What the user does

The Dictation page gets a fourth view, **Personal Model** (History | Words | Personal Model), while the setting is on.

1. **Start.** Two sources, used together: the dictations whose recordings are still here (History keeps them 30 days),
   chosen by app, nothing chosen at first; and **speaking cards** for someone with little history: the user's own Words, each
   in six sentences, and things of their own to talk about (their projects, tools, colleagues). In groups of five, can be
   stopped any time, the minutes so far always show.
2. **Confirm.** What is sent, to whom, when it is deleted. The text around the cursor is never part of it.
3. **Check.** Recognizers on the training machine compare what they heard; where they disagree and the context doesn't
   settle it, the user is asked, 30 sentences at most, ones they can skip. An unanswered one is left out, never guessed.
4. **Wait.** The real number of trainings ahead and the real estimate. Both come from the service's queue; with the
   training machine offline there is no estimate and the page says so. Never invent either.
5. **Use.** The finished model is put together on the Mac and the page shows sentences it now hears right, before and
   after, with the recording. One switch goes back to the stock model. A model that isn't clearly better on recordings
   it hasn't seen is not offered: the page says so.
6. **Again.** Later trainings take the new dictations plus the sentences of the earlier ones, which stay on this Mac.

New names belong in Words: they work at once. Training adds to that for words said often that still go wrong.

## What training can and can't do (measured December 10, 2026)

Public speakers with known text, every sentence heard by a model that never trained on it; only misheard words count (not
punctuation, fillers or how a number is written). Qwen3-ASR 0.6B unless noted.

| | Stock | Stock + the speaker's terms in Words | Trained (about 24 min) |
| --- | --- | --- | --- |
| Speaker A, a talk about a game | 7.3 % | 4.6 % | 3.6 % |
| Speaker A, on the 1.7B | 6.2 % | 3.8 % | 2.6 % |
| Speaker B, a talk about language models | 4.5 % | 2.6 % | 1.6 % |

- **Above all it learns words.** In words that keep coming back in the speaker's other recordings, errors fell from 10.9 to 1.3 %
  (A) and 2.3 to 0.9 % (B); in everything else nothing changed (4.2 → 4.9 %, 2.7 → 2.7 %). A word heard about six times is learned
  ("WolframAlpha", said 7 times: 1 right before, 7 after); one heard twice isn't.
- **An accent is learned slowly.** Speakers of Indian English reading unrelated sentences: after 5–7 minutes none of four gained anything chance
  doesn't explain (5.2 → 4.8 %, 3.5 → 3.5 %, 4.0 → 3.5 %, 2.6 → 2.6 %); after 16–17 minutes one did (6.1 → 5.0 %), one perhaps (3.3 → 2.9 %). So the
  cards are built on the user's own words, where a few minutes count.
- **Words does about two thirds of it**, at once and for free.
- Two sizes of one recognizer agreeing proves little (2.98 % of labels wrong); asking a second family (Whisper) too: 2.68 %.
- Not measured: spontaneous speech of people with strong Chinese accents, languages other than Chinese and English.

## What leaves the Mac, and when

Only on **Start Training**, only what was chosen: the recordings (FLAC), the text recognized and typed, the Words (a choice in
the same sheet), the cards' text. Sealed on the Mac for the training machine (`personal_seal.py`: X25519, ChaCha20-Poly1305): the server in
between keeps the queue and passes bytes it can't read. The training machine deletes a job's files when it ends. With
**Use DeepSeek** on (a choice in the same sheet), the *text* of dictations the recognizers disagree on goes to DeepSeek to work
out the right words; with it off those sentences are asked or left out. The finished model waits on the server, sealed,
for at most 7 days, or until the Mac has it. No account: the app makes a random key, the server knows its hash.

Left out on the Mac already: dictations with another speaker's words dropped (Only My Voice), translations, recordings
of the screen and meetings.

## personal_model.py

The whole client; its header lists the commands, the files and the error codes. The app calls it and shows what it says:

- `status` → `eligible` {ok, reason: chip | disk, need_mb}, `base` {id, name, installed, size_mb}, `service` {ok, open, ahead,
  minutes, worker_online, email, min_minutes, left, per_month} or {ok: false, code}, `min_minutes`, `library` {dictation_minutes, dictations, card_minutes,
  cards, set_minutes, set_mb, words}, `job`, `models` [{id, created, base, minutes, state: ready | no_gain, result {tested, fixed,
  broke}, active}], `active`.
- `job` → `state`: sealed · uploading (`sent` / `total` bytes) · waiting · preparing (`stage`, `progress`) · review
  (`review` = how many, `review_until`) · queued · training (`stage`, `progress`) · failed (`error`); `queue` {ahead,
  minutes, worker_online}. No `job`: none under way (a finished one is in `models`).
- `cards` → `cards` [{id, topic, say, read?, seconds, audio, used}]: `used` = a finished training already has it.
- `cases` → `cases` [{said, before, after, start, end, audio}]; `progress` everywhere is 0–1.
- `refresh` does whatever comes next and returns the status. It may take minutes (upload, download, putting the model
  together), it carries on where it stopped, and only one runs at a time (`busy`). The app calls it after `start` and
  `answer`, every minute while a job is under way, at launch when there is one, and when the page opens.

Dictation and voice notes use the personal model (`transcribe.py personal_folder`); recordings, which have other people
in them, keep the stock one.
