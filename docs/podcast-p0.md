# Mistake Podcast - P0 spike results (2026-12-19)

Plan: [podcast.md](podcast.md) (§6 phases, §5 mobile, §5a math to speech, §5b phones without a voice). This file
records everything observed in the P0 spike, so P1 starts from measured facts.

**Device:** Galaxy S22 (SM-S901E, serial R5CT31BJ23N), Android 16, build BP2A.250605.031.A3.S901EXXSEGZK5.
Google Speech Services `googletts.google-speech-apk_20261109.02`; Samsung TTS (`com.samsung.SMT`) 3.5.02.65 with
language packs en-US, es-MX and pt-BR only.

**Spike:** `tool/spikes/podcast_tts_spike.dart` (excluded from `flutter analyze`). It ran as a throwaway debug app
`com.cyto.ttsspike` (its own package, not the real app) with flutter_tts 4.2.5, just_audio 0.10.6 and
just_audio_background 0.0.1-beta.17. On launch it lists engines and voices, synthesises fixed texts to WAV with
`synthesizeToFile(text, fullPath, true)` after `awaitSynthCompletion(true)`, times each call, parses the WAV
header, and writes `app_flutter/spike/report.json`. Read it with
`adb exec-out run-as com.cyto.ttsspike cat app_flutter/spike/report.json`. Buttons play the files through
just_audio_background. To rebuild: `flutter create --org com.cyto --project-name ttsspike --platforms android`,
`flutter pub add flutter_tts just_audio just_audio_background path_provider`, copy the file to lib/main.dart, and
apply the manifest and MainActivity changes listed under "Manifest" below.

## Engines and voices

- `getEngines` returns **only `com.google.android.tts`**, even with a `<queries>` entry for
  `android.intent.action.TTS_SERVICE` in the manifest. Yet `cmd package query-services -a
  android.intent.action.TTS_SERVICE` shows Samsung's `com.samsung.SMT.SamsungTTSService` registered, so Samsung
  hides it from third-party apps.
- Forcing `setEngine('com.samsung.SMT')` returned null, `getVoices` still returned Google's 474 voices (so the
  switch never happened), and all 7 `synthesizeToFile` calls returned 0 with no file written. **Samsung TTS can't
  be used. Use Google TTS and offer no engine picker.** Phones without Google TTS go to the podcast.md §5b ladder.
- Google TTS: 474 voices across 81 locales. Indian locales present: bn-IN, en-IN, gu-IN, hi-IN, kn-IN, ml-IN,
  mr-IN, pa-IN, ta-IN, te-IN, ur-IN (plus bn-BD, ur-PK). The spike only checked offline flags for en-IN and hi-IN;
  the other Indian languages (ml, ta, te, bn in our i18n) still need that check.
- en-IN: offline `en-in-x-ena/enc/end/ene-local` and `en-IN-language`; online `en-in-x-ena/enc/end/ene-network`
  (`network_required == 1`).
- hi-IN: offline `hi-in-x-hia/hic/hid/hie-local` and `hi-IN-language`; online `hi-in-x-hia/hic/hid/hie-network`.
- Every one of these voices reports `quality: high`, `latency: low`. The spike used `en-in-x-enc-local`,
  `hi-in-x-hia-local` and `en-us-x-tpf-local`, so **every number below is fully offline**.
- Voice choice rule for P1: pick a `*-local` voice (`network_required == 0`) of the wanted locale, and keep the
  student's pick in prefs.

## Synthesis (rate: `setSpeechRate(0.5)`, which flutter_tts maps to the engine's normal 1.0)

