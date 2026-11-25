# TODO: Outstagram mobile

Open work for the app, most important first. Cross-project work (server, web, pariksha, agentcyto) is in
`../outstagram-web/TODO.md`. Each item says what, why and where so a fresh session can pick it up. Tick items here
and in `AGENTS.md` §1 when done.

Last updated: 2026-12-01 (cleanup after the user's on-device QA; languages plan added).

## 1. Next: languages (Hinglish first)

Full plan: **`docs/i18n.md`**. Phase 0 (Hinglish explanations + hints, server side) comes first, then Phase 1's
"Explanation & tutor language" dropdown in the app and web, then the admin queue, then app text + onboarding.

## 1a. Mistake Podcast (Weekly Recap)

Plan: **`docs/podcast.md`**. P0 spike done 2026-12-19: **every observation is in `docs/podcast-p0.md`**
(read it before P1; key facts: Google TTS only, chunk under 4000 chars with a timeout, 2.88 MB/min WAV, media
service manifest changes). **Decisions D1-D5 taken 2026-12-19** (podcast.md §7: Free = deterministic no-AI recap, Contributor heavy + queue,
~10-12 min for all, two voices for Pro/Contributor else music interludes, model download by RAM tier + admin
scout job; Hinglish/Hindi via hi-IN Devanagari). Next: P0b (podcast.md §6: other-language samples ->
`docs/podcast-voice-review.md`, voice pairs, music from `docs/podcast-music.md`, lock-screen previous/next), then
math to speech (§5a) and P1.

## 2. Gaps found on the phone (2026-12-01)

- [ ] **Report + frozen accounts.** ⋮ on someone else's post only has "Open post / Share link". Add Report on posts,
      comments (long-press) and profiles → `POST /posts/{id}/report`, `/comments/{id}/report`, `/users/{name}/report`
      (server has them; the web admin panel's review queue shows reports). Handle `403 account_frozen` in
      `showError`: sign out, show the reason. Play's UGC policy requires reporting **and blocking** users;
      blocking doesn't exist on the server yet (`userblock` table, hide their posts/comments, refuse follows).
- [ ] **Server exam presets** (`GET /api/exam_presets`, made in the pariksha admin "Exam types") aren't listed
      on the Exams tab; only the built-in `ExamPreset` values are.
- [ ] **"Liked by" list** (`GET /posts/{id}/likes/{page}` exists): tap the like count.
- [~] **Video compression** on the phone (`docs/next-plan.md` §B; revived 2026-12-22 from closed PR #10, decision E):
      Media3 Transformer 1.11.1 via `VideoCompressor.kt` (`outstagram/video`). Clips that fit stay as they are; bigger
      ones (and Contributor clips over 100 MB) are compressed to 95% of the limit (H.264/AAC, 480/720p Pro, up to
      1080p Contributor, HDR -> SDR); clips too long even at 300 kbps get "trim to ~N s". Pro's 4 MB holds ~70 s.
      just_audio's ExoPlayer is pinned to the same Media3 version (podcast playback must be re-checked on a release
      build). Open: on-device QA on a Pro account (10 s / 60 s / 3 min, portrait + landscape, 4K HDR; size, rotation,
      playback on web + app).
- [ ] Pinch-zoom / horizontal scroll for long display equations (tutor, review).
- [ ] Topic chart is plain bars (no `fl_chart`); fine for now.

## 3. Before the public release (Play)

- [ ] **Clean prod test data:** the QA account (name in `../LOCAL.md`) with its exam attempts, tutor messages,
      Razorpay orders and test `payment`/`userplan` rows; test posts.
- [ ] **Google Play Billing** for Pro/Contributor (server verifies purchase tokens, grants the same `pro_until`),
      replacing Razorpay in Play builds (`STORE=play` already hides the Razorpay button).
- [ ] Upload keystore + `key.properties`; Play App Signing; add the upload and app-signing SHA-1s as Android OAuth
      clients and the app-signing SHA-256 to `assetlinks.json` (both hosts).
- [ ] Data safety form; privacy URL (`/privacy` on the web); account deletion is built (in-app + `POST /me/delete`).
- [ ] Store art: 512×512 PNG icon and 1024×500 feature graphic (export from `../assets/`; `icon-1024.png` is
      transparent and off-centre, so re-export it centred on the navy tile).
- [ ] Internal testing track first.
- [ ] Supabase Redirect URLs for the browser sign-in fallback (`docs/auth.md` §4); staging's **Confirm signup**
      template still has Supabase's default link and no code.

## 4. Later / optional

- [ ] A stable `GET /media/{key}` on outsie that 302s to a fresh presigned URL, stored instead of presigned URLs
      (links never expire in the DB).
- [ ] Push notifications: dropped (user, 2026-11-25: no Firebase). Everything is local notifications.
- [ ] Web label says GATE "65 Qs" but the pattern sums to 61 (`outstagram-web` `PRESETS`); the app says 61.
- [ ] Upgrade plugins that warn about "Built-in Kotlin" when new versions exist (build output lists them).

**Not now (user, 2026-12-01):** the Flutter 3.47 / `material_ui` migration (CI stays pinned to 3.44.8) and
deleting the `linux/ macos/ windows/ web/` folders (a port may come). Their generated plugin files show as modified
after `pub get`: leave them out of commits.

---

## Done log

- **2026-12-01, user's on-device QA (prod):** register → confirm code, email-code sign-in, change password, change
  email, magic links open the app (not the browser), streak reminders fire, feed / likes / comments, follow →
  approve, decline requests, edit name + bio, user search, posting and deleting, comment rows show avatars, paywall
  on a video and a heavy photo, Razorpay **live** payment flow. No LaTeX rendering problems seen.
- **2026-11-30:** Retake from saved attempts, "Show more" paging for attempts and community exams, SVG figures,
  option images, Daily review and "Your patterns" cards (mobile #17, #18).
- **2026-11-26:** equation menu everywhere + jump-back, tutor model/thinking/BYOK, follow-request badge and local
  notification, account export/delete, cached first pages, stable image cache keys, magic links, prod share links.
- **2026-11-25:** email codes + confirm gate, streak (freezes, friends, widget, reminders), offline packs, local
  alerts, App Links (`assetlinks.json` verified), videos, three plans, social basics, friends' APK link, CI signing.
- **2026-11-24:** P0–P5: auth (password, Google, PKCE), social, exams engine, AI tutor, paywall, result cards,
  share-target, launcher shortcuts.
- Web parity (`docs/next-plan.md` §A): decline requests, edit profile, delete comments, user search, all on the
  web too (user checked 2026-12-01).
