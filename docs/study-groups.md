# Study groups: invite links, a public group page, group posts and accountability

Status: **G5 built — all phases G1–G5 built** (server, web, app; G5 growth: brought counts, invite-link conversion stats for owners/admins, Best study groups on Explore; prod Playwright 18/18 + on-device APK QA on 2026-12-16). G1 = server tables + API (`/groups`, `/public/groups/{slug}`, group card PNG), web public page + OG tags, mobile Groups screen. G2 = posts written in a group (group-only or public with a chip), the group feed, the composer's audience choice. G3 = the accountability board and nudges (Activity + local notification). G4 = "Ask why" appeals for a missed purple day (48 h to explain, 48 h to vote, reinstate as a streak freeze, at most 3 per ISO week). G5 = growth: "You brought N friends", join conversion per member invite link, best public groups on Explore. Brainstorm 2026-12-14, from the user's notes; decisions below are final.

## The idea in one paragraph

Students form **study groups**, which are public or private.
- Every member gets a **personal invite link** to share on WhatsApp, Instagram and so on.
- The link opens a **public group page**: the name, description, creator, members' purple streaks, and a call to action to sign in, join and share.
- Inside a group, members **post** either to the group only or publicly.
- Members **keep each other accountable**. They can see each other's purple streaks (streak data stays public) and can **nudge** someone.
- When a member misses a purple day, the others can **ask for an explanation**. If **all the others vote to reinstate** it, the missed day becomes a **streak freeze**, at most **3 per week**.

## Building blocks that already exist

- **Purple streak:** `ScheduleDay` (`purple` / `done` / `delayed` / `frozen`), computed per plan. Freezes are `UserStreak.freezes`, earned every `FREEZE_EVERY` days and applied automatically.
  - A "reinstated" day can simply become `frozen`, so the streak maths stays as it is.
- **Missed days** already make a "Delayed" feed post (`post_missed`). That post is the natural place for "explain this".
- **Posts:** `Post` with likes and comments, plus the moderation scan (`moderation.scan_post_bg`) on every new post.
- **Links:**
  - App Links open `https://outstagram.aryan.cfd/...` in the app; the web serves the same paths.
  - Share sheets use `share_plus`.
  - The result card renders a PNG (`result_card.dart`), which is a model for a group card image.
- **No push server** (no Firebase). Follow requests are polled every minute in the foreground and shown as local notifications. Nudges can work the same way.

## Data model (server, additive)

| Table | Columns |
|---|---|
| `StudyGroup` | `id`, `slug` (unique, URL), `name`, `description`, `visibility` (`public`/`private`), `creator_id`, `invite_code` (private groups; rotatable), `track` (optional exam track), `created_at`, `member_count` (cached) |
| `GroupMember` | `group_id`, `user_id`, `role` (`owner`/`admin`/`member`), `joined_at`, `invited_by` (user id from `?ref=`), `muted` |
| `Post` + 2 columns | `group_id` (nullable), `audience` (`public` or `group`). Group-only posts never reach feeds, explore or search |
| `GroupNudge` | `group_id`, `from_id`, `to_id`, `day`, `kind` (`nudge`/`ask`). One per (from, to, day) |
| `StreakAppeal` | `id`, `group_id`, `user_id`, `schedule_id`, `day`, `text`, `status` (`asking`/`open`/`reinstated`/`denied`/`expired`), `created_at`, `decided_at` |
| `AppealVote` | `appeal_id`, `voter_id`, `vote` (`yes`/`no`), `created_at` |

## Flows

### 1. Create and share

- Exams → **Groups** → *New group*: name, description, public or private, optional exam track.
- Group screen → **Invite**: the share sheet sends text plus a link: `https://outstagram.aryan.cfd/g/<slug>?ref=<username>`.
  - Private groups add `&code=<invite_code>`.
- For **Instagram stories**, offer an image: a 1080×1920 *group card* with the name, the creator, the member count and the group's combined purple days. Render it like the result card and share it as a file.
- `ref` is stored as `invited_by` when someone joins. That gives a "you brought 3 friends" counter and growth stats per member.

### 2. The public page (`/g/<slug>`)