| Text | Voice | Words | Synth time | Audio | RTF | WPM | File |
|---|---|---|---|---|---|---|---|
| English recap, 155 words of plain prose | en-IN enc-local | 155 | 2.00 s | 51.9 s | 0.039 | 179 | 2.49 MB |
| Same recap | en-US tpf-local | 155 | 2.63 s | 53.1 s | 0.050 | 175 | 2.55 MB |
| Hinglish (romanized), 33 words | en-IN enc-local | 33 | 0.49 s | 12.8 s | 0.038 | 155 | 0.61 MB |
| Same Hinglish | hi-IN hia-local | 33 | 1.26 s | 13.3 s | 0.095 | 149 | 0.64 MB |
| Hindi in Devanagari, 23 words | hi-IN hia-local | 23 | 0.36 s | 9.3 s | 0.039 | 149 | 0.44 MB |
| Math already in words ("E equals m c squared…", "x naught, x dot, x double dot, n hat") | en-IN enc-local | 47 | 0.64 s | 16.2 s | 0.039 | 174 | 0.78 MB |
| Raw LaTeX `E = mc^2, \frac{\hbar\omega}{2}, x_0, \psi(x)` | en-IN enc-local | 6 tokens | 0.23 s | 6.7 s | 0.035 | 54 | 0.32 MB |

(In a first run the hi-IN Hinglish synthesis took 1.60 s, RTF 0.12; the other numbers repeated within ±10%.)

- **Speed:** RTF ~0.04, about 25x faster than playback. A 10-minute episode takes roughly 25 s (up to ~60 s for
  hi-IN on romanized text). An in-app progress bar is enough; synthesis needs no WorkManager or background job.
  hi-IN reading romanized Hinglish is 2.5-3x slower than en-IN on the same text, but still far faster than playback.
- **Words per minute** at normal rate: English 175-179, Hinglish/Hindi 149-155. podcast.md §2's 140 was too low. Word budget =
  minutes x 170 (English) or x 150 (Hinglish/Hindi).
- **Format:** always WAV, 24,000 Hz, 16-bit, mono = **2.88 MB per minute** for every voice (10 min ≈ 29 MB,
  20 min ≈ 58 MB). This matches the podcast.md §5 storage plan (cap the library, AAC in P3).
- **Raw LaTeX:** 6 tokens took 6.7 s (54 wpm), so the engine reads symbols out one by one. This confirms podcast.md §5a:
  every formula must reach TTS already in words. Text already written as words ("E equals m c squared",
  "x double dot") played at a normal 174 wpm.
- **Listening (the user, on the phone speaker):** "working alright on the speaker, with good accent, even in screen
  off state". Not yet compared: en-IN vs hi-IN on the same romanized Hinglish (both files are in the spike, named
  `tts_en-IN_hinglish.wav` and `tts_hi-IN_hinglish.wav`). This decides which voice Hinglish scripts use.

## Input length limit

- `getMaxSpeechInputLength` = **4000** characters (Google TTS; the same value was reported while "on" Samsung).
- **Over the limit, synthesis hangs.** A 4,116-character text wrote a 0-byte file, and with `awaitSynthCompletion(true)`
  the future **never completed**. The first spike run hung there for good; the second wrapped the call in a 20 s
  timeout. Samsung returned 0 at once. Rules for P1:
  - chunk each segment at sentence ends to at most ~3,500 characters (margin for multi-byte text);
  - wrap every `synthesizeToFile` in a timeout (60 s per chunk is ample at RTF 0.04);
  - treat a missing or under-100-byte file as a failure, retry once, then mark the episode failed rather than spinning.

## Background playback (just_audio_background)

- Playback ran as a foreground service of type `mediaPlayback` (0x2), with a notification in the `transport`
  category (public visibility, Stop action) and a MediaSession in state PLAYING.
- Screen off: `input keyevent KEYCODE_SLEEP` did **not** turn the screen off on this phone (still Awake after
  25 s). `KEYCODE_POWER` did (Dozing). For QA scripts, use POWER and check `dumpsys power | grep mWakefulness`.
- With the screen off, the playlist kept playing and moved from track to track (item 3 → item 4 at 12:39:09 while
  Dozing). The audio system showed an `AudioTrack` with `USAGE_MEDIA` in `state:started`. The screen woke on its own
  a few times during the test (12:38:43 onwards), probably the user handling the phone or a notification. It was
  not caused by the player.
- The user listened throughout: it kept playing with the screen off.
- End of playlist: after the last track (item 6) the session went back to item 0 and showed PAUSED a few seconds
  later (12:39:17 → 12:39:24). It's unclear whether that was the end of the concatenated source or a tap. P1 should
  handle `ProcessingState.completed` explicitly: stop, keep the position at the end, and show "Finished".
