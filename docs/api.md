# outsie API as used by the app

Base URLs: prod `https://outsie.aryan.cfd`, staging = `API_BASE` in `config/staging.json`. Auth: `Authorization: Bearer <access_token>` on
everything except sign-in, `/auth/*`, `/billing/plans`, `/api/exam_presets`, `/api/question_bank/*` reads and `/pariksha` reads.

The authoritative server reference is `outstagram-server/README.md`. This file records what the **app** relies on,
including quirks that aren't obvious from the code.

## Errors

FastAPI puts the reason in `detail`, which can be:
- a string: `{"detail": "Already following this user"}`
- a list (422 validation): `[{"loc": ["body","email"], "msg": "…"}]` → shown as `email: …`
- an object: **paywall** `{"code": "ai_quota" | "tutor_threads" | "tutor_storage" | "media_too_large", "message": "…", "upgrade": true, …}`
  with status 429 / 402 / 402 / 413.

`ApiException.from` handles all three (`isPaywall`, `code`, `message`).

**Unconfirmed email:** `POST /posts`, `/media-upload(/bulk)` and the tutor chat endpoints answer
`403 {"detail": {"code": "email_unverified", "verify": true, "message": "…"}}` until the account's email is confirmed.
`showError` (and the tutor) open the confirm-email sheet for it (`features/account/verify_gate.dart`).

**`X-Timezone`:** the app's Dio sends the phone's IANA zone (e.g. `Asia/Kolkata`) on every request
(`core/config/device_tz.dart`). The server counts streak days in it.

## Auth

See `docs/auth.md`. `POST /login` is **form-encoded** (the `username` field also takes an email); everything else is JSON.

| Call | Notes |
|---|---|
| `GET /auth/email/config` | `{enabled, code_length}` (6 unless `OUTSIE_EMAIL_OTP_LENGTH` says otherwise) |
| `POST /auth/email/start {email}` | 204; emails a code. 429 when asked too often (5 per address per 15 min) |
| `POST /auth/email/verify {email, code}` | sign-in response + `created` (true = a new account was made). 401 wrong/expired code; 429 after 5 wrong codes |
| `POST /auth/email/link {token_hash}` (or `{access_token}`) | the email's magic link. Sign-in response + `created` + `next` (`"password"` after a forgot-password email, with `reset_token`); after a change-email email `{changed_email, username}` and no session. 401 expired/used; 429 too many wrong links from this IP |
| `POST /auth/password/reset-link {reset_token, new_password}` | after a forgot-password link: like `/auth/password/reset`; the token lasts 15 min and one use |
| `POST /auth/password/forgot {email}` | 204 always (a code is sent only if an account has the address) |
| `POST /auth/password/reset {email, code, new_password}` | sets the password (8+ chars), revokes every refresh token, returns a sign-in response |
| `GET /me` | `{user_id, username, fullname, bio, email, email_verified, email_verified_at, verification_required}` |
| `POST /me/email/verify/start` → `POST /me/email/verify {code}` | confirm the current email; returns `/me` |
| `POST /me/email/change/start {email}` → `POST /me/email/change {email, code}` | 409 if another account has it; the new email counts as confirmed; returns `/me` |
| `PUT /me/avatar` (multipart `file`) / `DELETE /me/avatar` | profile photo; any image, server crops a 512 px square WebP; needs a confirmed email (403 otherwise). `avatar_url` comes back on `/me`, `GET /users/{u}`, search results; `author_avatar_url` on posts and comments; `requester_avatar_url` on follow requests |
| `POST /register` | now 409 with a readable `detail` for a taken username or email (was a 500) |

## Social (implemented in the app)