WhatsApp and Instagram previews need **Open Graph tags in the HTML**. The web app is a Vercel SPA, so its pages can't carry them per group. Options:
- **(a)** `GET /g/<slug>` on outsie returns a tiny HTML page with OG tags (title, description, image = the group card PNG rendered on the server) and then redirects to the web route.
- **(b)** A Vercel edge function in front of `/g/*` does the same.
- **Recommendation: (b).** The link stays on the web domain, and App Links keep opening the app.

The page shows:
- the name, description, creator (avatar and name), member count and the members' current purple streaks;
- a call to action: **Open on the website** and **Get the Android app** (APK link) — website first — / **Sign in to join** / **Share this group**.

Private groups show only the name, the creator and "Private group: ask a member for an invite". With a valid `code`, the page offers *Join*.

API: `GET /public/groups/{slug}` (no auth, a whitelist of fields) and `POST /groups/{slug}/join {code?, ref?}`.

### 3. Posting

- The composer gets an **Audience** choice when it is opened from a group: *This group* or *Public*.
- A public group post also appears in followers' feeds, with a "in {group}" chip.
- Group feed: `GET /groups/{id}/posts`, paged like the profile posts.
- Moderation as today, plus an **owner/admin remove**.

### 4. Accountability board

The group screen's top section is a **leaderboard**: each member's purple streak, today's status (done, pending or missed) and the questions answered today.
- **Nudge** (pending members, max 1 per sender per member per day). It reaches the other member as an Activity item plus a local notification (polled, like follow requests).
  - Copy rotates ("Riya is waiting for you to do today's 20 questions 💜").
- **Ask why** (only for a missed purple day, within 48 h). It creates a `StreakAppeal` in the `asking` state, and the member sees "Your group asked what happened on Tue".

### 5. Explanation, vote and freeze

1. The member writes an explanation (≤ 500 characters, moderated) within **48 h** of being asked. The appeal becomes `open`.
2. The other members vote *Reinstate* or *Not this time* within **48 h**.
3. **Threshold (user decision 2026-12-14):** only the *counted others* count — members other than the appellant who were active (signed in / answered) in the last **14 days**.
   - Group with **under 5 members**: **all** counted others must vote yes (unanimous).
   - Group with **5 or more members**: **more than 75%** of counted others must vote yes (a tie or a block of >25% means denied).
   - One *no* doesn't automatically deny when the group has 5+ members; the tally at the deadline decides. Not enough yes votes by the deadline = expired (denied).
   - If no other member is counted as active, the day is not reinstated.
4. **Reinstated** sets the `ScheduleDay` to `frozen` and recomputes the purple streak. It does **not** use the member's own earned freezes. A post in the group says "The group reinstated Aman's Tuesday ❄️".
5. **Limit:** at most **3 reinstated days per ISO week per user**, counted across all their groups.

The missed day stays visible as frozen, so streak data stays honest and public.

## Safety (many users are school students)

- No private messages: only group posts and comments, which go through the existing moderation scan.
- Report or leave a group; owners can remove members. Rate limits:
  - max 5 groups created per day;
  - nudges as above;
  - joins via a link per IP per hour.
- Nudge and appeal copy stays kind; there is no "shame" text (see the kid-friendly tone rule).
- Group pages show only display names, avatars and streak numbers. They never show email, school or anything else.

## Phases

1. **G1: groups and links.** Tables, create/join/leave, invite links with `ref`, the public page with OG tags, the group card image, and an app Groups screen.
2. **G2: group posts.** `group_id` and `audience` on posts, the group feed, and the composer audience choice.
3. **G3: accountability.** The board (leaderboard) and nudges (Activity plus local notification). *Ask why* opens an appeal, so it ships with G4.
4. **G4: appeals.** Explanation, votes, deadlines (a settle job alongside the schedule settling), reinstate as `frozen`, the 3-per-week cap.
5. **G5: growth.** "You brought N friends", join conversion per link, and the best groups on Explore (public ones only).

## Decisions (user, 2026-12-14, via the review page)

- **Size:** at most 20 members per group.
- **Streak-freeze vote:** under 5 members, all the other (counted) members must vote yes; 5 or more, over 75% of them.
- **Who counts as "the others":** only members active in the last 14 days.
- **Public groups** can have group-only posts: the poster picks public or group-only.
- **Creating a group:** anyone with a confirmed email (same rule as posting).
- **Public page button:** both the website and the APK, website first, until the Play Store release.