- The MediaSession `position` in `dumpsys media_session` is a snapshot from the last state change, not live. To
  check progress, use the `active item id` or `dumpsys audio` (`state:started`).

## Media buttons (headset)

- `input keyevent KEYCODE_MEDIA_PLAY_PAUSE`, the key a wired or Bluetooth headset button sends, toggled
  PAUSED → PLAYING → PAUSED through `MediaButtonReceiver` and the media session.
- A physical Bluetooth headset and the lock-screen controls were **not** tried by hand.

## Manifest and app changes the spike needed (carry these into P1)

- Permissions: `WAKE_LOCK`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `POST_NOTIFICATIONS`
  (Android 13+ needs the runtime grant for the notification to show; check how the app already asks).
- `<service android:name="com.ryanheise.audioservice.AudioService" android:foregroundServiceType="mediaPlayback"
  android:exported="true">` with the `android.media.browse.MediaBrowserService` intent filter, plus
  `<receiver android:name="com.ryanheise.audioservice.MediaButtonReceiver" android:exported="true">` for
  `android.intent.action.MEDIA_BUTTON`.
- `MainActivity` must extend `com.ryanheise.audioservice.AudioServiceActivity` (or provide the engine the same
  way). Check what the app's MainActivity extends today before switching, because the share intent, App Links and the
  widget may depend on it.
- `JustAudioBackground.init(androidNotificationChannelId: …, androidNotificationChannelName: …)` before `runApp`.
  Each source needs a `MediaItem` tag (title, album), shown on the notification and lock screen.
- Synthesis writes to app documents (`getApplicationDocumentsDirectory()/…`) with a full path and `isFullPath: true`.
  No storage permission is needed.

## The user's listening review (2026-12-19, phone speaker and lock screen)

1. **Hinglish voice:** both romanized Hinglish files (`tts_en-IN_hinglish.wav`, `tts_hi-IN_hinglish.wav`) have
   imperfections. hi-IN was "ever so slightly better". **`tts_hi-IN_hindi_deva.wav` (hi-IN reading Devanagari) was
   the best. Decision: use hi-IN with Devanagari text for both Hinglish and Hindi** (Hinglish is transliterated
   to Devanagari for speech only; podcast.md §3).
2. **Other languages:** the spike made no ml/ta/te/bn files (it only covered en/hi), and the user can't judge
   those languages anyway. They go to an outside critical, audio-capable model with a brief stating the exact
   expected text and the quality bar: [podcast-voice-review.md](podcast-voice-review.md) (P0b).
3. **Lock screen:** play/pause and stop work from the lock-screen controls. **There are no previous/next
   buttons.** P1 must add previous/next topic (podcast.md §5c).
4. English: "working alright on the speaker, with good accent, even in screen off state".

## P0b run 1 (2026-12-19 afternoon, same S22, Google TTS only)

Spike rewritten for P0b (same file, `tool/spikes/podcast_tts_spike.dart`; Samsung dropped). Files + `report.json`
are in the workspace at `data/podcast/p0b-2026-12-19/` (not in git). File names match podcast-voice-review.md §2.

**Voices per Indian locale** (Google TTS; "offline" = `network_required` 0, which includes one `xx-IN-language`
entry per locale, so local voices = offline - 1):

| Locale | total | offline | `*-local` voices | `isLanguageInstalled` |
|---|---|---|---|---|
| en-IN | 9 | 5 | ena, enc, end, ene | true |
| hi-IN | 9 | 5 | hia, hic, hid, hie | true |
| pa-IN | 9 | 5 | pac, pad, pae, pag | false |
| mr-IN | 7 | 4 | mra, mrc, mrd | false |
| bn-IN | 5 | 3 | bnc, bnd | false |
| gu-IN | 5 | 3 | guc, gud | false |
| kn-IN | 5 | 3 | knc, knd | false |
| ml-IN | 5 | 3 | mlc, mle | false |
| ta-IN | 5 | 3 | tac, tad | true |
| te-IN | 5 | 3 | tee, teg | false |
| ur-IN | 5 | 3 | urb, urc | false |
| as-IN | 2 | 2 | `as-in-x-end-local` (1) | false |
| or-IN | 2 | 2 | `or-in-x-end-local` (1) | false |

