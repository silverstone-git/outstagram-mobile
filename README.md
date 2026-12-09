<p align="center">
  <img src="docs/screenshots/banner.png" alt="Outstagram: study together, practise smarter" width="100%">
</p>

<p align="center">
  <a href="https://github.com/silverstone-git/outstagram-mobile/releases/latest/download/Outstagram.apk"><img alt="Download the APK" src="https://img.shields.io/badge/Download-Android%20APK-00C98B?style=for-the-badge&logo=android&logoColor=white"></a>
  <a href="https://github.com/silverstone-git/outstagram-mobile/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/silverstone-git/outstagram-mobile?style=for-the-badge&color=6C4CF1&label=release"></a>
  <a href="https://aryan.cfd/outstagram"><img alt="Open the web app" src="https://img.shields.io/badge/Web%20app-open-B7FF39?style=for-the-badge&logo=googlechrome&logoColor=black"></a>
</p>

**Outstagram** is a social network for students: share notes, results and wins with people who study what you
study, practise with **Pariksha** mock exams, keep a **daily streak**, and ask an **AI tutor** why an answer was wrong.
This is the Android app, built with Flutter. It talks to the same backend as the
[web app](https://github.com/silverstone-git/outstagram-web).

## A look inside

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/screenshots/feed.png" alt="Home feed" width="260"><br><b>Your feed</b><br><sub>Notes, results and wins from people you follow. Double-tap to like.</sub></td>
    <td align="center" width="33%"><img src="docs/screenshots/exam.png" alt="Exam runner" width="260"><br><b>Mock exams</b><br><sub>GATE, CSIR NET, NEET, JEE, CUET and CBSE. Real LaTeX, a timer, flags, and negative marking.</sub></td>
    <td align="center" width="33%"><img src="docs/screenshots/tutor.png" alt="AI tutor" width="260"><br><b>AI tutor</b><br><sub>Ask about any question you got wrong. Answers stream in with maths and sources.</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/streak.png" alt="Daily streak" width="260"><br><b>Daily streak</b><br><sub>One exam a day keeps it alive. Freezes cover a missed day, and friends' streaks keep you going.</sub></td>
    <td align="center"><img src="docs/screenshots/profile.png" alt="Profile" width="260"><br><b>Profile</b><br><sub>Your posts, followers and exam stats in one place.</sub></td>
    <td align="center"><img src="docs/screenshots/exams.png" alt="Exams tab" width="260"><br><b>Exams tab</b><br><sub>Subject practice, mocks, past papers, chapter notes, flashcards and offline packs.</sub></td>
  </tr>
</table>

## Features

- **Social:** Following and Explore feeds, photo and video posts, likes, comments, hashtags, people search, follow
  requests, follower lists, and profile photos.
- **Pariksha exams:** presets for GATE, CSIR NET, TIFR and BARC, past papers, and community exams. **School
  tracks** for NEET UG, JEE Main, CUET UG and CBSE Class 10/12: subject practice, full and short mocks from a
  7,600-question NCERT-level bank. Scoring matches the web exactly; the results page shows strengths and weaknesses
  by topic, and you can review every answer.
- **Chapter notes:** NCERT revision notes for every school chapter (big idea, key terms, formulas, common mistakes,
  a quick check), in Hinglish or English. Save a whole subject to read offline.
- **Mistake flashcards:** every question you got wrong becomes a card. Tap "Show answer", then "Again" or "Got it";
  cards come back after 1, 3, 7, 14 and 30 days until you've learnt them.
- **Scheduled exams:** plan exams on chosen days and times (e.g. TIFR mock every Sunday at 9 AM), get a reminder, and
  keep a **purple streak** for plans you stick to. A plan can post to your feed, and a missed one can post
  "Delayed".
- **Works offline:** saved subjects and papers, the daily pop quiz (40 questions per subject kept on the phone),
  your last 40 attempts with full reviews and figures, saved tutor chats and equations, chapter notes and flashcards
  all open without internet. Exams finished offline are scored and reviewable at once, then upload on their own and
  still count for the streak (never twice).
- **AI tutor:** a chat for every question in a saved attempt, with streaming replies, Markdown + LaTeX, sources,
  subject chips, voice input, and saved equations. School students get simpler, NCERT-level answers.
- **Languages:** the app in 10 languages (English, Hinglish, Hindi, Bangla, Tamil, Telugu, Malayalam, Spanish,
  French, Chinese); explanations, hints and the tutor in your chosen language.
- **Streaks:** daily streak with freezes, milestones, a 250-day reward, friends' streaks, local reminders, and a
  home-screen widget.
- **Phone extras:** share photos, videos or text into the app; App Links for posts and profiles; result cards to
  share; and launcher shortcuts.
- **Plans:** Free, Pro and Contributor, with limits on photo/video size, posts and AI messages per hour.
- **Sign-in:** username and password, emailed 6-digit codes, or Continue with Google.

## Install

Download **[Outstagram.apk](https://github.com/silverstone-git/outstagram-mobile/releases/latest/download/Outstagram.apk)**
on your Android phone (Android 7+) and open it. Allow installs from your browser if Android asks.
Every build in [Releases](https://github.com/silverstone-git/outstagram-mobile/releases) is signed with the same key,
so a newer one installs over an older one and keeps you signed in.

> If you installed a build from before 25 Nov 2026 (build 1041 or older), uninstall it once first. Those builds
> were signed with a different key.

## Build from source

Requires Flutter 3.44 (stable) and the Android SDK.

```bash
flutter pub get
flutter run --flavor staging --dart-define-from-file=config/staging.json   # talks to the staging server
flutter run --flavor prod    --dart-define-from-file=config/prod.json      # talks to production

flutter build apk --release --flavor prod --dart-define-from-file=config/prod.json
# -> build/app/outputs/flutter-apk/app-prod-release.apk
```

Checks: `flutter analyze` and `flutter test`. CI runs both on every push. Every merge to `main` builds a signed
APK and publishes it as a GitHub release.

**Working on this repo (human or AI)? Start with [`AGENTS.md`](AGENTS.md).**

<details>
<summary>How the screenshots above are made</summary>

They are the real app, rendered in a Flutter test against demo data (`test/screenshots/`). Nobody's real posts or
photos are used, and the post images are drawn by `tool/screenshots/make_media.py`. To refresh them after a UI change
(on Windows, for the Segoe emoji font):

```bash
flutter test test/screenshots --update-goldens --dart-define=SCREENSHOTS=true
python tool/screenshots/compose.py      # phone frames + banner -> docs/screenshots/
```
</details>

## Docs

| | |
|---|---|
| [`AGENTS.md`](AGENTS.md) | Rules, status, repo map, commands, gotchas |
| [`docs/auth.md`](docs/auth.md) | Sign-in flows, sessions, Google/Supabase setup, troubleshooting |
| [`docs/api.md`](docs/api.md) | API endpoints and shapes the app uses |
| [`docs/environments.md`](docs/environments.md) | Staging vs prod, deploys, signing, devices |
| [`docs/qa.md`](docs/qa.md) | On-device QA loop and lessons |
| [`docs/TODO.md`](docs/TODO.md) | Roadmap and open work |
| [`PLAN.md`](PLAN.md) | Original architecture and phase plan |
