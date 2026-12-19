# On-device QA

How to test a build on the user's phone, and what past QA sessions taught us. Helpers: `tool/qa/qa.sh`.

## 1. The loop

1. **Green first:** `flutter analyze`, `flutter test`, server CI. QA is for what tests can't see (layout, real
   data, permissions, OS behaviour), not a substitute.
2. **Check prod before touching the phone:** `tool/qa/qa.sh errors` (5xx and tracebacks in the last hour).
   This found the 2026-11-25 enum bug (below) faster than tapping did.
   The counts cover the whole hour, so compare the printed "latest 5xx" time with your deploy/fix time.
3. **Install without launching:** `adb install -r build/app/outputs/flutter-apk/app-prod-release.apk`
   (keeps the signed-in session).
4. **One action, then look:** `qa.sh tap X Y` (screenshot coordinates) → `qa.sh shot NAME` → read the image →
   decide the next action. **Never chain several taps or BACKs blind**: the screen may not be where you think.
5. **Check the system side too:** scheduled reminders with `qa.sh alarms`, notification channels with
   `adb shell dumpsys notification`, server state with a read-only SQL query.
6. **Clean up:** delete test posts from the app (also tests delete), remove pushed test images, and note
   any prod test data in `docs/TODO.md` §0.

## 2. Rules

- **The phone is the user's.** Ask before driving its UI. The user may tap at the same time (on 2026-11-25 they
  picked the photo while queued taps opened the camera). Announce what you're about to do; keep steps short.
- **Never upload the user's own photos or content.** The system photo picker shows their gallery: run
  `qa.sh testimage` first and pick that image. Don't read or describe what's in their gallery.
- **Signed-out screens:** use the **staging** app (`com.cyto.outstagram.staging`, separate install) so the prod
  session isn't lost; you don't know the QA account's password.
- **Password managers** (Keepass) pop "save?" sheets after text fields; dismiss with "No, thanks".
- **BACK twice** can leave the app and land in another (it did: staging → prod app). Use one BACK and look.
- Samsung blanks screenshots while a secure keyboard or Google's account sheet is up (AGENTS.md gotcha 13).
- **Keeping the phone awake during a long session** (2026-12-17): when the user leaves the phone plugged in for
  QA, run a background loop that taps an empty spot every 9 minutes (under the screen timeout):
  `while true; do sleep 540; adb -s <serial> shell input tap 540 1170 >/dev/null 2>&1 || echo "tap failed $(date +%T)"; done`.
  Pick a spot that's inert on the current screen, and stop the loop when the user unplugs the phone.
  (`adb shell svc power stayon usb` also works while it's on USB, but it changes a system setting, so restore it
  afterwards with `svc power stayon false`.)
- **Wireless adb may list the phone twice** (mDNS name and `ip:port`): `export ANDROID_SERIAL=<one>` before
  `qa.sh`, or every call fails with "more than one device" (AGENTS.md gotcha 45).

## 3. What can't be tested from here

- **Emailed codes** (sign-in, reset, confirm, change email): no inbox is readable, and creating a disposable inbox
  on an external service is blocked by the sandbox. Ask the user to run those steps with their own email, or to
  give a test inbox they can read codes from. Don't send codes to `@example.com` (they bounce and hurt the sender
  domain's reputation).
- **A reminder actually firing:** reminders are inexact (Android may deliver up to ~1 h late). Verify the plan with
  `qa.sh alarms` instead; to see one fire, set "Remind me at" a few minutes ahead on a day the quiz isn't done.