| Call | Shape | Page size |
|---|---|---|
| `GET /feed?page=&category=` | `[Post]`: **own posts + accepted follows**, newest first | 20 |
| `GET /explore?page=&category=` | `[Post]`: everyone, newest first | 20 |
| `GET /users/{username}/posts/{page}` | `[Post]`: one author (404 if no such user) | 10 |
| `GET /posts/{id}` | `Post` (older shape: no counts yet) | n/a |
| `POST /posts` | `{media_urls: [{url, media_type}], caption, post_category, highlighted_by_author}` | n/a |
| `DELETE /posts/{id}` | own posts only (403 otherwise) | n/a |
| `POST` / `DELETE /posts/{id}/like` | 201 / 204; unlike of a not-liked post → 404 | n/a |
| `GET /posts/{id}/comments/{page}` | `[{comment_id, post_id, content, author_user_id, author, datetime_commented}]`, oldest first | 20 |
| `POST /posts/{id}/comment` | `{content}` → the comment (without `author`) | n/a |
| `GET /posts/{id}/likes/{page}` | `[{post_id, liker_user_id, liker_username, datetime_liked}]` (not used yet) | 10 |
| `GET /users/search?q=&limit=` | `[{user_id, username, fullname, bio}]`: username prefix or name substring, not yourself | ≤50 |
| `GET /users/{username}` | `{user_id, username, fullname, bio, posts_count, followers_count, following_count, you_follow_them, they_follow_you}` | n/a |
| `POST /users/{username}/follow` | creates a **pending** request; 400 if already pending/following or yourself | n/a |
| `GET /follow-requests` | pending requests **to** you: `[{request_id, requester_user_id, requester_username, datetime_requested, status, …}]` | n/a |
| `POST /request-approve/{request_id}` | accept (also the second half of a mutual follow; that used to 400 "Friendship already exists" before outstagram-server PR #9) | n/a |
| `POST /request-reject/{request_id}` | decline (204); the row is deleted so they can ask again | n/a |
| `DELETE /users/{username}/follow` | unfollow **or** cancel a pending request (204; 404 if nothing to undo) | n/a |
| `DELETE /me/followers/{username}` | remove a follower (204) | n/a |
| `GET /users/{u}/followers/{page}` / `GET /users/{u}/following/{page}` | `[{user_id, username, fullname, bio, avatar_url, you_follow_them, is_you}]`, newest first | 30 |
| `PUT /me` | `{fullname?, bio?}` (omitted = unchanged, `""` clears bio; name 1–60, bio ≤160 → 422) → `GET /me` body | n/a |
| `DELETE /posts/{post_id}/comments/{comment_id}` | comment author or post author (204/403/404) | n/a |
| `GET /posts/{id}` | one **Post** (same shape as listings, counts included); 404 if deleted | n/a |
| `GET /me/stats` | `{posts, posts_this_week, achievements, …, followers, following, exams_taken, avg_accuracy, best_score_pct, …}` | n/a |
| `GET /trending?days=30` | `[{tag, posts}]` | n/a |

**Post** (listing endpoints):
```json
{"post_id": "uuid", "caption": "…", "post_category": "Exam Result", "datetime_posted": "2026-11-24T03:12:00.123",
 "author_user_id": 7, "author": "asha", "highlighted_by_author": false, "is_liked": true,
 "media_urls": [{"url": "https://…", "media_type": "image"}], "like_count": 3, "comment_count": 1}
```

Quirks:
- `datetime_*` are **naive UTC**. Append `Z` before parsing.
- `you_follow_them` / `they_follow_you`: `0` none, `0.5` pending, `1` accepted (floats).
- `post_category` filter accepts the label (`Exam Result`) or the slug (`exam_result`); invalid → 400.
  Labels: Technology, Entertainment, Business, Vlog, Lifestyle, Academic, Achievement, Study Group, Exam Result, Project.
- A follow **is** an accepted `FollowRequest` (directed). `Friendship` is a legacy per-pair summary the server keeps in sync.
- `POST /posts/{id}/comment` returns `comment_id`; the app keeps it so a fresh comment can be deleted at once.
- Still missing: notifications (no push, user decision), "liked by" UI.
- `GET /users/{u}` also has `streak` (current daily streak, freezes counted).

## Streak extras (server PR #10) and offline attempts (PR #11)

- `GET /me/streak` adds `freezes`, `freezes_max` (2), `freeze_every` (7), `frozen_days` (calendar window, not in `days`),
  `freezes_used` (spent on this read; show "a freeze saved your streak" once). After `POST /exam-attempts`:
  `streak.freeze_earned`. Freezes cover missed days automatically when there are enough for all of them.
- `GET /me/streak/friends` → `[{username, fullname, avatar_url, streak, today_done, is_you}]`, you + people you follow
  with a streak > 0, longest first.
- `POST /exam-attempts` accepts `taken_at` (ISO, UTC): used as `datetime_taken` if not in the future and ≤ 7 days old
  (offline attempts uploaded later).

## Media

`POST /media-upload/bulk` multipart, repeated field **`files`** (single: `POST /media-upload`, field `file`):
```json
[{"object_key": "1732….webp", "presigned_url": "https://…r2.cloudflarestorage.com/…?X-Amz-…", "public_url": null,
  "bytes": 183211, "media_type": "image"}]
```
- Store `public_url ?? presigned_url` in the post. **`presigned_url` expires after 7 days**; `public_url` is only
  non-null once the server has `S3_PUBLIC_BASE_URL` (the R2 bucket's public domain) set. See `docs/TODO.md` §2.
- Free plan: 200 kB per file **after** compression (server re-compresses big images to WebP too); over → 413 `media_too_large`.
  Pro: 15 MB. The app compresses to WebP ≤200 kB on device (`compose_screen.dart`) regardless of plan, for now.
- Storage is Cloudflare R2 (bucket `outstagram`).

## Exams (implemented in the app, `lib/features/exams/exam_api.dart`)

| Call | Notes |
|---|---|
| `GET /api/question_bank/sample?topic=<slug>&count=n` | no auth needed; slug = topic name lower-cased, spaces → `_` |
| `GET /api/question_bank/group_sample?group=<group>&count=n&types=MCQ,NAT` | no auth; questions spread over a whole topic group (`neet_ug_biology`); school subject practice |
| `GET /api/exam_presets` → `GET /api/exam_presets/{id}/build` | published admin presets; `build` returns `{sections: [{id, name, marking, maxAttempts, allowedTypes, questions, short}]}` sampled by the server |
| `GET /pariksha?page=n` | community exams, 10 per page: `{exam_id, exam_title, datetime_uploaded}` |
| `GET /pariksha/{id}` | `sections` (newer) or `exam_json_str` (a question list or a full config) |
| `POST /exam-attempts` | `{exam_id?, exam_title, score, max_score, accuracy, total_questions, total_time_seconds, result}`; `result` is the web's `ExamResult` JSON (≤ 2 MB). The app writes the same shape, so attempts open on both clients |
| `GET /exam-attempts?page=n`, `GET /exam-attempts/{id}` | summaries; full attempt adds `result` |
| `POST /exam-attempts` response `streak` | the daily streak after this attempt, plus `extended` (this attempt counted a new day), `milestone` (3, 7, 14, 30, 50, 75, 100, 150, 200, 250, 365, …) and `reward_unlocked`. `null` when the attempt doesn't count (no answered question) |
| `GET /me/streak` | `{current, longest, today_done, at_risk, broken, lost, last_day, today, day_ends_at, tz, subject, days[] (last 42 local days), milestones, next_milestone, prev_milestone, reward{goal, unlocked, unlocked_at, days_left, ai_prompts_per_hour, tutor_threads}}`. The first read rebuilds the streak from past attempts |
| `PUT /me/streak {subject?, tz?}` | pop-quiz subject (a `subjectGroups` key in the app) |
| `GET /pyq/papers` | PYQ mode (2026-11-30): real past papers `{id, exam, exam_name, year, session, title, publisher, key_source (official\|unofficial\|mixed\|none), n_questions, duration_minutes}`; signed-in |
| `GET /pyq/papers/{id}` | `{paper, config}`: `config` is a normal exam config with the paper's own sections, marking and `maxAttempts` (NET), no shuffling; questions without a usable key are left out |
| `GET /me/misconceptions?days=90` | Phase 4 (2026-11-30): `{days, answered, misconceptions: [{id, count, label}], weakest_topics: [{topic, correct, attempted, accuracy}]}` from your saved attempts (rows derived server-side from `result.originalQuestions` + `answers`; needs each option's `misconception_id` and the question's `topic` in the saved JSON). Shown as "Your patterns" on the Exams home, hidden when empty |
| `GET /me/review/status` | Phase 5 (2026-11-30): `{tracked, due, next_due_at (naive UTC), concepts:[...]}`: spaced review per concept, replayed from your saved answers |
| `GET /me/review?n=10` | `{due, served_due, config}`: a normal one-section exam config of verified questions (due concepts first as fresh variants, then weak, then new), each with `review_reason`. "Daily review" card at the top of AI practice |

**Forge (verified) questions** carry extra fields, all optional and ignored by older builds: `hints` (graduated,
mildest first), `concepts`, `verified`, `program_id`, and per option `misconception_id` + `feedback` (shown in review
when the student picked that wrong option). `Option.toJson` keeps them so saved attempts round-trip.
Sectioned community exams keep their settings (timer, shuffle) in `exam_json_str` (`{"settings": …}`).

Streak rules (server `src/repository/streaks.py`): a day counts when an exam with at least one answered question
is saved; days are calendar days in `X-Timezone`; missing a whole day resets to 0. 250 days unlocks 60 AI prompts/hour,
1000 saved tutor chats and Pro-size tutor storage for good (`plans.plan_of` → `perks: ["streak_reward"]`).

Question text is LaTeX with **doubled backslashes** (`$\theta$` in the JSON); `MathText` collapses them like the web.

## Billing (implemented in the app, `lib/features/billing/`)

See `docs/TODO.md` §5 for the plan table. `GET /billing/status` adds `plans` [{id, name, price (paise), currency, days,
limits}], `posts` (count), `contributor_limits`; limits add `video_bytes` (0 = no videos), `media_per_post`, `posts`
(null = unlimited). `POST /billing/razorpay/order {reason, plan}`. Paywall details carry `needs` (pro|contributor);
new codes `posts_limit` (402), `video_not_allowed` (403). `POST /media-upload/video {filename, content_type, bytes}` →
`{upload_url, method: PUT, headers, url, ...}`: PUT the file with those headers and its exact length, store `url`.
`GET /ai/quota` for Contributor: `{limit: null, remaining: null, unlimited: true}`.


- `GET /billing/status` → `{plan: free|pro, valid_until (ISO Z or null), limits, free_limits, pro_limits, usage,
  payments_enabled, test_mode, price: {amount (paise), currency, days}}`. `payments_enabled` is false when the
  server has no Razorpay keys (both prod and staging have **test** keys since 2026-11-24).
- `POST /billing/razorpay/order {reason}` → `{key_id, order_id, amount, currency, name, description, prefill, test_mode}`;
  503 when payments aren't configured. The amount is fixed server-side.
- `POST /billing/razorpay/verify {razorpay_order_id, razorpay_payment_id, razorpay_signature}` → `{plan, valid_until, limits}`.
  Idempotent; the `payment.captured` webhook grants Pro too if the app dies mid-payment.
- Paywall responses: 429 `ai_quota`, 402 `tutor_threads`/`tutor_storage`, 413 `media_too_large`, all with
  `detail = {code, message, upgrade: true, …}`. `showError` opens the sheet for these automatically.

## Tutor (P4)

Same endpoints the web uses; see `outstagram-server/README.md` "Exam attempts and AI tutor API", "Stats",
"Billing", and the web implementation in `outstagram-web/src/features/exams/` (`engine.ts` is the scoring source
of truth, `examApi.ts`, `QuestionChat.tsx` for SSE parsing) and `src/features/billing/`.

**Answers outlive the chat screen (2026-12-18, outstagram#97):** `POST /exam-attempts/{id}/chat/stream` saves the
question first and writes the answer in its own server task, so closing the stream doesn't stop it (the reply is
saved; a failure before any text drops the question and refunds the prompt). The stream sends `: ping` comments
every 20 s while a slow model is silent. `GET /ai/chats` threads carry `pending` (last message is the student's,
< 10 min old). `GET /me/tutor-answers` → `[{id, attempt_id, question_id, exam_title, question, preview, at}]`, the
last 3 days, newest first. The app keeps reading the stream after the student leaves the chat and raises a local
notification on `done` (`tutor_answers.dart`, ids 10300+); Activity lists unread answers ("From your AI tutor",
polled every minute like nudges); the library shows "Tutor is still writing…" and an opened chat polls until the
answer lands. Outsie runs with CPU throttling, so if the app is killed mid-answer the server finishes it slowly.

Content on prod (2026-11-24): question bank 46 topics / ~1,105 questions (group `pg_physics`), 49 community exams
(`GET /pariksha?page=n`, 10 per page; each `exam_json_str` embeds its questions), 0 server exam presets.
Web presets (GATE, CSIR NET, TIFR, BARC) and quick practice sample by **topic name → slug**
(`'Hydrogen Atom'` → `hydrogen_atom`) from the `SUBJECT_GROUPS` map in `engine.ts`. Every topic in it exists on
prod and staging.


## Scheduled exams + purple streak (2026-12-08)

- `GET /me/schedules` → `{schedules: [plan], purple: {current, longest, min_questions, scheduled_today, today_questions,
  today_purple, freeze_every, has_schedules}}`. Reading it settles finished days first.
- `POST /me/schedules {title, exam: {kind, ref, title?, count?, minutes?}, weekdays: [0=Mon..6], time: "HH:MM",
  offline, post_missed (default true), announce (default true)}` → 201 plan (max 10; 422 on bad days/time/kind).
  `kind`: group | subject | preset | server_preset | pyq | community | review | saved | custom.
- `PUT /me/schedules/{id}` (any subset, plus `active`), `DELETE /me/schedules/{id}` → 204.
- A plan: `{id, title, exam, weekdays, time, tz, offline, post_missed, active, announce_post_id, summary, next_day,
  today_scheduled, today: {status, questions}|null, history: [{day, status, questions, post_id}] (28 days)}`.
- Day status: purple (> 20 answered that local day, any exams), done, delayed (missed → "Delayed" Academic post if
  `post_missed`, only the latest miss within 2 days), frozen (a streak freeze covered it). Every 5 purple days earn a
  freeze (shared pool, purple cap 4). Settled lazily + by a throttled sweep on page 1 of /feed and /explore.
- `GET /me/streak` gains `purple` (as above); `POST /exam-attempts` → `streak.purple_update {current, today_questions,
  needed, reached, freeze_earned}` when the attempt lands on a scheduled day.


## Blocking (2026-12-22, outstagram#121/#122)

- `POST /users/{username}/block` / `DELETE /users/{username}/block` → `{blocked, username}`; `GET /me/blocks` →
  `[{username, fullname, avatar_url, blocked_at}]` (max 1000). Blocking removes follows and follow requests both
  ways. Either side blocked: profile, posts, likes/comments on their posts → 404; feed, explore, search, comments
  and like lists leave them out; following is refused. `GET /users/{u}` carries `blocked_by_you`.
- Reports (existing): `POST /posts/{id}/report`, `/comments/{id}/report`, `/users/{u}/report` `{reason, note?}`,
  12 reasons (`REPORT_REASONS` on the server). `403 {code: account_frozen, message}` on any call → the app shows the
  message and signs out.

## Custom podcasts + coach mode (2026-12-22, outstagram#123/#124)

- `POST /me/podcasts {kind: "custom", config: {source: mistakes|topics, topics: [names], days: 7|30|90, minutes},
  lang?}` → the podcast row (status ready, model template, `config` echoed with the clamped minutes). Free → 402
  `podcast_custom` upgrade; over the daily count → 429 `podcast_custom_limit`; nothing to teach → 409
  `nothing_to_review`; topics source without topics → 422. Limits: `podcast_custom_per_day` / `podcast_max_minutes`
  (Pro 3 / 10, Contributor 10 / 30).
- `GET /me/podcasts/topics?days=90` → `{days, topics: [{topic, missed}]}` (most missed first, max 50).
- Tutor `POST /exam-attempts/{id}/chat[/stream]` takes `mode: "coach"` ("Why not my answer?"): the tutor breaks the
  picked option with a counterexample, limiting case or unit check. Same quota and tools as a normal question.

## Tutor modes, study timer, AI recap extras (2026-12-22, outstagram#126-#129)
- Tutor `mode` also takes `"twist"` (a sibling question to try; the answer is held back until the student replies)
  and `"check"` (the message is the student's own working, one step per line; the tutor names the first wrong
  step). App: chips above the composer (`TutorModeChips`).
- `POST /me/focus {sessions: [{kind: focus|break, minutes (focus ≤ 180, break ≤ 600), started_at (UTC ISO, ≤ 30
  days back, not future), client_id (8-64 hex), label? ≤ 60}]}` → `{saved, skipped, stats}`; repeated
  client_ids are skipped; 422 on a bad block. `GET /me/focus?days=1..90` → `{days: [{day, focus_minutes,
  break_minutes, sessions}], today, week, streak_days, recent: [≤ 20 blocks with id], private}` (days in the
  user's streak time zone). `DELETE /me/focus/{id}`.
- `GET /leaderboard/focus?scope=following|everyone` → `{scope, days: 7, rows: [{rank, username, fullname,
  avatar_url, is_you, focus_minutes, sessions}], you, private}`; a day counts at most 16 h; top 50.
  `GET /leaderboard/path?scope=&track=` → same shape with `stars, done` and `track` (default: the viewer's
  exam_track, none = pg_physics). Pref `stats_private: true` (PATCH /me/preferences) hides you from both
  boards; blocked users never appear.
- `POST /me/podcasts/weekly` on Pro/Contributor: topic segments may end with a part `{kind: "insight", text}`
  (insight + shortcut + what-if, light model, numbers checked against the sources); the row's `model` is then
  `"light"`. Free stays `"template"`.
