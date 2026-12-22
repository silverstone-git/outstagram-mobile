# Mistake Podcast ("Weekly Recap" audio) - plan

Status: PLAN (2026-12-18). **P0 spike done 2026-12-19** (every observation in [podcast-p0.md](podcast-p0.md)).
**User decisions D1-D5 and the voice choice taken 2026-12-19** (§7); the plan below follows them. P0b done. **P1 server slice 1 live 2026-12-19** (outstagram #113, prod
outsie-00156): speakmath + the deterministic recap (§2a) for every tier, `PodcastScript`, `/me/podcasts` (§6 P1 status).
**P1 mobile player built 2026-12-19** (outstagram-mobile #74, QA'd on the S22): §5 "Built (P1)" below. Server
#114 adds `show` per question part (original Markdown + LaTeX for the read-along), #115 the duration fix.
Related: review-mix.md (Daily Review 2.0), i18n.md (Hinglish),
lib/plans.py (tiers), agentcyto/docs/gateway.md (model aliases).

Theme (user, 2026-12-18): make fixing mistakes better. Each week we write a short spoken recap of the
student's most-missed and weakest topics. Where the phone can do it, its own text-to-speech engine turns the
script into an audio file that is saved and plays offline with the screen off (on a walk, for example).
Pro and Contributor users can also build their own podcasts and pick the topics, length and so on.

## 1. What the student gets

- **Weekly Recap** card (Review tab + Activity entry): "Your week in about 10 minutes - the questions you missed
  and how to fix them". **Every tier gets it** (Free without AI, §2a). Tap -> the script arrives -> the phone turns
  it into audio once (progress bar) -> it is saved in the library -> plays offline with lock-screen and headset
  controls (play/pause, stop, **previous/next topic**).
- **Custom podcast** (Pro / Contributor): pick the source (my mistakes / weak topics / a chapter / an exam
  preset / chosen topics), the length, the style, the language and quiz pauses.
- **Library**: saved episodes with chapter marks for each topic, speed 0.75-2x, sleep timer, delete, and
  storage used. The recap script can also be **downloaded as a .txt** (always; it is the only form on phones that
  cannot make audio, §5b).
- Between topics: either **the second voice takes over** (two-voice style) or, where a language has only one
  voice, **a few seconds of calm music** so it never drones on (§5c).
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
   or formulas that are not in the sources, **except** as allowed for insights, shortcuts and what-ifs in §2b.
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

## 2a. Free recap: deterministic, no AI (decision D1)

No model is called for Free. The recap is stitched from content we already store and reviewed:
1. Pick the latest-wrong questions of the last 7 days, ranked as in §2 (most-missed topic first, "confident but
   wrong" first if the calibration signal exists). Add questions until the spoken word count reaches the
   ~10-12 minute target (§3, D3): about 1,500-2,000 words at 150-175 wpm.
2. Per question, a segment built from fixed templates plus stored text:
   - template line: "Question 2, from Electromagnetic Theory. You picked B. The right answer is C."
   - the **stored explanation** in the student's explanation language (the Hinglish translation if they use
     Hinglish), shortened by rule if needed: first the key step and the correction, then the rest while the
     budget allows. The priority is the meaning and the correction, not the length.
   - the misconception text of the option they picked, where we have it ("This option forgets the zero-point
     energy").
   - key_equations by name plus their spoken form ("The formula to remember: E naught equals h bar omega by two").
3. Everything goes through the **math dictionary** (§5a, layers 2-3: `lib/speakmath.py` on the server, the Dart
   port on the phone). Markdown is stripped. The validator from §2 runs (no `\ $ ^ _ { }` left).
4. Template phrases ("Question 2, from …", "You picked …", intro, outro) are a small fixed catalog,
   translated once like UI strings (light model allowed; R7 does not cover UI strings).
5. Music interludes between questions (§5c). Free is single-voice.
6. Same script JSON shape as §2, so the phone code is shared with the AI tiers. Building it costs no tokens, so it
   can run lazily on open like the AI ones.

The phone does the TTS, as for every tier. If it can't (§5b), the student gets the same script as a .txt.

## 2b. AI script style (user, 2026-12-19): encouraging, detailed, never robotic

Applies to the AI scripts (Pro `light`, Contributor `heavy`, custom podcasts). The user's words: not too robotic,
encouraging, with details about the topic, insights, shortcuts and what-ifs.

- **Tone:** a warm tutor talking to one student, not a news reader or a list. Name what they got right before what
  went wrong; frame mistakes as normal and fixable ("this one trips up most people"). Vary sentence length, use
  "you", ask the student to pause and think. School users get the kid-friendly level; PG users a normal adult tone.
  No empty praise, no filler, no "In this segment we will".
- **Each topic segment carries, in this order** (spoken, not as headings): (1) the mistake and the correction,
  plainly; (2) **details**: the idea behind it, why it is true, where it shows up in the syllabus; (3) **an
  insight**: the one thing that makes it click (a physical picture, a limiting case, a dimension check, a common
  trap); (4) **a shortcut**: a faster way to get or check the answer in an exam (elimination, symmetry, units,
  an order-of-magnitude check); (5) **a what-if**: change one thing and reason about what happens ("what if the
  mass doubled?"), then answer it; (6) the recall question (`recall_q`) with a pause.
- **Accuracy guard (keeps §2's grounding):** details, insights, shortcuts and what-ifs may only (a) restate or
  derive from the sources' formulas and explanations (a what-if that doubles a quantity in a source formula is
  fine), or (b) use a fetched KB snippet, cited in the script JSON (`refs`). No other new numbers, constants or
  formulas. The validator checks that every number in the script appears in the sources or follows from a source
  formula the script names; the heavy tier also self-checks each what-if's answer.
- **Length:** these parts are why a recap reaches ~10-12 minutes (D3); if the word budget is tight, drop
  what-ifs first and keep the correction and the insight.
- **Script JSON:** a topic segment gets optional `parts: [{"kind": "correction|details|insight|shortcut|what_if",
  "text"}]` so the player can show them in read-along and the two voices can split them (B asks the what-if, A
  answers). The Free deterministic recap (§2a) has no AI parts; it uses the stored explanation and hints only.
- **Golden scripts:** P1 keeps 3-4 hand-checked example scripts (English, Hinglish, a school topic, a PG topic) as
  few-shot examples and as a review checklist for this style.

## 3. Tiers and models (decisions D1-D4, user 2026-12-19)

| | Free | Pro | Contributor |
|---|---|---|---|
| Weekly Recap | yes, 1/week | yes, 1/week | yes, 1/week |
| Recap length | **~10-12 min for everyone** (soft target, not a hard cap; D3) | same | same |
| Recap script made by | **deterministic, no AI** (§2a, D1) | `light` | **`heavy`; queued when the quota runs out; if it is still queued after the wait limit, made on `light`** (D2, revised 2026-12-19) |
| Voices | one voice + music interludes | **two voices** if the language has ≥ 2 usable offline voices, else one voice + music interludes (D4) | same as Pro |
| Custom podcasts | - | 3/day, up to 10 min, `light` | 10/day, up to 30 min, `heavy` |
| Phone can't make audio | model download by RAM tier (§5b, D5); too weak -> script .txt | same | same |

The custom-podcast lengths were not discussed again on 2026-12-19, so they stay as first planned.

Languages (voice choice, user 2026-12-19): **English uses an en-IN voice. Hinglish and Hindi both use the hi-IN voice
reading Devanagari text.** The user found `hi-IN` on romanized Hinglish slightly better than `en-IN`, and the
Devanagari sample the best of all. So Hinglish scripts are written in romanized Hinglish (as shown on screen)
and **transliterated to Devanagari for speech only**, keeping English technical words as they sound
("हार्मोनिक ऑसिलेटर", "ज़ीरो पॉइंट एनर्जी"). Hindi scripts are Devanagari already. **Bengali, Malayalam, Tamil and Telugu are released** (user,
2026-12-19) after two outside review passes, with the fixes in
[podcast-voice-review-results.md](podcast-voice-review-results.md) and an "AI voice, beta" note. Key speech-text
rule from the review: an English technical term the voice mangles goes **in Latin letters** inside the native
sentence. The other languages wait for a review.

New plan limits in lib/plans.py (env-overridable like the rest): `podcast_custom_per_day`,
`podcast_max_minutes` (custom only), `podcast_model` (`template` / `light` / `heavy`), `podcast_two_voice` (bool).
Contributor on `heavy` (built 2026-12-22): the call takes ~80 s, longer than the app's 60 s wait, and Cloud Run throttles
work after a reply. So the light recap is served at once with `can_upgrade: true`, and the app calls
`POST /me/podcasts/{id}/upgrade` (3 min timeout), which rewrites the extras on `heavy`. Quota out or a failure: the light
recap stays, retried after 10 min, at most 6 times. This replaces the planned queue and `podcast_heavy_wait_minutes`. `heavy-strict` is not
needed: like the tutor, this is personal content, not the shared bank (D2).

## 4. Server (outstagram-server)

- Table `PodcastScript(id, user_id, kind weekly|custom, config JSON, model, status queued|writing|ready|failed,
  script JSON, words, lang, week_start, error, created_at)`. Re-run scripts/supabase-lockdown.sql on both
  projects after adding it.
- `POST /me/podcasts` {kind, config} -> 202 + id. It runs detached the same way as the continuable tutor
  (server #97), so the student can leave the app. `GET /me/podcasts`, `GET /me/podcasts/{id}`, `DELETE`.
- The weekly recap is built **lazily** the first time the student opens the card in a new ISO week, so only
  active users cost anything. A Cloud Scheduler job is not needed in P1.
- Builder: `src/repository/podcast.py` (pick topics -> collect sources -> template or LLM -> validate).
  Prompts are tuned for spoken style and the kid-friendly tone for school users (school-level presets), and
  follow §2b (encouraging; details, insight, shortcut, what-if per topic).
- Quota goes through the existing ai_quota/plans path. Every call is tagged `job=podcast` for gwstats.

## 5. Mobile (outstagram_mobile)

**Built (P1, 2026-12-19):** `lib/features/podcast/`: `podcast_api.dart` (weekly/text/delete, 409 → `RecapNotReady`),
`podcast_models.dart` (script, `QuestionShow`/`ReadItem`, `chunkText` ≤ 3500 chars, `planChapters`), `wav.dart`
(read/resample/mix/concat, pure), `podcast_builder.dart` (Google TTS offline voice, 60 s timeout + one retry per chunk,
music decoded once by `MainActivity.decodeAudio` (MediaCodec → 24 kHz mono PCM, cached `<cue>.v1.pcm`), one WAV per
chapter, `manifest.json` under `<docs>/podcasts/<id>/`), `podcast_player.dart` (one just_audio player, chapters =
playlist so lock-screen previous/next = topic; `current` ValueNotifier), `podcast_screen.dart` (`/podcast`: make card
with progress, player hero, chapters, read-along, saved episodes, .txt). Entry: "Weekly recap" card under Daily review.
- **Read-along shows maths, never the spoken words** (user, 2026-12-19): each question part carries `show` (stem,
  picked/right options, misconception, explanation, key equations as stored). Stem/options render with `MathText`,
  the explanation with `TutorMarkdown(cleanLatex(…))` (it is Markdown). Intro/topic/outro lines are plain text.
  Scripts built before server #114 have no `show` and fall back to the spoken text ("Rebuild" in the menu fixes it).
- **Look** (user: "improve the design"): teal→blue cover tile (`Brand.logoTeal`→`Brand.iceDeep`), dark hero with a
  faint teal wash, the neon green only for accents and the play button. **Never a neon fill behind text** (the first
  build used `primaryContainer` for the current chapter: unreadable); the current chapter gets a 3 px accent bar.
- Measured on the S22: 12 questions / 5 topics = 13:45 of audio, 39.8 MB WAV, built in ~1 min. Speech ran at ~153
  effective wpm (formulas are slower than prose) plus ~143 s of music; server #115 counts both.

Original plan notes:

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
   - **Built 2026-12-19 (outstagram#112) in pure Python, not SRE:** tokenizer + parser + word renderer driven by
     `lib/speakmath_dict.yaml`; `speak`, `speak_text`, `speak_equation`. 500-snippet golden corpus of real prod
     LaTeX in `tests/speakmath_golden.json` (`tests/test_speakmath.py`, CI); regenerate the draft with the
     workspace `scripts/podcast/build_golden.py` and review the diff. SRE stays an option only if the corpus
     shows gaps (batch job only). Differences from the plan below: `|x|` is "modulus of x", `\frac{\partial^2
     u}{\partial x^2}` is "partial squared u by partial x squared", no "psi"/"phi" respellings yet (by-ear check
     open), dictionary lives in `lib/` (the Dockerfile only copies lib/ and src/).
   - (Original plan) Engine: **Speech Rule Engine (SRE)**, the open-source MathJax/ChromeVox engine with the full ClearSpeak and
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

## 5b. Phones without a usable voice (decision D5)

Note: Whisper is speech-to-*text*. For this we need the opposite, a small offline **text-to-speech** model.

Ladder (checked once, cached, re-checked after an app update):
1. **System TTS with an offline voice** (`flutter_tts` getEngines/getVoices, `network_required == false`): use it.
   On the S22 only Google TTS is usable (Samsung TTS is hidden from apps; podcast-p0.md).
2. **No usable system voice -> download an efficient open-weights TTS model** (Hugging Face, run on-device with
   **sherpa-onnx**, the `sherpa_onnx` Flutter package: Android arm64 + armv7, fully offline). **The model is
   recommended by the phone's memory tier** (table below), from a recommendation list the server keeps up to date
   (an admin AI job, below). Downloaded on Wi-Fi with a size prompt, sha256-checked, from the public `pariksha`
   bucket (we mirror each approved file after its licence check).
3. **Too weak for any model -> no audio.** The podcast card offers **the recap script as a .txt** to download and
   read (D1: "we just hand them the recap script"), and the script is shown in the app.

**Memory tiers (starting points; P2b measures and adjusts them):**

| Tier | Device | Recommended model class | Size |
|---|---|---|---|
| T0 | RAM < 2 GB, or neither arm64 nor armv7 with ≥ 4 cores, or free storage < 2x (model + one episode) | none: script .txt | - |
| T1 | 2-3 GB | smallest fast voice, e.g. Piper (VITS) `x_low`/`low`, 16 kHz | ~20-30 MB |
| T2 | 3-6 GB | Piper `medium` or Matcha (icefall), 22 kHz | ~60-80 MB |
| T3 | ≥ 6 GB | the best-sounding model that passes the benchmark (Piper `high`, newer finds from the scout job) | up to ~150 MB |

Kokoro (~300 MB, RTF 1.1-2.4 on 8 GB phones in public benchmarks) stays out unless a faster export appears;
the scout job re-checks.

**Benchmark after every download:** synthesise a fixed 20-word sentence. RTF > 1.5 -> delete the model, drop one
tier and retry once, else fall to T0 (script .txt). RTF 0.5-1.5 -> allowed, but synthesis runs as a background job
with a "your recap is being prepared" notification (D3 keeps ~10 min for everyone, so length is not cut).

**Recommendation list (server):** table `TtsModel(id, hf_repo, revision, file_url, sha256, size_mb, family
piper|matcha|vits|kokoro|other, sample_rate, langs[], tier, licence, licence_ok, measured_rtf JSON per test phone,
status proposed|approved|retired, notes, reviewed_by, created_at)`. `GET /tts/models?ram_mb=&abi=&lang=` returns
the approved model for the device's tier and language (and the next tier down as a fallback). The app checks it
monthly. An already-downloaded voice is only replaced when the student taps "Update voice".

**Admin AI job "TTS model scout"** (startable from outstagram admin like the other jobs; also safe to run on a
monthly schedule later):
1. Search the Hugging Face Hub API for text-to-speech models with ONNX/sherpa-onnx exports for our languages (en,
   hi, then ml, ta, te, bn, …), updated recently, sorted by downloads/likes. Include the sherpa-onnx release
   assets list (k2-fsa) and piper-voices `voices.json`.
2. For each candidate, fetch the model card and file sizes. The **heavy model** judges it critically: does the
   licence allow commercial redistribution in an app; which languages and speakers; size per tier; is the
   architecture supported by sherpa-onnx; any reported RTF or quality numbers; red flags (non-commercial, voice
   cloning of real people, missing card).
3. Write or refresh rows as `proposed`, with the reasoning and a suggested tier. The job **keeps the
   recommendations updated automatically** (the user's ask). Going live needs one click to approve in admin
   (recommended, because a model is a download to students' phones and a licence question).
   `PODCAST_TTS_AUTO_APPROVE=1` would skip that click, but it's off by default.
4. Approve -> the file is mirrored to `pariksha`, the sha256 is stored, the row becomes the tier's recommendation,
   and the previous one is retired (kept for phones that have it).
5. Tagged `job=tts_scout` for gwstats; it costs a few heavy calls per run.

## 5c. Audio assembly: two voices, music interludes, chapters (decision D4, P0 findings)

- **Episode = playlist** of chunk WAVs (each under ~3,500 chars, every `synthesizeToFile` call with a timeout; see
  podcast-p0.md "Input length limit") plus music. **Revised P0b:** the user's cues put speech *over* the music's
  fade (intro: speech at 12 s of 15), and just_audio_background allows only one player, so music can't be a
  separate playlist item that overlaps. P1: decode each bundled OGG once to 24 kHz mono PCM (Android
  MediaExtractor/MediaCodec through the existing platform channel, cached), then **mix in Dart** the music clip +
  the first speech chunk of the next topic into one WAV per chapter start. The rest of a chapter stays plain chunk
  WAVs. Playlist items = chapters' parts; previous/next jump to chapter starts.
- **Two voices (Pro + Contributor):** the script marks a `speaker` (A/B) per segment. Script prompts write it as a
  short exchange: A explains, B asks the student's likely question or states the correction. Each speaker is a
  different offline voice of the same locale. Google TTS on the S22 has 4 local voices each for en-IN
  (`ena/enc/end/ene`) and hi-IN (`hia/hic/hid/hie`). **Default pairs (user, by ear, 2026-12-19): en-IN `ena`
  (female, A) + `ene` (male, B); hi-IN `hic` (female, A) + `hid` (male, B)** (genders by measured pitch:
  ena 238 Hz, ene 162, hic 270, hid 133). Stored as the default per locale; the student can swap. Voices of one
  locale differ ~20% in speed at the same rate: set the rate per voice so the speakers keep one tempo. A locale with fewer than 2 usable offline voices falls
  back to one voice + music interludes.
- **Music interludes:** calm, slightly somber instrumental music between topics (not between every sentence),
  plus an intro and an outro. **Made 2026-12-19** (podcast-music.md §5, `assets/podcast/cues.json`): intro/outro
  15 s (fade 10-15; speech at 12 over the intro, none over the outro, which follows the conclusion), interlude_01-03 20 s (fade 15-20, speech at 17), interlude_04 a 2 s sting
  (between two points of one topic), interlude_05 17 s (**always the last interlude, before the conclusion**). They are pre-made once and **bundled as assets** (small, ~6-8
  clips), not generated per episode. Source: the user generates them with Google's music tools on their phone
  from [podcast-music.md](podcast-music.md); we check the terms, normalise the loudness to the voice and trim.
  Free recaps always use interludes; two-voice episodes use them between topics too, only shorter.
- **Lock screen and headset:** P0 showed no previous/next because it played single files. **P0b: with a
  multi-item playlist, just_audio_background shows previous/next on the lock screen and they work (user,
  2026-12-19)**, so no extra audio_service code is needed. P1 makes the items chapters so previous/next = topic.
  A real headset is still untried.
- Read-along: the player shows the current segment's text (formulas rendered) while it plays.

## 6. Phases

- **P0 spike: DONE 2026-12-19** -> [podcast-p0.md](podcast-p0.md).
- **P0b (next, small, no AI cost except the review):**
  1. Extend the spike: samples for ml-IN, ta-IN, te-IN and bn-IN (the reference texts in podcast-voice-review.md),
     the Hinglish text transliterated to Devanagari on hi-IN, and **all 4 local voices** of en-IN and hi-IN for the
     two-voice pairing. Also record per locale: number of offline voices (decides two voices vs music per language).
  2. Hand the files + [podcast-voice-review.md](podcast-voice-review.md) to an audio-capable, critical model (the
     user can't judge ml/ta/te/bn). Its verdict decides which languages get audio.
  3. The user picks the two-voice pair for en-IN and hi-IN by ear.
  4. The user generates the music clips from [podcast-music.md](podcast-music.md); we trim, normalise and bundle them.
  5. A lock-screen previous/next test in the spike (audio_service MediaControls) so P1 knows which package to use.
- **P1 Weekly Recap, all tiers:**
  - server: `lib/speakmath.py` + `data/speakmath/dict.yaml` + golden corpus (§5a; Free depends on it), the
    deterministic Free builder (§2a), the light (Pro) and heavy-queued (Contributor) builders, the validator,
    Devanagari speech text for Hinglish/Hindi, `PodcastScript` + `/me/podcasts`, the .txt download, tests.
  - **Server status 2026-12-19:** DONE = speakmath (#112), the deterministic builder + validator +
    `PodcastScript` + routes + .txt + export (#113, `src/repository/podcast.py`, prod outsie-00156, lockdown run).
    API: `POST /me/podcasts/weekly {lang?, refresh?}` -> `{id, status, model:"template", week_start, script}`;
    409 `{code: cold_start|nothing_to_review, answered, needed, message}`; `GET /me/podcasts`, `GET
    /me/podcasts/{id}`, `GET /me/podcasts/{id}.txt`, `DELETE /me/podcasts/{id}`. Script = §2 shape plus
    `voice_locale`, `speech_script` (Latn/Deva), `voices`, `music`, `words`, `questions`, `stats`; topic segments carry
    `parts: [{kind:"question", question_id, text}]` (one chapter part per question; music goes between topics).
    Every tier gets the template recap until the AI builders land. Prod dry run (read-only, 2026-12-19): 40
    answers -> 12 questions, 1,737 words, ~10.2 min, no markup left. Templates exist for en, hi-Latn, hi; other
    languages fall back to all-English for now.
    **Server open:** template catalog for bn/ml/ta/te (light model, like UI strings); Devanagari speech text for
    hi-Latn (today `speech_script: "Latn"`, the phone reads it with hi-IN); the heavy builder (§2b; the light one is DONE 2026-12-22, outstagram#129: one call per recap adds an
    `insight` part per topic, numbers not in the sources are dropped, Pro + Contributor, custom podcasts not yet); by-ear check of speakmath psi/phi/single "a".
  - mobile: synthesis with chunking + timeouts, two-voice alternation, music interludes, chapters with lock-screen
    previous/next, library, player, read-along, the .txt fallback, and the Dart speak_math port.
  - Phone QA (one action per screenshot) on prod, using the QA account with a seeded week of answers.
- **P2 Custom podcasts**: config sheet, plan limits, paywall replies (402 with detail.upgrade). Done (server #123,
  mobile #80). Scripts not yet rendered to audio are listed under "Not made into audio yet" (last 7 days, from
  `GET /me/podcasts`, mobile #88); tapping one opens it for rendering.
- **P2b Phones without a voice (D5)**: sherpa-onnx integration, memory tiers, benchmark gate, `TtsModel` +
  `GET /tts/models`, the admin **TTS model scout** job, mirroring approved files to `pariksha`.
- **P3 Polish**: AAC encoding (DONE 2026-12-22: chapters WAV -> 64 kbps AAC .m4a via Media3 Transformer,
  android AudioEncoder.kt; the WAV stays if encoding fails), "recap ready" local notification (the existing polling), auto-download on Wi-Fi +
  charging (WorkManager), web read-along, more languages as the review clears them.

## 6a. P0 spike results -> [podcast-p0.md](podcast-p0.md)

Short version (S22, 2026-12-19): only **Google TTS** is usable (Samsung TTS is hidden from apps and fails);
offline en-IN and hi-IN voices exist; RTF ~0.04 (10 min of audio in ~25 s); 175-179 wpm English, ~150 Hinglish;
WAV 24 kHz mono 2.88 MB/min; **over 4000 chars synthesis hangs** (chunk + timeout); raw LaTeX is spelled out
(the §5a pass is required); screen-off playback and the media play/pause key work; the user confirmed by ear.
User review: hi-IN Devanagari sounded best (now the Hinglish + Hindi voice); the lock screen has pause/stop but
**no previous/next** (P1 adds them, §5c). Open: ml/ta/te/bn (outside review), a real BT headset, an old phone.

## 7. Decisions (user, 2026-12-19)

- **D1 Free tier: no AI podcast and no AI recap.** Free gets a deterministic recap: the last few explanations of
  wrong questions, converted to speakable text by the math dictionary, spoken by the phone's own TTS, stitched
  with short calm music segments (§2a, §5c). If the phone has no Google TTS and can't run an open-weights model
  either, the student gets the recap script as a .txt to download and read.
- **D2 Contributor: `heavy`, queued when the quota is exhausted.** Revised by the user (2026-12-19 late): if the
  request **stays queued** because the quota is still exhausted, **fall back to `light`** instead of waiting on.
  Wait limit `podcast_heavy_wait_minutes`, default 120 (our default, not the user's; change if asked); the row
  keeps `model=light` so it is visible.
- **D3 Length: ~10 minute recaps for everyone, not a hard limit,** in the 10-12 minute ballpark. Conveying the
  meaning and the corrections is the priority, not hitting a length.
- **D4 Two voices for Pro and Contributor**, where the language has two usable voices. Where it doesn't, a few
  seconds of calm music between points and topics so it isn't monotonous. The music is pre-recorded once (the user
  makes it with Google's music tools on their phone; prompts in podcast-music.md).
- **D5 No TTS on the device: download an efficient Hugging Face model** suited to the phone's memory (memory
  tiers for the recommendation), kept current by an **AI job startable from outstagram admin** that discovers new
  models worth recommending (§5b).
- **Voice:** Hinglish and Hindi both use the hi-IN voice reading Devanagari (`tts_hi-IN_hindi_deva.wav` was the
  best; hi-IN on romanized Hinglish was slightly better than en-IN; both romanized ones had imperfections).
- **AI script style (later the same day):** not robotic; encouraging; details about the topic; insights,
  shortcuts and what-ifs (§2b).
- **Hindi speech text:** "harmonic" in Latin letters inside the Devanagari sentence sounds right on hic and hid
  (user by ear, pass 3), so the Latin-letters rule for mangled English terms covers Hindi too.
- **Other languages:** the user can't review Malayalam, Tamil, Telugu or Bengali audio. A critical,
  audio-capable model reviews them from a brief that says exactly what was meant to be spoken and what quality we
  expect ([podcast-voice-review.md](podcast-voice-review.md)).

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