- To test features behind a confirmed email on the QA account, set `email_verified_at` on the QA account (`../LOCAL.md`) with SQL
  (it's an `@example.com` address). Only with the user's DB permission.

## 4. What has been verified on the phone

| Date | Who | What |
|---|---|---|
| 2026-11-24/25 | Claude (adb) | Exams, tutor, paywall up to Checkout, streak, gate, profile photo, offline packs, alerts, App Links, widget |
| 2026-12-01 | the user | Email codes (register, sign-in, reset, change email), magic links open the app, streak reminders fire, feed / likes / comments, follow → approve / decline, edit profile, search, post + delete, paywall on big media, live Razorpay payment, comment avatars |
| 2026-12-16 | Claude (adb) | Study groups on the prod APK: G2 (create group, group page, post to group — group-only and public, chip, profile/explore visibility), G3 (board, Nudge → Nudged, local nudge notification + Activity) and G4 (Ask why on the board, open card → Reinstate, streak 1→2, group-only reinstatement post, ask notification "Your group asked what happened on Tue", explanation bottom sheet from the page, card → Vote open, the other member's vote via API → reinstated cards, Activity appeal tile). Also App Links `/g/<slug>` open the app (pathPrefix) and own links never prefill the composer |
| 2026-12-16 (G5) | Claude (adb) | Study groups G5 on the prod APK: Explore "Best study groups" carousel card (creator, by @, description, 2 members · 5 purple days) -> /g/<slug> with Join group and public roster; group invite page "You brought 1 friend"; group page pill "You brought 1 friend" + Invite stats totals and per-member rows (Brought N / link opens / conversion); invite App Link with ?ref=<member> counted an open for that member. Also the visual polish (16 px padding, bright purple accents, board/appeal cards). |
| 2026-12-19 | Claude (adb) | Daily review 2.0 on build 1257: first mix=v2 call backfilled 40 question + 7 equation cards; review opens with "Fix past mistakes" (10) + "Daily review" (10) in the palette; home card then reads "40 mistakes theek karni hain · 20 questions"; flashcards load from server cards; "Again" graded with the app's network cut moves on at once and reached the server after reconnecting (sync on reopen). Not yet: the Equations tab (#64). |
| 2026-12-19 (1264) | Claude (adb) | Equations tab (#64): Questions / Equations tabs, Hinglish front ("Formula for …?" / "When: …"), Show formula → LaTeX back, Fir se / Hard / Sahi hai; the "again" grade reached prod (equation card `last_grade`). |
| 2026-12-19 | Claude (adb) + the user | Podcast P0 spike app (`tool/spikes/podcast_tts_spike.dart`): Google TTS offline synthesis, screen-off playback, media play/pause key. The user: plays fine with the screen off, good accent; hi-IN Devanagari sample the best; lock screen pause/stop work, **no previous/next buttons**. Every observation in docs/podcast-p0.md. |

Not yet seen: the paywall from a real tutor 429 (10 prompts in an hour on a free account).

## 5. Lessons from past sessions

| Found by QA | Why tests missed it | Now |
|---|---|---|
| Prod `postcategory` enum had 5 of 10 labels: posts in Academic/Achievement/... and `/me/stats` failed (500) (2026-11-25) | CI and staging DBs are created fresh, so they have every label | Server adds missing labels at startup; check `qa.sh errors` every QA |
| Profile post count stale after posting/deleting (2026-11-25) | No widget test covers cross-screen refresh | `profileProvider` watches `postsVersionProvider`; delete invalidates it |
| Celebration text unreadable over the results page (2026-11-25) | Visual only | Backdrop 94% black |
| "60 minutes left" reminder could arrive after midnight (2026-11-25) | Inexact alarm window only visible in `dumpsys alarm` | Reminders at 21:00 / 22:30, wording without exact times |
| Group page's Post FAB opened a blank Create tab and lost the draft (2026-12-16) | Widget tests don't push shell-branch routes from a pushed page | Use `context.go('/create')` for shell tabs (never `push`) from pushed screens |
| App Links `/g/<slug>`, `/p/<id>`, `/u/<name>` opened Chrome (2026-12-16) | `android:path` is an exact match; `/g/` never matched `/g/<slug>` | `android:pathPrefix` for the path + slash forms; verify with `adb shell am start -W -a android.intent.action.VIEW -d URL` |
| An App Link opened while running pasted the URL into the composer (2026-12-16) | receive_sharing_intent also reports VIEW intents; `isOwnDeepLink` only knew `/p/?id=`, `/u/?name=`, `/signin/?h=` | Own links (`/p`, `/u`, `/g`, `/signin` on both hosts) are dropped from shared text; tested in `p6_share_test.dart` |

Rule of thumb: **when prod and staging differ, suspect schema drift** (`create_all` never alters existing tables or
enums). New columns go in `main._add_missing_columns`, enum labels are handled by `main._add_missing_enum_values`.
