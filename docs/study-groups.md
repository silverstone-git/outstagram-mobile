# Study groups: invite links, a public group page, group posts and accountability

Status: **plan** (brainstorm 2026-12-14, from the user's notes). Nothing here is built yet.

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
- a call to action: **Get the app** (APK link for now) / **Sign in to join** / **Share this group**.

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
3. **Rule (the user's words):** "if all others vote for reinstating". Interpreted as: every *active* other member votes yes, where active means signed in during the last 7 days.
   - One *no* means denied.
   - Not everyone voting by the deadline means expired, i.e. denied.
   - The appeal needs at least 2 voters, so a group of 2 can't reinstate itself.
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
