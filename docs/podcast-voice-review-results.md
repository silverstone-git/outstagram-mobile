# Mistake Podcast - voice review results

Brief: [podcast-voice-review.md](podcast-voice-review.md). Files: `data/podcast/p0b-2026-12-19/` (workspace, not in git).

## Pass 1 (2026-12-19, Gemini, run by the user in the Gemini app)

The app takes 10 attachments, so the user sent two batches (10 files, then 3). Gemini saw the files as
`file_1..file_13` with no file names. It mapped them to languages by ear:

| Gemini's file | Our file (inferred from the text it heard) |
|---|---|
| file_1-3, file_10 | `pair_hi-IN_{hia,hic,hid,hie}` (the "वेलकम बैक" pairing text; order unknown) |
| file_4 | `tts_hi-IN_hinglish_deva.wav` (Hindi control) |
| file_5 | `tts_te-IN_recap_te.wav` |
| file_6-9 | `pair_en-IN_{ena,enc,end,ene}` (order unknown) |
| file_11 / 12 / 13 | `tts_ml-IN_recap_ml` / `tts_ta-IN_recap_ta` / `tts_bn-IN_recap_bn` |

### Verdicts

| Language | Verdict | What it heard wrong | Text fix it proposed |
|---|---|---|---|
| Bengali | **ship** | nothing; optional: "শূন্য নয়" -> "জিরো না" (more colloquial) | এই সপ্তাহে তুমি হারমোনিক অসিলেটরে দুবার ভুল করেছো। গ্রাউন্ড স্টেট এনার্জি জিরো না, এটা এইচ বার ওমেগার অর্ধেক। একে জিরো পয়েন্ট এনার্জি বলে। পরের বার মনে রেখো! |
| Telugu | ship with fixes | "తర్వాతిసారి" heard as "తర్వాత సారి"; use "వచ్చేసారి" | ఈ వారం నువ్వు హార్మోనిక్ ఆసిలేటర్‌లో రెండుసార్లు తప్పు చేశావు. గ్రౌండ్ స్టేట్ ఎనర్జీ సున్నా కాదు, అది హెచ్ బార్ ఒమేగాలో సగం. దీన్ని జీరో పాయింట్ ఎనర్జీ అంటారు. వచ్చేసారి గుర్తుంచుకో! |
| Malayalam | ship with fixes | **"ഹാർമോണിക്" spoken as "ഹാർമോണിഗ്"**; "എന്നു വിളിക്കുന്നു" stiff | ഈ ആഴ്ച ഹാർമോണിക് ഓസിലേറ്ററിൽ നീ രണ്ടു തവണ തെറ്റ് ചെയ്തു. ഗ്രൗണ്ട് സ്റ്റേറ്റ് എനർജി സീറോ അല്ല, അത് എച്ച് ബാർ ഒമേഗയുടെ പകുതിയാണ്. ഇതിനെ സീറോ പോയിന്റ് എനർജി എന്നാണ് പറയുന്നത്. അടുത്ത തവണ ഓർക്കണേ! |
| Tamil | ship with fixes | **"கிரவுண்ட்" spoken as "கிரவுன்"** (d dropped); text is literary, not spoken Tamil | இந்த வாரம் ஹார்மோனிக் ஆசிலேட்டர்ல நீ ரெண்டு தடவை தப்பு பண்ணிட்ட. கிரவுண்ட் ஸ்டேட் எனர்ஜி ஜீரோ இல்ல, அது எச் பார் ஒமேகால பாதி. இதை ஜீரோ பாயிண்ட் எனர்ஜின்னு சொல்லுவாங்க. அடுத்த தடவை ஞாபகம் வச்சுக்கோ! |
| Hindi (control + 4 pairing voices) | ship with fixes | **"हार्मोनिक" spoken as "हॉमोनिक"** by every hi-IN voice; "सही बात यह है" stiff | वेलकम बैक। इस हफ्ते हार्मोनिक ऑसिलेटर में तुमने दो बार गलती की। सही जवाब ये है, ग्राउंड स्टेट एनर्जी ज़ीरो नहीं होती, वो हाफ एच-बार ओमेगा होती है। |
| English (4 pairing voices) | ship with fixes | punctuation only ("H bar Omega" casing in its transcript) | Welcome back. This week, the harmonic oscillator got you twice. Remember: the ground state energy is not zero, it is half of h-bar omega. |

No meaning errors anywhere: "not zero", "half of h bar omega" and "twice" survived in every language.

### How far to trust pass 1 (our reading)

- **Its scores look uncalibrated.** Nearly every score is 3 (some 2), with the same numbers for English and Hindi,
  which the user had already judged fine by ear. By the brief's own bar (intelligibility and terms ≥ 4) nothing
  would ship, English included. So we read pass 1 as a **list of concrete defects**, not as a gate.