## G1 as built (server)

- Tables: `StudyGroup`, `GroupMember` (in `lib/models.py`; `create_all` makes them at startup). `Post.group_id` / `audience` come with G2.
- Repository `src/repository/groups.py`, routes in `main.py`:
  - `POST /groups` (confirmed email; name 2–60 chars, description ≤ 300, visibility `public`/`private`, optional `track`; slug `<name>-<6 hex>`; max 5 groups per user per day; private groups get a 12-char `invite_code`)
  - `GET /groups/mine` — my groups with role and cached member count
  - `GET /groups/{slug}` — member view: roster with purple streaks (settled lazily), invite code, `me.role`
  - `POST /groups/{slug}/join` `{code?, ref?}` — confirmed email; 20-member cap (row lock on Postgres → 409), private needs the code (403), `ref` → `invited_by` only if that user is a member, 30 joins per IP hash per hour (429)
  - `POST /groups/{slug}/leave` — owner leaving hands the group to the earliest remaining member; the last one out deletes the group
  - `POST /groups/{slug}/invite/rotate` — owner/admin only, private only, returns a fresh code (old links stop working)
  - `GET /public/groups/{slug}?code=` — no auth, whitelisted fields only. Public: description, roster (usernames, names, avatars, roles, purple streaks), `combined_purple_days`. Private: name, creator, member count; a valid `code` adds the description and `invite_valid: true`, roster stays hidden. Frozen accounts are left off public rosters.
  - `GET /public/groups/{slug}/card.png?code=` — 1080×1920 PNG for stories / OG previews (name, description, creator, member count, combined purple days, link).
- Tests: `tests/test_groups.py` (56 checks), CI step `Integration test (study groups G1)`. After the first prod deploy run `scripts/supabase-lockdown.sql` on prod + staging (new tables).

## G2 as built (server, web, app)

- **Data:** `Post.group_id` (FK `studygroup.id`, cascade) and `Post.audience` (`"public"` default, `"group"` = members only). `main._add_missing_columns` adds both to prod idempotently.
- **Creating:** `POST /posts` takes `group_slug` (any of your groups; muted members refused, 403) and `audience` (`"group"` without a group is a 422). Group posts may be text-only (no media).
- **Visibility:** a group-only post never leaves its group: it is filtered out of feeds, explore, profiles and the profile post count, and every read path (post by id, likes, comments, like/comment writes) answers 404 to outsiders. Public group posts keep an `in {group}` chip (`group_slug`/`group_name` are in `PostPublic`).
- **Group feed:** `GET /groups/{slug}/posts?page=` (members only, 403 otherwise), newest first, both audiences.
- **Moderation:** a group's owner/admin can `DELETE /posts/{id}` for any post in their group (the author always can).
- **Web:** the composer has a "Post to" picker plus a "Only group members can see this" switch (text-only allowed); `/g/<slug>` shows the group feed to members with a "Post to this group" button; feeds/explore show the chip. `api.ts`: `myGroups()`, `groupPosts()`, `group_slug`/`audience`.
- **App:** the composer has a "Post to" chip row and a "Only group members can see this" switch; the group page is now a `PostList` with the group header on top and a Post button (FAB); a group page's overflow menu has Leave group. Cards show the chip; group-only posts are marked "Group only" and hide "Share link".
- **Tests:** `tests/test_group_posts.py` (40 checks) in CI (`Integration test (study groups G2)`).

## G3 as built (server, web, app)

- **Board:** `GET /groups/{slug}/board` (members only) returns `today`, `member_count`, `max_members`
  and one row per member: `username`, `fullname`, `avatar_url`, `role`, `is_me`, `muted`,
  `purple` (current/longest, `today_status` = done/pending/rest, `today_questions`), `nudgeable`
  (someone else, day pending, and the viewer isn't muted) and `nudged_today`. Sorted: still-to-do
  first, then longest streak, then questions today.
- **Nudge:** `POST /groups/{slug}/nudge/{username}`. Members only, never yourself, only towards a
  member whose day is **pending** (`409` when they are done or have nothing scheduled), at most once
  per sender per recipient per day (a repeat answers `duplicate: true`, so a double tap is harmless),
  and at most 10 per sender per day (`429`). Muted members can't nudge.
- **Delivery:** `GET /me/nudges` returns the last two days' nudges to me (`group_slug`, `group_name`,
  `from`, `created_at`). The app polls it like follow requests; no push server.
