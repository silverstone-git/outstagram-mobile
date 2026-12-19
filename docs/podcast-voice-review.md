# Mistake Podcast - voice review brief (for an outside, audio-capable reviewer)

Status: BRIEF READY 2026-12-19. The audio files are made in P0b (podcast.md §6). Plan: [podcast.md](podcast.md);
P0 numbers: [podcast-p0.md](podcast-p0.md).

Why this exists: the user reviewed English and Hindi/Hinglish by ear but **can't judge Malayalam, Tamil, Telugu or
Bengali** (user, 2026-12-19). Those files go to a **critical, audio-capable model**, which must listen to the audio
itself (it can't just read a transcript). Use Gemini Pro (latest, with audio input) through the Gemini app or
AI Studio, or another model that takes audio. As far as we know, Claude can't take audio input, so it can't do this
review. Give the reviewer this whole file plus the WAVs. Its answer decides which languages get podcast audio.

## 1. What to tell the reviewer (paste as the prompt)

> You are reviewing text-to-speech audio for an Indian exam-prep app. Students (school level: CBSE, JEE, NEET;
> and postgraduate: GATE, CSIR NET) listen to a weekly spoken recap of the questions they got wrong, often on a
> walk with the screen off. The audio is made **offline on the phone by Google's text-to-speech** voices.
> Each file below was meant to say **exactly** the reference text given for it. Be strict and critical: we'd rather
> drop a language than ship audio students find hard to follow or funny.
>
> For each file:
> 1. Write down what you actually hear (a transcript in the file's own script).
> 2. Compare it with the reference text. List every word that was skipped, added, mispronounced or hard to make
>    out, with the approximate time (mm:ss), what was expected and what was heard.
> 3. Score from 1 to 5, where 5 means a native speaker teacher would accept it:
>    - **intelligibility**: can a student follow it at normal speed without the text?
>    - **technical terms**: English physics words inside the sentence ("harmonic oscillator", "ground state
>      energy", "zero point energy", "h bar omega") said so an Indian student recognises them;
>    - **numbers and formula words**: "two", "half", "h bar omega" read correctly;
>    - **naturalness**: rhythm, stress and pauses of the language, and whether it sounds like a person or a robot;
>    - **register**: friendly and encouraging, like a tutor talking to a student; not formal news-reader language,
>      and not childish.
> 4. Say whether the **reference text itself** is natural for students in that language. It was machine-written,
>    so suggest a better wording if it isn't. Keep the English technical terms as students actually say them.
> 5. Verdict: **ship** (scores mostly 4-5, no meaning errors), **ship with fixes** (name them), or **don't ship**.
>
> A meaning error (a number, the "not", or the correction itself is lost) means **don't ship**, whatever the
> other scores.
>
> Reply as JSON: `{"files":[{"file","heard","issues":[{"t","expected","heard","kind"}],"scores":{"intelligibility",
> "technical_terms","numbers","naturalness","register"},"text_suggestion","verdict","notes"}],"summary"}`.

## 2. Files and the exact text each should speak

All files were made by Google TTS (Speech Services, offline `*-local` voices) on a Galaxy S22, at normal rate,
WAV 24 kHz mono. The files come from the spike app (`tool/spikes/podcast_tts_spike.dart`) and are pulled with
`adb exec-out run-as com.cyto.ttsspike cat app_flutter/spike/<file>`.

The same short recap passage is used in every language. **English meaning (the source):**
"This week you made a mistake on the harmonic oscillator twice. The ground state energy is not zero; it is half
of h bar omega. This is called the zero point energy. Remember it next time!"

| File | Voice | Reference text |
|---|---|---|
| `tts_ml-IN_recap_ml.wav` | ml-IN local | ഈ ആഴ്ച നീ ഹാർമോണിക് ഓസിലേറ്ററിൽ രണ്ടു തവണ തെറ്റു വരുത്തി. ഗ്രൗണ്ട് സ്റ്റേറ്റ് എനർജി പൂജ്യമല്ല, അത് എച്ച് ബാർ ഒമേഗയുടെ പകുതിയാണ്. ഇതിനെ സീറോ പോയിന്റ് എനർജി എന്നു വിളിക്കുന്നു. അടുത്ത തവണ ഓർക്കണേ! |
| `tts_ta-IN_recap_ta.wav` | ta-IN local | இந்த வாரம் நீ ஹார்மோனிக் ஆசிலேட்டரில் இரண்டு முறை தவறு செய்தாய். கிரவுண்ட் ஸ்டேட் எனர்ஜி பூஜ்ஜியம் அல்ல, அது எச் பார் ஒமேகாவில் பாதி. இதை ஜீரோ பாயிண்ட் எனர்ஜி என்று சொல்வார்கள். அடுத்த முறை நினைவில் வை! |
| `tts_te-IN_recap_te.wav` | te-IN local | ఈ వారం నువ్వు హార్మోనిక్ ఆసిలేటర్‌లో రెండుసార్లు తప్పు చేశావు. గ్రౌండ్ స్టేట్ ఎనర్జీ సున్నా కాదు, అది హెచ్ బార్ ఒమేగాలో సగం. దీన్ని జీరో పాయింట్ ఎనర్జీ అంటారు. తర్వాతిసారి గుర్తుంచుకో! |
| `tts_bn-IN_recap_bn.wav` | bn-IN local | এই সপ্তাহে তুমি হারমোনিক অসিলেটরে দুবার ভুল করেছ। গ্রাউন্ড স্টেট এনার্জি শূন্য নয়, এটা এইচ বার ওমেগার অর্ধেক। একে জিরো পয়েন্ট এনার্জি বলে। পরের বার মনে রেখো! |
| `tts_hi-IN_hinglish_deva.wav` (control; the user judged hi-IN Devanagari best) | hi-IN local | इस हफ्ते तुमने हार्मोनिक ऑसिलेटर में दो बार गलती की। ग्राउंड स्टेट एनर्जी ज़ीरो नहीं होती, वह हाफ़ एच बार ओमेगा होती है। इसको ज़ीरो पॉइंट एनर्जी कहते हैं। अगली बार याद रखना! |

The reference translations were written by Claude, not by a native speaker. Point 4 of the prompt asks the reviewer
to fix them.

## 2b. Pass 2 (2026-12-19): ml/ta/te with the pass-1 texts + respellings, second voices, Hindi respelling

10 files in `data/podcast/p0b-pass2-2026-12-19/` (workspace), made with `const pass = 2` in the spike. The
**paste-ready prompt is `PROMPT.txt` in that folder** (made by `scripts/podcast/make_pass2_prompt.py`: the §1
prompt + every file name with its exact text and what we want to learn). Attach the 10 WAVs **with their file
names** and paste PROMPT.txt.

| File | Voice | Text |
|---|---|---|
| p2_ml-IN_mlc_A | ml mlc | pass-1 reviewer's Malayalam wording |
| p2_ml-IN_mlc_B | ml mlc | same, "harmonic" in Latin letters (ക് -> ക്ക് gave byte-identical audio, so dropped) |
| p2_ml-IN_mle_A | ml mle (2nd voice) | text A |
| p2_ta-IN_tac_A | ta tac | pass-1 reviewer's colloquial Tamil |
| p2_ta-IN_tac_B | ta tac | same with க்ரவுண்ட் for கிரவுண்ட் |
| p2_ta-IN_tad_A | ta tad (2nd voice) | text A |
| p2_te-IN_tee_A / teg_A | te tee / teg | pass-1 reviewer's Telugu (వచ్చేసారి) |
| p2_hi-IN_hic_B1 / B2 | hi hic (pair voice A) | the §2 Hindi text with हार्मॉनिक / हारमोनिक |

## 3. What we expect (the bar)

- **The meaning and the correction must survive**: "not zero", "half of h bar omega", "twice". Losing them is a
  fail. (Same priority as D3: the corrections come first.)
- English technical terms are said the way Indian students say them in class, not translated into rare formal
  words.
- Normal speed is understandable without the screen: a student on a walk.
- The tone is warm and encouraging (school users are often children; see the kid-friendly tone rule).
- Robotic but correct is acceptable for P1 only if intelligibility and terms both score ≥ 4.

## 4. After the review

- Write the reviewer's JSON to `docs/podcast-voice-review-results.md` (date, model, verdict per language).
- Languages marked **ship**: enable audio for them in P1/P3. **Ship with fixes**: apply the text suggestions to the
  template catalog (§2a) and the script prompts, re-make the file, and review once more. **Don't ship**: those
  languages get the script as text only (like phones with no voice) until a better voice exists (the TTS model
  scout, podcast.md §5b, also looks for these languages).