- **It did listen.** The three mispronunciations it caught (हॉमोनिक, ഹാർമോണിഗ്, கிரவுன்) are not in the
  text, so they came from the audio.
- **It wasn't given the brief or file names**: its notes say "timestamps, reference texts and filenames
  unverified", and every timestamp is "n/a". The text suggestions are still useful (native-register fixes).

### What we do with it

1. **Pronunciation respellings** go into the speech dictionary (podcast.md §5a; speech text only, never on
   screen). Candidates to test by ear/re-review: hi `हार्मोनिक` -> `हार्मॉनिक` or `हार-मोनिक`; ml `ഹാർമോണിക്` ->
   `ഹാർമോണിക്ക്`; ta `கிரவுண்ட்` -> `க்ரவுண்ட்` / `கிரௌண்ட்`. This is a per-language "say it like this" table,
   the same mechanism as the math words.
2. **Register:** template catalog (§2a) and script prompts use the spoken forms above (Tamil especially: colloquial,
   not literary).
3. **Pass 2** (only ml/ta/te + the hi fix): files made 2026-12-19, see podcast-voice-review.md §2b and
   `data/podcast/p0b-pass2-2026-12-19/PROMPT.txt`. Waiting for the user to run it in Gemini.
   Finding while making them: the engine reads ക് and ക്ക് identically (byte-identical WAV), so Malayalam
   respellings must change the sound, not just the virama; B tries the Latin-script English word instead.
4. ~~Proposal~~ **Decided (user, 2026-12-19): release Bengali, Malayalam, Tamil and Telugu** with the pass-2
   fixes below, behind an "AI voice, beta" note.

## Pass 2 (2026-12-19, Gemini, 10 files with names + PROMPT.txt)

Files: `data/podcast/p0b-pass2-2026-12-19/` (podcast-voice-review.md §2b). This time Gemini had the file names and
reference texts. It still gave no timestamps and repeated "unverified without raw audio", but the A/B differences
it heard are consistent and specific, so the per-file findings are usable. Scores again flat at 2-3.

| File | Heard | Verdict |
|---|---|---|
| p2_ml-IN_mlc_A (ഹാർമോണിക്) | "ഹമോനക്", worse than pass 1 | don't ship |
| **p2_ml-IN_mlc_B ("harmonic" in Latin letters)** | ഹാർമോണിക്, clean | **ship** |
| p2_ml-IN_mle_A | verbatim, ഹാർമോണിക് fine on this voice | ship |
| p2_ta-IN_tac_A / tad_A (கிரவுண்ட்) | "ஹிரவுண்ட்" on both voices (final ட் now fine) | ship with fixes |
| **p2_ta-IN_tac_B (க்ரவுண்ட்)** | க்ரவுண்ட், clean | **ship** |
| p2_te-IN_tee_A / teg_A | verbatim on both voices | **ship** |
| p2_hi-IN_hic_B1 (हार्मॉनिक) / B2 (हारमोनिक) | both still "हॉमोनिक" | ship with fixes; try Latin |

**Rules for the speech text (P1, speakmath + per-language "say it like this" table):**
- **English technical terms that a voice mangles: write them in Latin letters inside the native sentence.** The
  Google voices switch to an English reading for Latin words (Malayalam "harmonic" fixed). This beats respelling,
  which may not change the audio at all (ക് -> ക്ക് was byte-identical).
- Tamil: initial English consonant clusters with pulli (க்ரவுண்ட், not கிரவுண்ட்); colloquial register.
- Telugu: pass-1 reviewer's wording as is.
- Hindi: pass 3 below.

**Two hosts, by measured pitch** (Gemini couldn't judge it): ta tac 240 Hz / tad 150 Hz and te tee 233 / teg 146
are a clear female/male pair each. **ml mlc 218 / mle 194 are both female-range and close**: either one voice +
music for Malayalam, or keep both and lower mle with `setPitch` (~0.85) for contrast; decide by the beta's feedback.
bn bnc/bnd weren't measured (pass 1 used bnc only).

## Pass 3 (2026-12-19): Hindi with "harmonic" in Latin letters

`data/podcast/p0b-pass3-2026-12-19/`: p3_hi-IN_hic_L and p3_hi-IN_hid_L (the §2 Hindi text with "harmonic"
in Latin letters, on both pair voices) and p3_hi-IN_hid_A (unchanged text on hid, for comparison). Copied to the
phone's Downloads. **The user judges Hindi by ear** (no outside review needed).

**Result (user, 2026-12-19): "sounds good now".** Latin "harmonic" fixes Hindi on both pair voices, so the rule
"an English term the voice mangles goes in Latin letters" holds for hi, ml (and is the first thing to try in any
language). P0b is complete.
