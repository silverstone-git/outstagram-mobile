# Study groups: invite links, a public group page, group posts and accountability

Status: **G1 in progress** (brainstorm 2026-12-14, from the user's notes; decisions below are final). G1 = server tables + API (`/groups`, `/public/groups/{slug}`, group card PNG), web public page + OG tags, mobile Groups screen.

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
3. **G3: accountability.** The leaderboard, nudges (Activity plus local notification), and *Ask why*.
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
