# Mistake Podcast ("Weekly Recap" audio) - plan

Status: PLAN (2026-12-18). **P0 spike done 2026-12-19** (results in podcast-p0.md); P1 not started. Related: review-mix.md (Daily Review 2.0), i18n.md (Hinglish),
lib/plans.py (tiers), agentcyto/docs/gateway.md (model aliases).

Theme (user, 2026-12-18): make fixing mistakes better. Each week we write a short spoken recap of the
student's most-missed and weakest topics. Where the phone can do it, its own text-to-speech engine turns the
script into an audio file that is saved and plays offline with the screen off (on a walk, for example).
Pro and Contributor users can also build their own podcasts and pick the topics, length and so on.

## 1. What the student gets

- **Weekly Recap** card (Review tab + Activity entry): "Your week in 6 minutes - 3 topics you missed most".
  Tap -> the script arrives -> the phone turns it into audio once (progress bar) -> it is saved in the library ->
  plays offline with lock-screen and headset controls.
- **Custom podcast** (Pro / Contributor): pick the source (my mistakes / weak topics / a chapter / an exam
  preset / chosen topics), the length, the style, the language and quiz pauses.
- **Library**: saved episodes with chapter marks for each topic, speed 0.75-2x, sleep timer, delete, and
  storage used.
- The audio never leaves the phone. The server keeps only the script (small text).

## 2. What goes into the script (data that already exists)

Window: the last 7 days of `QuestionResponse` (server, lib/models.py:652). Every attempt already writes these
rows, with topic, concepts, correct and `misconception_id`.

1. **Most missed**: topics/concepts ranked by wrong answers in the window, then by the distractor's
   `misconception_id` frequency ("you picked the option that forgets the factor 2 three times").
   `_wrong_latest()` in src/repository/adaptive.py already finds questions whose latest answer is wrong.
2. **Weak topics**: accuracy below 60% with at least 4 attempts in the window, plus concepts with recent lapses
   from `concept_states()`. `opportunities()` (slow/rising) supplies an optional "almost there" segment.
3. **Grounding**: each segment cites 1-2 of the student's real questions with their stored explanation,
   hints and key_equations (PYQ rows have these), the misconception text, and optionally a KB snippet
   (agentcyto kb_search). The model rewrites this into speech. It must not bring in new facts, numbers
   or formulas that are not in the sources.
4. **Cold start**: fewer than 8 answers this week -> no recap. Show "Answer a few more questions this week"
   and offer a custom chapter podcast instead (paid tiers).

Script shape (JSON, so the phone can add pauses and chapter marks):
```
{ "title", "lang", "est_seconds",
  "segments": [ {"kind":"intro","text"},
                {"kind":"topic","topic","text","recall_q":{"ask","pause_s","answer"}},
                ...,
                {"kind":"outro","text"} ] }
```
Words per spoken minute (measured in P0, Google TTS at rate 1.0): **~175 for English** (en-IN 179, en-US 175),
**~150 for Hinglish/Hindi** (en-IN 155, hi-IN 149). Word budget = minutes x 170 (English) or x 150 (Hinglish).