- **Table:** `groupnudge` (`group_id`, `sender_id`, `recipient_id`, `day`, `created_at`) with a unique
  (group, sender, recipient, day). Created by `create_all`; deleting a group also deletes its nudges
  (along with its posts) in `leave`. Re-run `scripts/supabase-lockdown.sql` after the deploy.
- **Web:** `/g/<slug>` shows members "Today's board" (status icon + streak + Nudge button, or
  "Nudged today"/"Muted") in place of the plain roster, which visitors still see. The bell inbox
  (`Requests.tsx`) lists "From your study groups" nudges above follow requests; tapping one opens
  the group page. `api.ts`: `groupBoard()`, `nudgeMember()`, `myNudges()` and the board/nudge types.
- **App:** the group page's "Members" section is now "Today's board" (loaded with the group detail,
  pull-to-refresh reloads both): avatar, name, You/Owner pills, "@username", status icon + label
  (done / `x/y questions today` / rest / no plan), purple streak and a Nudge button for pending
  members; after a tap it becomes a "Nudged" pill and the snackbar confirms ("You already nudged
  {name} today" on a repeat). Nudges are parsed in `groups_api.dart` (`GroupBoard`, `GroupNudge`,
  `board()`, `nudge()`, `myNudges()`). `group_nudges.dart` holds `groupNudgesProvider` and
  `GroupNudgesPoller` (every minute in the foreground + on resume, started by `AppShell`, same as
  follow requests): a local notification for each nudge this phone hasn't alerted about yet (first
  run only remembers what was waiting), tapping it opens `/group/<slug>`. Activity shows a
  "From your study groups" section with "{name} is waiting for you" tiles above follow requests;
  the empty state mentions both. No badge change (badge stays pending follow requests).
- **Tests:** `tests/test_group_board.py` (28 checks, incl. group deletion removing nudges) in CI
  (`Integration test (study groups G3)`); app `test/groups_g3_test.dart` (parsing, API calls, Activity
  nudge tile).

### QA fixes found on the phone (2026-12-16)

- **Group page's Post FAB went to a blank Create tab and lost the group draft:** it used
  `context.push('/create')` on a shell-branch route; now `context.go('/create')` like the other
  composer entry points (draft preselected on the group works).
- **App Links to `/g/<slug>` (and `/p/<id>`, `/u/<name>`) opened Chrome:** the manifest used
  `android:path="/g/"`, which is an exact match, so it only matched `/g/` itself. Now
  `android:pathPrefix` for `/p/`, `/u/`, `/g/` (plus the bare `path` entries); on-device the links
  open the app again.
- **An App Link opened while the app ran pre-filled the composer with the URL:** the
  share-intent plugin reports VIEW intents too, and `isOwnDeepLink()` only knew `/p/?id=`, `/u/?name=`
  and `/signin/?h=`. It now matches `/p`, `/u`, `/g` (with a slash, query or end) on both hosts, so
  own links are navigation, not shared content.
## G4 as built (server, web, app)

- **Data:** `streakappeal` (id, group_id, user_id, schedule_id, day, text, status `asking|open|reinstated|denied|expired`,
  asked_by, created_at, opened_at, decided_at, reason; unique `(user_id, day)` across all groups) and `appealvote`
  (appeal_id, voter_id, vote `yes|no`, created_at; a voter can change the vote until decided). Created by `create_all`
  (`main._add_missing_columns` not needed); re-run `scripts/supabase-lockdown.sql` after the deploy.