- **D4 consequence:** every Indian locale except Assamese and Odia lists at least 2 local voices, so two voices are
  possible wherever the voice review passes. as-IN and or-IN would get one voice + music. (The as/or "end" voice
  name suggests a re-used model; not listened to.)
- **Caveat:** `isLanguageInstalled` is false for ml/te/bn (and others), yet synthesis wrote full files. Either the
  flag is unreliable or the engine fetched voice data over the network. Re-run with the spike's own network cut
  (`cmd connectivity set-package-networking-enabled false com.cyto.ttsspike`): all 13 files again, same lengths.
  **That doesn't prove the voices are offline**, because synthesis runs in Google's TTS process
  (`com.google.android.tts`), whose network stayed on. Third run with **both** cut and the TTS service
  force-stopped first: all 13 files again, same lengths, same speed. **All of ml/ta/te/bn/en/hi synthesise
  offline on this phone; `isLanguageInstalled` is unreliable, so P1 must not gate on it.** (Restored afterwards.)

**Synthesis** (rate 0.5 = engine 1.0):

| File | Voice | Words | Audio | WPM | RTF |
|---|---|---|---|---|---|
| tts_ml-IN_recap_ml.wav | ml-in-x-mlc-local | 27 | 11.3 s | 143 | 0.15 |
| tts_ta-IN_recap_ta.wav | ta-in-x-tac-local | 29 | 14.2 s | 123 | 0.075 |
| tts_te-IN_recap_te.wav | te-in-x-tee-local | 25 | 13.9 s | 108 | 0.075 |
| tts_bn-IN_recap_bn.wav | bn-in-x-bnc-local | 27 | 11.8 s | 138 | 0.069 |
| tts_hi-IN_hinglish_deva.wav | hi-in-x-hia-local | 33 | 13.7 s | 144 | 0.14 |
| pair_en-IN_{ena,enc,end,ene}.wav | en-IN locals | 29 | 9.3-10.9 s | 159-188 (end fastest) | ~0.045 |
| pair_hi-IN_{hia,hic,hid,hie}.wav | hi-IN locals | 28 | 9.6-11.8 s | 142-176 (hia slowest) | ~0.043 |

- Word counts in agglutinative scripts (ta/te/ml) undercount speech, so their "wpm" is not comparable to English;
  use **characters per second** for the word budget there (P1).
- The voices of one locale differ in speed by up to ~20% at the same rate: two-voice episodes should even out the
  rate per voice, or the change of speaker will sound like a change of tempo.
- First synthesis after a voice switch is the slowest (RTF 0.14-0.15 for ml and hia); still ~7x faster than playback.

**User by ear (2026-12-19):** two-voice pairs **en-IN `ena` + `ene`, hi-IN `hic` + `hid`** (podcast.md §5c).
**Lock screen with a playlist ("Play all"): previous/next show and work** (P0's missing buttons came from
playing single files). Outside review pass 1: [podcast-voice-review-results.md](podcast-voice-review-results.md).

## Still open after P0

1. ~~en-IN vs hi-IN voice for romanized Hinglish~~: decided, hi-IN reading Devanagari (see above).
2. ~~Offline voice availability for ml-IN, ta-IN, te-IN and bn-IN~~: offline confirmed (P0b run 1, Google TTS network cut).
3. ~~Lock screen previous/next~~: works with a playlist (P0b). A real Bluetooth headset is still untried.
4. An old or low-end phone for the podcast.md §5b thresholds (none tried).
5. How the speaking rate (0.75-2x in the player) interacts with synthesis: synthesise at 1.0 and change playback
   speed in just_audio (recommended; no re-synthesis), or synthesise at the chosen rate.
6. Behaviour while another app holds audio focus (calls, music), and Android killing the service on long episodes.