**Speakable text rule**: no LaTeX, symbols or Markdown in the TTS text. Equations are written out in words
("E equals m c squared", "integral from zero to infinity"). The server runs a validator: it rejects `\`, `$`,
`^` and `_` and enforces the word budget within ±15%, then fixes the script once or fails it.

## 3. Tiers and models (user rule: heavy model only for Contributor, Pro gets light)

| | Free | Pro | Contributor |
|---|---|---|---|
| Weekly Recap | yes, 1/week, ~5 min | yes, up to 10 min | yes, up to 20 min |
| Recap script made by | **template, no AI** (recommended, see D1) | `light` | `heavy` |
| Custom podcasts | - | 3/day, 3-10 min, `light` | 10/day, 3-30 min, `heavy` |
| Two-voice dialogue style | - | - | yes |
| Languages | English, Hinglish | + others with a device voice | same |

New plan limits in lib/plans.py (env-overridable like the rest): `podcast_custom_per_day`,
`podcast_max_minutes`, `podcast_model` (`template` / `light` / `heavy`).
Contributor on `heavy` when the Claude quota runs out: queue it and say "ready in a while". Never quietly
drop to light, which matches the spirit of R7. `heavy-strict` is not needed: like the tutor, this is
personal content, not the shared bank (D2).

## 4. Server (outstagram-server)

- Table `PodcastScript(id, user_id, kind weekly|custom, config JSON, model, status queued|writing|ready|failed,
  script JSON, words, lang, week_start, error, created_at)`. Re-run scripts/supabase-lockdown.sql on both
  projects after adding it.
- `POST /me/podcasts` {kind, config} -> 202 + id. It runs detached the same way as the continuable tutor
  (server #97), so the student can leave the app. `GET /me/podcasts`, `GET /me/podcasts/{id}`, `DELETE`.
- The weekly recap is built **lazily** the first time the student opens the card in a new ISO week, so only
  active users cost anything. A Cloud Scheduler job is not needed in P1.
- Builder: `src/repository/podcast.py` (pick topics -> collect sources -> template or LLM -> validate).
  Prompts are tuned for spoken style and the kid-friendly tone for school users (school-level presets).
- Quota goes through the existing ai_quota/plans path. Every call is tagged `job=podcast` for gwstats.

## 5. Mobile (outstagram_mobile)

New packages: `flutter_tts` (Android `synthesizeToFile`, `getVoices` with `network_required`,
`getMaxSpeechInputLength`, `getEngines`), `just_audio` + `just_audio_background` (or `audio_service`) for
playback with the screen off: a media foreground service, notification and lock-screen controls.
Android manifest: `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, and a service with
`foregroundServiceType="mediaPlayback"` (Android 14+).

Turning the script into audio (on the device):
1. Pick a voice: en-IN for English and Hinglish (romanized), hi-IN for Devanagari. Prefer
   `network_required == false` voices so the files are made offline. If no voice fits: open the TTS settings
   intent ("install voice data") and fall back to reading the script as text.
2. Split each segment at sentence boundaries under `getMaxSpeechInputLength()` (about 4000 chars),
   `synthesizeToFile` one at a time -> `podcasts/<id>/NN.wav` in app documents (not external).
3. Playlist = the chunk files plus short silence/chime files for the recall pauses. Chapter marks = segment
   starts. There is no need to join the chunks into one file.
4. Size: 16-bit mono WAV at 22-24 kHz is about 2.6-2.9 MB/min (10 min ≈ 28 MB). P1 keeps WAV with a
   storage cap (keep the last 8 episodes, warn above 300 MB). P3: encode to AAC/m4a with a small MediaCodec
   platform channel (about 0.5 MB/min, no ffmpeg).
- Screens: Review tab card, Podcasts library, custom podcast sheet (paid), player with chapters, speed
  and sleep timer.
- Web: show the script, plus live browser `speechSynthesis` playback (no files). Later, low priority.

## 5a. Math to speech (the "math dictionary")

Problem: TTS voices are not trained on LaTeX. They skip `\frac{a}{b}`, spell out backslashes or read `^` as
"caret". Every formula must reach the TTS engine as plain spoken words. Three layers, best first:

1. **Make the script speakable at the source.** The script prompt asks for spoken math, and the validator
   (section 2) rejects leftover `\ $ ^ _ { }`. LLM output still drifts, so layer 2 always runs after it.
