# Daily review 2.0: half recall from past mistakes, half "opportunity" topics

Status (2026-12-19): **Phases 1-3 built.** Server: opportunities + `review?mix=v2`, RecallCard table, grading, import (server #101/#102); equation cards (server #111): a miss on a question with `key_equations` makes one card per formula (deduped per user by LaTeX hash), saved equations are cards, existing users are backfilled once, and `review?mix=v2&eq=1` alternates due equation cards into the recall half (opt-in; the runner config stays questions-only). App: flashcards sync with server cards, Daily review on mix=v2 (mobile #62, strings #63); flashcards screen has Questions | Equations tabs (`/exams/flashcards?tab=equations`, `equation_cards.dart`: self-graded Again/Hard/Good, offline cache `recall_eq_cache_v1` + queued grades `recall_eq_pending_v1`). Web: mix=v2 + mistakes count (web #62); formula cards (web #63): a "Formulas to revise · N due" card under Daily review opens a flip-card screen (`FormulaCards.tsx`, keys Space then 1/2/3), and the mistakes count now asks for `kind=question` only. Phone QA passed on builds 1257 and 1264 (docs/qa.md). Not yet: `key_equations` for bank questions (forge pass; only ~1100 past-paper questions have them), NCERT-note formulas for school tracks, an equations count on the app's Daily review card, Phase 4 measuring. Plan first written 2026-12-14.

## Goal

The daily review should do two jobs in one short session:

| Part | Share | What | Why |
|---|---|---|---|
| A. **Fix past mistakes** | ½ | Flashcards from questions answered wrong, and **equation cards** for the formulas those questions needed | Spaced retrieval of exactly what went wrong |
| B. **Opportunities** | ½ | Fresh, timed questions from topics that are *almost* there: good accuracy but slow, or accuracy rising into 60–80 % | The cheapest marks to gain next |

## What exists today (build on it, don't duplicate)

- `GET /me/review` (`src/repository/adaptive.py: review_session`) is a verified-question exam. It takes due concepts first, then weak topics, then new ones, based on `QuestionResponse` rows the server derives from every saved attempt.
- `/exams/flashcards` (app, `flashcards.dart`) shows wrong answers as Leitner cards (1/3/7/14/30 days).
  - The cards are built **on the phone only**, from `AttemptStore` (the last 40 attempts) and prefs `flashcards_v1`.
  - The web has no copy and nothing syncs.
- `FavoriteEquation` is the set of equations a user saved from the tutor, questions or explanations.
- SWOT "opportunities" (`engine.dart: _swot`) means accuracy ≥ 80 % but slow (> 1.5 × the average time per question). It is computed per attempt, client-side, and never stored.
- Plans (`ExamSchedule.exams`) can already include `{kind: "review"}`. Purple streak days count questions answered.

## Design

### Part A: recall cards (server-side, synced)

New table `RecallCard`:

| Column | Notes |
|---|---|
| `user_id` | |
| `kind` | `question` or `equation` |
| `ref` | Question id, or an equation hash |
| `source_question_id` | The question the card came from |
| `box` | |
| `due_at` | |
| `lapses` | |
| `last_grade` | |
| `created_at` | |

- **Question cards.** Saving an attempt creates (or resets) a card for every wrong answer. This hooks into the same place that writes `QuestionResponse`.
  - Reviewing one means **re-attempting** it.
  - Where the question has siblings (`program_id`, forge variants), show a *variant*, so the student can't recall the letter instead of the idea.
- **Equation cards.** Each question gets `key_equations: [{latex, name, when}]`, a short list of 1–3 equations it needs.
  - These are generated offline in batches. They can come from the same Claude CLI pass as `scripts/pyq_explain.py`, adding a schema field, and a forge pass covers the bank.
  - A wrong answer creates one card per key equation, deduplicated per user by a LaTeX hash.
  - The card front shows "Formula for {name}? (when: {when})". The back shows the LaTeX via `MathText`.
  - The student self-grades: *Again*, *Hard* or *Good*.
  - Saved equations (`FavoriteEquation`) are cards too, so saving one means "help me remember this".
- **Scheduling.** Keep the Leitner boxes the app already uses (1/3/7/14/30 days). Grading *Again* sends a card back to box 0 and adds a lapse.
- **Migration.** On first launch after the update, the app uploads `flashcards_v1` once (`POST /me/recall/import`). After that the server is the source of truth, and the phone keeps a cache so it works offline.

### Part B: opportunity topics (server-side)

`opportunities(user, days=30)` comes from `QuestionResponse` aggregates per topic. A topic qualifies if it has ≥ 6 answers in 30 days and either:
- accuracy is ≥ 70 % and the median time is > 1.3 × the user's overall median (*speed*), or
- accuracy is 50–80 % and has risen against the previous 30 days (*almost mastered*).

Topics are ranked by `(1 − accuracy) × exam weight × recency`. Exam weight is the topic's share of the user's exam track, from the presets.

- Serve **unseen** verified questions from the top 2–3 topics.
- Each has a per-question target time of 0.8 × the user's median for that topic. The runner already has a timer; show the target as a soft ring, with no auto-submit.
- This replaces the client-only SWOT "opportunities" text with the same definition, stored and shared by app and web.

### The session

`GET /me/review?mix=v2&n=20` returns two sections:

```json
{"sections": [
  {"kind": "recall",   "title": "Fix past mistakes", "cards": [{"id": 1, "kind": "question", "question": {...}},
                                                       {"id": 2, "kind": "equation", "front": "...", "latex": "..."}]},
  {"kind": "practice", "title": "Opportunities: Thermodynamics, Optics", "questions": [...], "target_seconds": {...}}
]}
```

- **Split.** Half are recall cards (the due ones; if fewer are due, Part B takes the space). Half are opportunity questions. With no history yet, use today's `review_session` (cold start).
- **Order.** Part A first, while the student is fresh. Inside it, alternate question and equation cards.
- **Grading.** `POST /me/recall/grade {card_id, grade, correct?}`. Re-attempted questions also go into `QuestionResponse`.
- **Streaks.** Part B questions count toward the purple day as usual. *Proposal:* each recall card counts as ½ question, so reviewing still feels like progress.

### App and web

- Exams home has a "Daily review" card with two progress rings ("3 mistakes to fix · 10 opportunity questions").
- The flashcards screen becomes a view of server cards, with an "Equations" tab.
- A study plan can include "Daily review" like any exam (already supported by `kind: review`).
- Web: the same endpoint. The recall UI is a flip card plus the existing runner for Part B.

## Phases

1. **Opportunities + mixed endpoint** (server only, no new tables).
   - `opportunities()` plus `review?mix=v2`, where Part A uses wrong-answer questions from `QuestionResponse` without a schedule.
   - The app renders two sections.
2. **RecallCard table + grading + one-time import** of `flashcards_v1`. The phone caches cards for offline use.
3. **Equation cards.**
   - Batch-generate `key_equations` for past-paper questions (extend `pyq_explain.py`'s schema) and bank questions (forge).
   - Add the equation card UI and make saved equations into cards.
4. **Measure.** Track the re-wrong rate on recalled concepts, the recall grade distribution, and opportunity-topic accuracy and speed over 4 weeks. Tune the split (½–½ is a starting point).

## Decisions (user, 2026-12-14, via the review page)

- **Purple day:** only questions count; recall/equation cards don't.
- **Default size:** 20 for everyone (10 + 10), school tracks too.
- **Equation cards for school students** also come from the NCERT chapter notes' formulas, not only from mistakes.