- **Repository:** `src/repository/appeals.py` (routes in `main.py`):
  - `POST /groups/{slug}/appeals` `{username, day}` — members only, not muted, not yourself, target in the group.
    The day must be a settled **delayed** day (all its ScheduleDay rows delayed = missed, zero questions) and
    still inside 48 h of that day's end in the member's timezone (settles the member's schedules first). One
    appeal per (member, day) across all groups (409). Creates `asking`.
  - `POST /appeals/{id}/explain` `{text}` — the appellant only, 1–500 chars after trim, synchronously through
    `moderation.rules` (score >= THRESHOLD -> 422). Sets text + `opened_at`, status `open`; immediately evaluates:
    no counted others -> `denied` (`no_active`); threshold met -> reinstated.
  - `POST /appeals/{id}/vote` `{vote: yes|no}` — member, not the appellant, and a **counted other** only
    (403 otherwise; the appellant voting -> 400; not open -> 409). Upserts the vote, reevaluates.
  - `GET /groups/{slug}/appeals` (members) — active first (newest first), then decided from the last 7 days;
    each row has `id, group_slug, group_name, username, fullname, avatar_url, day, weekday, text, status, reason,
    created_at, opened_at, decided_at, deadline, asked_by, is_mine, my_vote, can_explain, can_vote, tally
    {yes, no, counted, needed, group_size}`. `GET /me/appeals` — appeals about me (active + decided in last 7 days).
  - **Counted others:** current members other than the appellant who were active in the last 14 days — a refresh
    token was issued (sign-in or token rotation) or an exam was answered (`ExamAttempt.datetime_taken`). Only
    their votes count; inactive members get 403 on vote and are left out of `counted`/`needed`.
  - **Threshold (`needed`):** group with fewer than 5 members -> all counted others (unanimous); 5 or more ->
    strictly more than 75% (`(3 * counted) // 4 + 1`, e.g. 5 counted -> 4, 4 counted -> 4). Decided as soon as
    the threshold is reached (`reinstated`) or can no longer be reached with the remaining undecided counted
    votes (`denied`, `threshold`); at the vote deadline (48 h after the explanation) enough yes -> reinstated,
    otherwise `expired` (`timeout`).
  - **Deadlines settled lazily:** on every appeals read/write and `appeals.sweep()` in `_sweep_schedules`
    (alongside `schedules.sweep()`; throttled per process, no cron). Asking with no explanation for 48 h ->
    `expired` (`no_explanation`). Leaving the group ends your active appeals there (`expired`, `left`); deleting
    the group deletes its appeals and votes; leaving/joining re-evaluates the remaining groups' open appeals.
  - **Reinstated:** every delayed ScheduleDay row of that user+day becomes `frozen` (the member's own freezes
    are untouched), the purple streak is recomputed (`purple_run`, `purple_longest` updated; a frozen day bridges
    the run without adding to it), and a group-only post is created by the appellant: "❄️ The group reinstated
    {First}'s {Weekday} — it counts as a streak freeze." **Limit:** at most 3 reinstated days per ISO week per
    user (week of the missed day) across all groups -> else `denied` (`limit`).
  - **Board:** each row gains `appealable_days` (missed delayed days in the 48 h ask window with no appeal yet,
    newest first; empty for oneself and for a muted viewer).
- **Web:** `/g/<slug>` board rows get an "Ask why" button when `appealable_days` is non-empty (toast "Asked
  {first} what happened", board + appeals refresh). An **Appeals** section (members, when non-empty) shows
  cards: `asking` (the appellant gets a textarea with 500-char counter + "Send explanation"; others see
  "Waiting for their explanation"), `open` (explanation quote, "{yes} yes · {no} no · needs {needed} of
  {counted} active members", time left, "Reinstate ❄️" / "Not this time" buttons for counted others with the
  saved vote highlighted and changeable; "Your explanation is with the group..." for the appellant; "Only
  members active in the last 14 days can vote." otherwise), and `reinstated`/`denied`/`expired` outcomes with
  the reason. A decided appeal refreshes the board. The bell inbox lists appeals about me ("Your group asked what
  happened on Tue", "Voting is open on your Mon explanation", reinstated / not reinstated) under "From your
  study groups". `api.ts`: `GroupAppeal` type + `askAppeal`, `groupAppeals`, `explainAppeal`, `voteAppeal`,
  `myAppeals`; `GroupBoardMember.appealable_days`.
- **App:** group page board rows with `appealableDays` get an "Ask why" button under Nudge (spinner while
  asking, snackbar "Asked {first} what happened"). An **Appeals** section between the board and Group posts
  shows cards with a status pill (Waiting for explanation / Vote open / Reinstated ❄️ / Not reinstated /
  Expired), time left, "Asked by {name} · {day}" or "Missed purple day · {day}", and the same state-specific
  content as the web. "Explain what happened" opens a bottom sheet (`_ExplainAppealSheet`, 500-char counter,
  "Send explanation"); "Reinstate ❄️" / "Not this time" buttons for counted others (saved vote filled, changeable);
  reinstated/denied/expired cards show kind outcome copy + reason; a decided appeal reloads the board. Activity
  shows appeals about me (active first) as tiles ("Your group asked what happened on Tue", "Voting is open on
  your Mon explanation", "Your Tue was reinstated ❄️", "Your Tue was not reinstated this time"), tap opens
  `/group/<slug>`. `myAppealsProvider` + `GroupAppealsPoller` (every minute in the foreground + on resume,
  started by `AppShell`): a local notification for each new `asking` appeal this phone hasn't alerted about yet
  ("Your group asked what happened on Tue" / "{group} · explain within 48 hours.", tap opens the group). Pull-to-
  refresh on the group page reloads detail, board and appeals. `groups_api.dart`: `GroupAppeal`,
  `GroupBoardMember.appealableDays`, `appeals()`, `askAppeal()`, `explainAppeal()`, `voteAppeal()`, `myAppeals()`.
- **Tests:** `tests/test_group_appeals.py` (75 checks: ask rules/window, counted-active + inactive voters, 100%
  under 5 and >75% at 5+, vote change, early deny on a block, no-active deny, 48 h explain + vote expiry, weekly
  limit across weeks, leaving/deleting cleanup, frozen rows, streak recompute, announcement post) in CI
  (`Integration test (study groups G4)`). App `test/groups_g4_test.dart` (parsing, API calls + bodies, Activity
  appeal tiles). Web e2e fixtures mock the board's `appealable_days`, one open appeal and `/me/appeals`;
  `group-joined` waits for the Appeals heading, Reinstate button and Ask why.
- **Verified 2026-12-16:** prod Playwright 26/26 (Ask why → asking card, B explains → open card with tally + vote
  buttons, Reinstate → reinstated card, streak 1 -> 2 for B, group-only reinstatement post in the feed; A's own
  ask arrives in the bell and as an explanation box, explain from the page, B's yes reinstates A; signed-out page
  has no board/appeals). On the phone (APK 1177, prod): Ask why from the board, open card → Reinstate ❄️ →
  reinstated card, snackbar and streak 2; notification "Your group asked what happened on Tue" arrived within the
  minute poll, tapping it opened the group page with "Explain what happened"; bottom sheet with keyboard, typed
  explanation, sheet closed, card became Vote open with snackbar; B's yes reinstated A, both cards reinstated,
  group feed showed both ❄️ posts, Activity listed "Your Tue was reinstated ❄️" and opened the group page.
## G5 as built (server, web, app)

- **Table:** `groupinvitevisit` (id, group_id, ref_user_id, day, ip_hash, created_at; unique
  `(group_id, ref_user_id, ip_hash, day)`). Created by `create_all`; re-run `scripts/supabase-lockdown.sql`
  after the deploy; deleting a group deletes its visits. Account deletion cascades by `ref_user_id`.
- **Link opens:** `GET /public/groups/{slug}?ref=<member username>` (plus optional `code` for private
  groups) records one visit for that member per visitor (hashed IP from `X-Forwarded-For`) per UTC day;
  same visitor/day reloads don't count again. No ref, unknown ref, or a ref who isn't a member is
  ignored; recording never raises (the page still loads) and the response has no growth fields.
- **"You brought N friends":** `GET /groups/{slug}` member rows and `me` carry `brought` = current
  members whose `invited_by` is that member; `GET /groups/mine` rows carry `brought` for my link.
  Members never see opens or conversion (not in the detail payload).
- **Join conversion per link:** `GET /groups/{slug}/growth` (owner/admin only; 403 for members,
  outsiders and anonymous) -> `slug`, `name`, `total_brought`, `total_opens`, `conversion`, `members`
  sorted by brought then opens: `username, fullname, avatar_url, role, brought, opens, conversion`.
  Conversion = brought / opens rounded to 3 decimals and capped at 1.0 (a join whose open wasn't
  recorded still counts), `null` when there were no opens.
- **Best groups on Explore:** `GET /explore/groups?limit=` (default 6, max 20; auth like `/explore`).
  Public groups with at least 2 visible (non-frozen) members that the viewer is not in, chosen from
  the newest 30 such public groups and ranked by combined purple days, then member count, then name.
  Fields: `slug, name, description, track, member_count, max_members, combined_purple_days, creator,
  member_previews` (up to 3)`, created_at`. Private and solo groups never appear.
- **Web:** the public group page calls the API with the link's `ref`; the "You're in!" box shows
  "You brought N friends" when my link brought members; an owner/admin-only **Invite stats** section
  (totals line + one card per member: Brought N, N link opens · X%); Explore (Feed.tsx) shows a
  horizontal **Best study groups** row above the posts (name, by @creator, description, members +
  purple-days pills, links to `/g/<slug>`). `api.ts`: `GroupGrowth`/`DiscoverGroup`, `brought` on
  members/me/summary, `getPublicGroup(slug, code, ref)`, `groupGrowth`, `discoverGroups`.
- **App:** group page header pill "You brought N friends" when my link brought members; an
  owner/admin-only **Invite stats** section (after Appeals) with the totals line and member rows in
  the shared card style; the invite page passes `ref` to the public API and shows "You brought N
  friends" in the "You're in!" box; Explore (All category) gets a horizontal **Best study groups**
  carousel above the posts (creator avatar, name, by @username, 2-line description, "{n} members ·
  {p} purple days", chevron) whose cards open `/g/<slug>`; pull-to-refresh on Explore reloads the
  carousel. `groups_api.dart`: `GroupGrowth`, `DiscoverGroup`, `brought` fields, `growth()`,
  `discover()`, `discoverGroupsProvider`.
- **Tests:** `tests/test_group_growth.py` (55 checks: brought counts in detail/mine, visit dedupe per
  visitor/day, ref normalisation, opens/conversion/totals, admin access vs member 403, brought drop
  on leave, private/solo exclusion, ranking by combined purple days, fields whitelist, limit bounds,
  deletion cleanup) in CI (`Integration test (study groups G5)`). App `test/groups_g5_test.dart`
  (brought parsing/defaults, growth + discover parsing, API calls with ref/limit). Web e2e fixtures
  mock `/groups/.../growth` and `/explore/groups`; `group-joined` waits for "You brought 2 friends"
  and "Invite stats"; `explore` waits for "Best study groups" + "Physics Posse".
- **Verified 2026-12-16 (web, prod Playwright 18/18):** owner group page shows "You brought 1 friend",
  Invite stats totals "2 joined from links · 5 link opens · 40% conversion" and per-member rows
  (A: Brought 1 / 3 link opens · 33%; B: Brought 1 / 2 link opens · 50%; C: 0 link opens);
  a signed-out visit to `/g/<slug>?ref=<B>` still shows the public page + join prompt and counts an
  open for B (2 -> 3); Explore lists the QA public group under "Best study groups" with creator,
  2 members and 5 purple days, excludes the group the viewer is in, and tapping the card opens the
  public group page with Join group. Cleanup done (QA groups deleted, A groups [], QA groups in
  discover []). On the phone (APK 1180, prod): Explore showed the "Best study groups" carousel with
  the QA group's card (creator avatar + name, by @username, 2-line description, "2 members · 5 purple
  days"); tapping the card opened `/g/<slug>` with "Join group" and the public roster (no Invite
  stats for a non-member); the growth group's invite page showed "You brought 1 friend" in the
  "You're in!" box; "Open group" showed the header pill "You brought 1 friend" and the Invite stats
  section ("2 joined from links · 5 link opens · 40% conversion" + rows: QA Tester Brought 1 / 3
  link opens · 33%, QA B Brought 1 / 2 link opens · 50%, QA C Brought 0 / 0 link opens); opening the
  group's invite App Link with `?ref=<B>` on the phone counted an open for B (2 -> 3). Cleanup done
  (QA groups deleted, throwaway accounts deleted, A groups [], QA groups in discover []).