2. **Deterministic LaTeX -> speech pass on the server** (`lib/speakmath.py`), run on every script and
   available as a batch job for stored explanations/hints/key_equations (new column `spoken` per language,
   filled by the same job machinery as translation; re-stamped when the English text changes).
   - Engine: **Speech Rule Engine (SRE)**, the open-source MathJax/ChromeVox engine with the full ClearSpeak and
     MathSpeak rule sets (`latex-to-speech` npm wraps it: `x^2` -> "x squared", `\frac{a}{b}` -> "a over b").
     Run it as a small Node step in the job image (not in the request path). Check SRE's locale list for
     Hindi before relying on it for Devanagari. Hinglish uses the English rules.
   - On top of SRE, **our own physics/chemistry dictionary** (`data/speakmath/dict.yaml`, reviewed, versioned).
     It wins over SRE where exam language differs from generic math speech:
     - symbols: `\hbar` "h bar", `\nabla` "del", `\partial` "partial", `\infty` "infinity", `\propto`
       "is proportional to", `\approx` "is approximately", `\sim` "of the order of", `\langle\psi|` "bra psi",
       `|\psi\rangle` "ket psi", `\langle A\rangle` "expectation value of A", `\dagger` "dagger", `\otimes`
       "tensor", `\oint` "closed integral"
     - subscripts and superscripts by convention: `x_0` "x naught", `v_{max}` "v max", `T_c` "T c",
       `E_n` "E n", `a^{-1}` "a inverse", `x'` "x prime", `\dot x` "x dot", `\ddot x` "x double dot",
       `\hat n` "n hat", `\vec F` "vector F", `\bar x` "x bar"
     - units: `m\,s^{-1}` "metres per second", `kg\,m^{-3}` "kilograms per cubic metre", `eV` "electron volts",
       `\mu m` "micrometres", `^\circ C` "degrees Celsius", `\AA` "angstrom"
     - chemistry (`\ce{}` / mhchem): `H_2O` "H two O", `\rightleftharpoons` "is in equilibrium with",
       `Fe^{3+}` "F e three plus"
     - named results said by name when the pattern matches exactly: `E=mc^2` "E equals m c squared",
       `F=ma`, `PV=nRT`, `\hbar\omega` "h bar omega"
     - numbers: `3\times10^{8}` "3 times 10 to the 8", `1.6\times10^{-19}` "1.6 times 10 to the minus 19"
       (never "ten superscript")
     - ambiguity rules: `|x|` "absolute value of x" vs `|\psi\rangle` ket; `n!` factorial; `\sin^2\theta`
       "sine squared theta"; `\log`/`\ln`; derivatives `\frac{dy}{dx}` "d y by d x" (Indian classroom
       usage), `\frac{\partial^2 u}{\partial x^2}` "second partial of u with respect to x"
     - Greek letters with Indian classroom pronunciation where it differs ("mu", "nu", "xi" as "ksi", "phi" as
       "fi"), plus respellings so the TTS says them right ("psi" -> "sigh").
   - **Long formulas**: anything over ~25 spoken words becomes "the expression for <name>" plus one sentence
     on its structure. Reading a 40-term expansion aloud helps nobody. The full formula stays on screen
     (read-along).
3. **On-device fallback** (`lib/core/speech/speak_math.dart`): a compact port of the dictionary (same YAML
   exported to JSON as an asset) for anything that reaches the phone unspoken, e.g. offline packs or
   "listen to this explanation" on content that has no `spoken` column yet. Simpler than SRE: tokenise LaTeX,
   apply the dictionary, handle frac/sqrt/sup/sub recursively, strip whatever is left.

Quality gate: a **golden corpus** of the 500 most frequent LaTeX snippets in prod (questions, explanations,
key_equations; extracted by a read-only query) with hand-checked expected speech, run in server CI and in
`flutter test`. Every bug fix adds a line to the corpus. Spot-check by ear on the phone in P0 (Google
en-IN and hi-IN voices).

## 5b. Phones without a usable voice (old or de-Googled phones)

Note: Whisper is speech-to-*text*. For this we need the opposite, a small offline **text-to-speech** model.

Ladder (checked once, cached, re-checked after an app update):
1. **System TTS with an offline voice** (`flutter_tts` getEngines/getVoices, `network_required == false`):
   use it. Almost every Play-services phone has Google Speech Services.
