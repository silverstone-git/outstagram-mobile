# Mistake Podcast - music interludes (prompts to generate on the phone)

Status: **7 CLIPS MADE 2026-12-19** (§5). The user's tool ran out after 3 interludes, so 04 and 05 are cut from 01 and 03. Decision D4 (podcast.md §7): a few seconds of calm music
between points and topics, so the recap isn't monotonous. The user makes them once with Google's music tools in the
Gemini/Flow apps on their phone. We then trim them, normalise the loudness and bundle them as app assets
(podcast.md §5c).

## 1. Before generating

- **Check the terms** of the tool used (Gemini app music / Flow / Lyria) for putting generated music inside an app
  that we distribute to students, including paid tiers. Note the answer here. If commercial use in an app isn't
  allowed, use CC0/royalty-free clips instead (same spec).
- The clips carry Google's SynthID watermark. That's fine; just don't edit it out.
- No vocals, no lyrics, no drums with a hard beat, nothing that sounds like a known song.

## 2. Spec for every clip

- Instrumental only: soft piano, warm strings or a gentle pad. Calm, reflective and slightly somber, never sad
  or dramatic. It should feel like "take a breath, next topic".
- Every clip in **the same key and tempo family** (e.g. D major / B minor, 60-70 BPM) so they sound like one show.
- Fade in and fade out. No sudden start or ending.
- Download the best quality offered (WAV, or MP3 at ≥ 192 kbps). We convert and normalise on the PC (about
  -18 LUFS, a little under the voice).

## 3. Prompts (generate 2-3 takes of each, keep the best)

| File | Length | Prompt |
|---|---|---|
| `intro.ogg` | 8-10 s | "A calm, warm 8-second instrumental intro for a study podcast. Soft felt piano with a light string pad, D major, 65 BPM, gentle and focused, slightly reflective, no drums, no vocals, fade out at the end." |
| `outro.ogg` | 10-12 s | "A 10-second calm instrumental outro for a study podcast, the same feel as a soft felt piano intro in D major: warm strings, a hopeful but quiet ending, no drums, no vocals, long fade out." |
| `interlude_01.ogg` | 4-6 s | "A 5-second gentle piano interlude, B minor, 65 BPM, reflective and slightly somber, a soft pause between topics, no drums, no vocals, fade in and out." |
| `interlude_02.ogg` | 4-6 s | "A 5-second soft string-pad interlude, D major, slow and calm, like taking a breath before the next idea, no percussion, no vocals, fade in and out." |
| `interlude_03.ogg` | 4-6 s | "A 5-second warm piano and cello motif, B minor, 60 BPM, thoughtful and quiet, no drums, no vocals, gentle fade." |
| `interlude_04.ogg` | 3-4 s | "A 3-second very short soft chime and piano note in D major, calm, as a transition sound between two points, no vocals." |
| `interlude_05.ogg` | 4-6 s | "A 5-second ambient pad with a single soft piano melody, G major, slow, peaceful and slightly melancholic, no drums, no vocals, fade in and out." |
| `interlude_06.ogg` | 4-6 s | "A 5-second muted acoustic guitar and soft pad interlude, D major, 65 BPM, calm and encouraging, no drums, no vocals, fade in and out." |

## 4. After generating

1. Copy the downloads to `outstagram_mobile/assets/podcast/raw/` (not committed) and tell Claude.
2. Claude trims them, converts to OGG Vorbis mono ~96 kbps (small; just_audio plays it), normalises the loudness
   and writes `assets/podcast/*.ogg` plus a line per clip here (source tool, date, terms checked).
3. Total size target: under 1 MB for all eight.

## 5. Made clips (2026-12-19)

The user generated intro, outro and interlude_01-03 in the Gemini app (Google music generation), ~60 s each,
MP3 192 kbps stereo, in `assets/podcast/raw/` at the **workspace root** (not committed). Cuts are the user's;
`scripts/podcast/make_music.py` (workspace) trims, fades, downmixes to mono, normalises (two-pass loudnorm,
**-21 LUFS**: Google TTS voices measure about -19.5 LUFS, so the music sits a little under them) and writes
`outstagram_mobile/assets/podcast/<name>.ogg` (Vorbis 96 kbps) + `cues.json`. Total 0.96 MB.

| Clip | Cut from | Length | Fade | Speech starts at | Use |
|---|---|---|---|---|---|
| intro | intro.mp3 0-15 s | 15 s | out 10-15 s | 12 s | start of every episode |
| outro | outro.mp3 0-15 s | 15 s | out 10-15 s | 12 s (see note) | end |
| interlude_01 | interlude_01.mp3 0-20 s | 20 s | out 15-20 s | 17 s | between topics |
| interlude_02 | interlude_02.mp3 0-20 s | 20 s | out 15-20 s | 17 s | between topics |
| interlude_03 | interlude_03.mp3 0-20 s | 20 s | out 15-20 s | 17 s | between topics |
| interlude_04 | interlude_01.mp3 29-31 s | 2 s | in 0.15 s, out 1-2 s | 2 s | short sting between points |
| interlude_05 | interlude_03.mp3 38-55 s | 17 s | in 0.5 s, out 12-17 s | 14 s | **the last interlude, before the conclusion** |

- interlude_05's 14 s cue is ours (3 s before its end, like the others); the user only gave the cut.
- **Outro note:** the user said "same as intro" for the outro. Taken literally the outro also has a 12 s cue; if
  speech should instead end *over* the outro's start, only the cue changes, not the file. Ask before P1.
- Demo: `scripts/podcast/demo_mix.py` -> `data/podcast/demo_episode.m4a` (2 min: intro, en-IN pair, sting,
  interlude_01, hi-IN pair, interlude_05, Hindi recap, outro). Also on the phone in Downloads.
- **Terms check still open:** the user hasn't noted the Gemini music terms for in-app use (§1). Do before release.