2. **No usable system voice** -> offer a one-time download of a **bundled neural voice running on
   sherpa-onnx** (`sherpa_onnx` Flutter package: Android arm64 + armv7, fully offline):
   - default **Piper (VITS)**, the fastest family in public Android benchmarks (median real-time factor
     ~0.08 for a "low" voice on an 8 GB phone, i.e. 12x faster than playback). Voices: `hi_IN` (pratham /
     rohan medium) for Hindi; English via an Indian-English voice if one exists in piper-voices (check
     voices.json), else a neutral en_US/en_GB voice. About 20-65 MB per voice.
   - alternative **Matcha (icefall)**, also well faster than real time.
   - **Kokoro is not offered**: better voice, but ~300 MB and slower than real time even on an 8 GB phone
     (RTF ~1.1-2.4), so a 10-minute episode would take 10-25 minutes to synthesise.
   - Voice files are hosted in the public `pariksha` bucket (after checking each voice's licence/model card)
     and downloaded on Wi-Fi with a size prompt.
3. **Too weak -> no feature** (the user's rule). The podcast entry is hidden and the script is shown as text
   instead. Device gate, checked before offering the download:
   - RAM: `ActivityManager.MemoryInfo.totalMem` < 2 GB -> no.
   - ABI: needs `arm64-v8a`, or `armeabi-v7a` with ≥ 4 cores.
   - Free storage < 2x (model + one episode) -> ask to free space, don't download.
   - **Measured benchmark** after the download: synthesise a fixed 20-word sentence. RTF > 1.5 -> delete the
     model and hide the feature (a 10-min episode would take more than 15 min). RTF 0.5-1.5 -> allowed with a
     shorter length cap (5 min).
   The numbers are starting points. P0 measures them on the S22 and, if the user has one, an old phone.

## 6. Phases

- **P0 spike (half a day, on R5CT31BJ23N)**: flutter_tts synthesizeToFile on Samsung + Google TTS. Measure:
  max input length, offline en-IN/hi-IN voices, how a Hinglish romanized sentence sounds in en-IN vs hi-IN,
  seconds of synthesis per minute of audio, WAV size, screen-off playback via just_audio_background, and that
  headset play/pause works. Write the numbers into this doc.
- **P1 Weekly Recap**: PodcastScript table + builder (template for Free, light for Pro, heavy for
  Contributor) + validator + endpoints + tests; mobile card, synthesis, library, background player.
  Phone QA (one action per screenshot) on prod, using the QA account with a seeded week of answers.
- **P2 Custom podcasts**: config sheet, plan limits, paywall replies (402 with detail.upgrade), the
  Contributor two-voice dialogue (two device voices alternating by segment speaker).
- **P3 Polish**: AAC encoding, Hinglish scripts through the translation pipeline, "recap ready" local
  notification (the existing polling), auto-download on Wi-Fi + charging (WorkManager), web read-along.

## 6a. P0 spike results -> [podcast-p0.md](podcast-p0.md)

Short version (S22, 2026-12-19): only **Google TTS** is usable (Samsung TTS is hidden from apps and fails);
offline en-IN and hi-IN voices exist; RTF ~0.04 (10 min of audio in ~25 s); 175-179 wpm English, ~150 Hinglish;
WAV 24 kHz mono 2.88 MB/min; **over 4000 chars synthesis hangs** (chunk + timeout); raw LaTeX is spelled out
(the §5a pass is required); screen-off playback and the media play/pause key work; the user confirmed by ear.
Open: en-IN vs hi-IN for Hinglish, ml/ta/te/bn offline voices, a real BT headset, an old phone.

## 7. Open decisions (recommended default first)

- D1 Free tier: **template recap with no AI** (stitch stored explanations + spoken-math converter; zero model
  cost) / light model for everyone / no recap for Free.
- D2 Contributor model: **`heavy`, queue when exhausted** / `heavy-strict` (shares the Opus quota with
  the PYQ runs).
- D3 Length caps: **5 / 10 / 20 min recap; Pro custom up to 10, Contributor up to 30**.
- D4 Two-voice dialogue (NotebookLM-like) for Contributor in P2, or later.
- D5 If the device has no usable voice: **text-only script** / server-side TTS (costs money, so not without
  a yes).

## 8. MAYBE - making the mistake fix even better (existing products + local, non-AI features)

What others do (from app store listings, 2026-12; vendor claims, not verified):
- **Two-host "audio overview" from your sources**: Google NotebookLM (has an interactive mode where you
  break in with a question), Adobe Acrobat Student Spaces podcast (Android, two speakers), Podix, Podit,
  DocuCast AI. They all work from documents. **None found that builds audio from the student's own wrong
  answers**, which is our angle.
- **Error notebooks / mistake books** (popular in East Asia: "错题本"): KinetStudy (photo -> wrong answers go
  into a local mistake notebook; redo rounds drop what you now get right), ExamPaper (stitch wrong questions
  into new printable papers), Homework Scanner (scan a paper, erase the answers, reprint for practice),
  Error Note (printable with or without answers), Math Error Lab (diagnose why it failed, then write a
  correction + prevention plan), MistakeBook.
- Well known: Anki/FSRS spaced repetition (local scheduling), Duolingo-style "practise your mistakes" hub,
  Photomath-style animated step-by-step solutions, Brilliant-style interactive sliders.

Ideas for us, ordered by value/effort. Items marked [local] run on the phone with no AI:
1. **Spoken-math converter** [local]: rule-based LaTeX -> speech (MathSpeak/ClearSpeak-style rules for
   fractions, powers, Greek letters, integrals, vectors). This lets the student **listen to any stored
   explanation** offline on every tier, and it is the engine behind the free template recap. Highest leverage.
2. **"Why did I miss it?" one-tap tag** [local] after a wrong answer: concept / calculation slip / misread /
   ran out of time / guessed. Stored on QuestionResponse, it feeds the recap ("2 of your misses were
   misreads - slow down on 'NOT' questions") and an error-type chart. Math Error Lab's reflection, minus the typing.
3. **Redo rounds in the error notebook** [local]: a mistake leaves the notebook only after 2 correct redos on
   different days (a KinetStudy-like cycle, fits review-mix Phase 2 RecallCard).
4. **FSRS scheduling for recall cards** [local]: swap the fixed x2.5 interval for FSRS (open-source
   algorithm; check that a Dart port exists before relying on it). Better timing with the same data.
5. **Lock-screen recall from the podcast** [local]: during a recall pause, the headset "next" button means
   "I got it" and "previous" means "missed". The answer is written back as a recall-card result. Learning
   on a walk, no screen.
6. **Printable mistake sheet** [local]: the week's wrong questions as a PDF (pdf package), answers on the last
   page, for offline/paper revision (ExamPaper / Error Note idea). Good for CBSE students.
7. **Calibration view** [local]: "confident but wrong" = answered fast (< 0.5x topic median) and wrong. A
   heatmap of topic x week, plus a simple chart. These are the most dangerous mistakes and should go first
   in the recap.
8. **What-if sliders** [local]: for formula/NAT questions with key_equations, sliders change one variable
   and the result updates live (math_expressions-style evaluation on the phone). Brilliant-like intuition
   without a model. Units shown so dimension mistakes are visible.
9. **Distractor replay**: show the option the student picked next to its misconception text and the correct
   reasoning step it skipped (data exists for forge questions; PYQs need misconception tagging).
10. **Mistake of the day home widget** (home_widget is already a dependency): one missed question; tapping
    it opens the redo.
11. Later/AI: interactive "raise your hand" during the podcast (tutor question at a timestamp, like the
    NotebookLM interactive mode); Manim clips (M7) for top-missed concepts as video chapters.
