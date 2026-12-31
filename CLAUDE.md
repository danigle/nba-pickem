# NBA Pick'em — Project Brief

## What This Is
A simple, $0 NBA pick'em league for a small group of friends (2–5 players, maybe more).
Each week, 7 NBA games are selected automatically. Players pick straight-up winners.
The system scores picks and tracks weekly + season standings with zero commissioner work.

Priority: **ease of use** over features. Friends-first; build clean enough to grow later.

## Hard Deadline
2026–27 NBA regular season opens **Tuesday, Oct 20, 2026**. Target a working V1 by then.
Preseason (starts Oct 3) is NOT a hard target. Testing uses fake seeded games (a script creates test games with tip-offs a few hours out; a wipe script removes them before launch). Preseason games never count toward the league.

## Setup Status
See README.md for the full setup steps.
- [x] GitHub repo is public (required for free GitHub Pages)
- [x] Schema, pick functions, jobs, slate generator, site, workflows built and tested
- [x] Supabase project; migrations 001–004 run; anon access verified (Sep 28)
- [x] balldontlie key; Actions secrets `BALLDONTLIE_API_KEY`, `SUPABASE_URL`, `SUPABASE_SERVICE_KEY`
- [x] `site/config.js`: real Supabase URL + publishable key
- [x] `load-data` run (Sep 29): 30 teams; 2025–26 = 1,322 games; 2026–27 = 1,200 scheduled (the last 30 are scheduled in December after the Cup group stage)
- [x] Live balldontlie data verified: every 2026–27 game has a tip-off time; statuses parse; historical teams filtered; no preseason games on the free tier; Play-In and Cup Final are NOT flagged as postseason, so they're handled via `season_ends` / `cup_final_game_ids` in `jobs/league.toml`
- [x] Reload verified: 2025–26 = 1,230 regular + 1 Cup Final + 91 postseason (incl. 6 Play-In); 2026–27 regular season Oct 20 – Apr 11
- [x] Pages deployed; `PICKEM_ENABLED=true`; 3 players added; Week 1 slate preview passes every rule
- [x] Test data wiped (Dec 18); Matt + Jeff testing on real games (Week 9)
- [x] Custom domain `nba-pickem.dackie.com` (Dec 18): DNS CNAME → `danigle.github.io`, HTTPS enforced; old `danigle.github.io/nba-pickem/?t=…` links 301 to the new domain with the token kept
- [x] Accounts cutover (Dec 28): 005 + 006 run, Daniel/Matt/Jeff linked, sign-up disabled; verified from outside: signed-out API reads 401, link functions gone, sign-up refused, live pages axe-clean
- [x] 2026–27 Cup Final id 25248214 (SAS @ BOS, Fri Dec 11) in `cup_final_game_ids` (Dec 28; it wasn't on a slate)
- [ ] Next December: add the 2027–28 Cup Final id as soon as the matchup is set; it can land on a Thu–Sun slate day

## Locked Decisions
- **Games:** regular season only. No preseason, Play-In, playoffs, or NBA Cup Final (the Cup Final doesn't count toward NBA standings either).
- **Week:** Monday–Sunday (use America/Los_Angeles for week boundaries)
- **Slate window:** only games tipping off Thu 00:00 – Sun 23:59 America/Los_Angeles. Mon–Wed is the pick window (football pick'em rhythm).
- **Slate size:** set by the commissioner on the League settings page, 1–10 (7 by default; fewer if the pool can't supply 7; see Slate Selection Rules)
- **Pick type:** straight-up winner only (no spreads, no confidence points)
- **Leagues:** any player can create up to 3 and join any number by invite link (`join.html#code`, code after `#` so it's never logged); 20 players per league. The site shows one at a time, remembered per device (`pickem_league` in localStorage).
- **Scoring:** 1 point per correct pick
- **Lock:** each pick locks at that game's tip-off
- **Pick edits:** players may change a pick any time until that game's tip-off
- **Pick flow:** each tap saves instantly (no Submit button). Every game card says "✓ Pick saved", "Saving…" or "No pick yet"; the banner confirms each save with team + time, and a failed save is shown in red, in the banner and on the game card, with the previous pick kept.
- **Team records:** My Picks shows each team's current regular-season record (from `team_records`) under its name; if records can't load, they're left out and picking still works.
- **Pick visibility:** other players' picks are hidden until that game locks
- **Postponed/cancelled games:** voided — no point, no penalty
- **Reminders:** manual (group text) for V1
- **Onboarding:** until sign-up opens, Daniel creates each account (Supabase Auth → Add user), links it with `link_account()` and texts the player the site address + a temporary password; they set their own on first sign-in. Resets: `reset_password()`. (Before the accounts cutover: private `?t=` links.)
- **Sign-up:** new players create their own account (email + password, no confirmation email) from a league's invite link, without Turnstile (Dec 30 2026), once Daniel opens it: README → Opening sign-up. Supabase holds the switch, and `check_sign_up()` refuses anyone without a working link; that hook must be on before sign-ups are. The site shows the form only on invite links (`inviteOnly` in `site/config.js`), when sign-up is on and "Confirm email" is off. Opening to people without an invite needs Turnstile first. **No emails are sent for now** (decided Dec 28 2026): every help message says "Email support" (`contactEmail` in `site/config.js`).
- **Names:** a new account picks a name first (`create_player`) and can change it (account menu → Change name): up to 20 characters, no invisible characters, unique **within each league** regardless of capitalization. The rules live in `tidy_name()`, `change_name()` and `join_league()`; no index enforces them. No separate team name.
- **How it works page:** `site/how-it-works.html`, public (no sign-in), linked from the footer, the sign-in form and the invite page. It states the rules above in plain words: change it whenever a rule changes.
- **Late joiners:** allowed; they start at 0 points.
- **Budget:** $0 (free tiers only)

## Design (locked Sep 29)
- **Dark only** ("Arena" theme): navy `#0b1020` background, cards `#141b2d`, sky-blue accent `#38bdf8`. No purple.
- **Fonts:** Oswald (headings, team abbreviations) + Inter (text), self-hosted in `site/fonts/` (SIL OFL). No font CDN.
- **Results:** correct = green fill + **✓**, wrong = rose fill + **✗**, dark text on both. Never color alone.
- **Background:** subtle hexagon pattern (stroke `rgba(147,160,184,0.08)`) behind cards only.
- **Standings:** points bar sized to the leader, leader stripe + bold, "Back" column (points behind the leader). Season and weekly tables.
- **Weekly Picks:** players are rows (league can grow to 10–12+), games are columns (≤10). Player name + weekly Pts are pinned; games scroll sideways on phones. Rows sorted by the week's points, then name. Names are never truncated: the name column fits the longest name, up to 10.5rem, then the name wraps. Game headers are compact (small matchup + score/time).
- **Accessibility (ADA, standing rule):** the site must meet **WCAG 2.2 AA**. Every change is checked before shipping:
  - every text/background pair meets 4.5:1 (3:1 for large text and UI borders); never color alone
  - everything works by keyboard with a visible focus outline; scrollable tables are focusable regions
  - every form field has a real `<label>` and the right `autocomplete` (`email`, `current-password`, `new-password`); errors are written out and announced (`role="alert"`); paste and password managers are never blocked
  - tap targets at least 24×24px; pages work at 320px wide and 200% zoom without sideways page scroll
  - automated scan: axe-core (WCAG 2.0–2.2 A/AA rules) at 375px and 1280px reports 0 violations, plus a manual keyboard pass
- The header shows the league name from League settings (default "NBA Pick'em"); browser tab titles and the sign-in page stay "NBA Pick'em".

## Slate Selection Rules
1. Pull all eligible regular-season games tipping off Thu–Sun (PT) of the week
2. Rank teams by win % → "top teams" = the best 6
3. Pick a game for each "Always" team first
4. Fill the remaining slots at random, weighted by the league's team weights (see below)
5. No team appears twice in one week
6. **Light weeks:** if the pool has fewer than 7 games, use every eligible game. If the pool has 0 games (e.g., All-Star break), the week has no slate — UI and standings must handle an empty week.
7. **Relaxing rule 5:** if 7 games can't be found without a repeat team, relax the no-repeat rule before cutting games. Listed teams weighted above 1× get the repeat first, highest weight first.
8. Seeded random (seed = season + week number) so any slate can be regenerated. Sort the candidate games by id before shuffling. Store the generated slate plus a snapshot of the inputs (top-team list, weights) — don't rely on regeneration matching after records change.
9. Generate Monday morning (PT), after Sunday's games are final
10. Weeks 1–3: use LAST season's final records; after that, current records

### Team Weights (per league, decided Dec 30 2026)
Each commissioner sets these on `site/weights.html`, linked from League settings. Stored on `leagues` (015, 016); replaced `jobs/slate_prefs.toml`.
One draw, one rule: a weight is how many chances a team gets. (The guaranteed top-team game and its settings lasted a few hours; Daniel found two sets of rules confusing. The guarantee did little: about 99% of weeks have a top-6 team anyway.)
- **Top 6 (`top_weight`):** 1, 2 (default) or 3, for each top-6 team that isn't listed.
- **Listed teams (`team_weights`):** at most **3 per league**, each `"always"`, 3, 2, 0.5, 0.25 or 0 (never). A listed team uses its own weight *instead of* the top 6 weight; they don't stack. Everyone else is 1×. A game's weight is its two teams' weights multiplied.
- **Always:** a game every week the team plays Thu–Sun. If they can't all fit in the slate, a random set does; they may share a repeated opponent, but never bring in a Never team.
- **League 1:** Kings 2×, Lakers 0.25×, top 6 2×.
- New rule types must stay deterministic under the seed. After a rule change, rerun `jobs/weight_odds.py` and update `ODDS` in `site/weights.html`.

## Stack ($0)
| Layer | Tool |
|---|---|
| Database | Supabase Free (Postgres) |
| NBA data | balldontlie API, free tier (Teams + Games endpoints only) |
| Scheduled jobs | GitHub Actions cron (Python) |
| Front end | Static site on GitHub Pages, mobile-first, dark only |
| Analytics | Umami Cloud (free), one `<script>` tag in each page's `<head>` |

## Constraints & Gotchas
- **balldontlie free tier:** ~5 req/min; API key required in `Authorization` header (no Bearer). Standings endpoint is PAID — compute W-L ourselves from the Games table.
- **Supabase free tier:** pauses after ~7 days of inactivity. The daily results job keeps it awake in-season.
- **Pick locks MUST be enforced in the database**, never only in the UI. The rules live in one internal `SECURITY DEFINER` function, `save_pick()`: `now() < tipoff_utc`, status still scheduled, the game is in a slate, and the team plays in that game. `submit_pick(game_id, team_id)` finds the signed-in player via `auth.uid()` and calls it. No direct INSERT/UPDATE on `picks` for anon or authenticated.
- **Never expose `access_token`, account ids or emails.** Nobody but the owner reads `players` or `auth.users`; the site uses `players_public` (id + name only).
- **Hidden picks must be enforced in the database too**: players read others' picks only through `get_week_picks()`, which returns locked games only, plus their own picks via `get_my_picks()`.
- **League isolation is enforced in the database** (010): policies, views and functions all filter by `my_league_ids()`. Views run as the owner and skip RLS, so any new view the site reads must filter itself.
- **Accounts (Supabase Auth, email + password)**, members only (Dec 2026; replaced private links). Sign-in and sessions use supabase-js; data requests stay plain `fetch()` with the session's access token. `get_me()` returns `must_change_password`: the site forces a new password after a temporary one. Commissioner tools `link_account()` / `reset_password()` are granted to no role: SQL editor only.
- **Supabase grants new functions to anon/authenticated by default.** Every migration ends by revoking and re-granting exactly what each role needs; CI's stand-in (`00_supabase_roles.sql`) copies the default so a forgotten revoke fails the tests.
- Secrets (API key, Supabase service key) live in GitHub Actions secrets, never in the repo.
- Verify balldontlie's game object includes a usable tip-off datetime before building lock logic.
- Verify how balldontlie flags preseason and NBA Cup Final games so they can be excluded (and whether preseason games are returned at all on the free tier — affects the test plan).
- **GitHub Actions cron:** runs in UTC and starts late; on-the-hour schedules ran 4–8 hours late in practice (Sep 2026), so schedules use odd minutes. Scheduled workflows are disabled after 60 days without repo activity; the daily job re-enables them via the API. Proven Dec 8 2026: all scheduled workflows still active and running 63 days after the last commit to main (Oct 6). Delays grew to 11–14 hours by December.
- **Failure alerts:** the `Failure alert` workflow (workflow_run) watches Daily scores, Weekly slate, Live scores, Weekly backup and Deploy site, and opens/comments on an issue @mentioning danigle via `.github/scripts/report-failure.sh`. It runs separately because GitHub sometimes can't start a job at all ("job was not acquired by Runner", Oct 5 2026), and an in-job alert step can't fire then.
- **Monday slate retries:** Weekly slate runs Mon 08:37, 10:37, 13:37, 19:37 and Tue 13:37 UTC (Dec 2026: starts ran up to ~21 h late); generation is idempotent (an existing slate means success, nothing to do), so retries are safe.
- **Runner pinned to `ubuntu-24.04`:** `ubuntu-latest` moves to Ubuntu 26 starting Oct 19 2026 (launch day). Upgrade deliberately, off-peak.
- **Live scores:** `live_scores.py` runs every 30 min Thu–Mon UTC, refreshes only dates with unfinished games that tipped off in the last 36 h (wide because GitHub starts runs hours late), and makes no API calls otherwise. Its own concurrency group, so it never bumps the daily/Monday jobs.
- **Backups:** weekly to the public `backups` branch via `jobs/backup.py`, encrypted with the `BACKUP_PASSPHRASE` secret (`jobs/encrypt_backup.sh`; no secret, no backup): no tokens, only picks for games that have tipped off, no test data. Restore steps are in the README.
- **New tables need explicit grants**, including for `service_role` (the Python jobs): since Oct 30 2026 Supabase no longer grants them by default.
- **Database tests:** `supabase/tests/security_test.sql` runs in CI after the migrations. Any change to migrations must keep it passing; add a case for any new rule.
- **Umami analytics:** the tag must keep `data-exclude-search="true"` and `data-exclude-hash="true"`, or tokens in URLs (old `?t=…` links, auth codes) end up in Umami's recorded URLs and referrers. `data-domains` limits tracking to `nba-pickem.dackie.com`.
- **Umami events:** sent with `track()` in `site/app.js`: Pick saved (every save, changes included), Signed in, Account created, League created, League joined, Week changed. Event names only, never a name, email, league or team; keep `privacy.html` true when adding one. `tests/site/test_analytics.py` covers them.
- **Third-party scripts:** only Umami's tag, Cloudflare Turnstile (sign-in and sign-up forms only, loaded from Cloudflare as they require) and supabase-js (vendored and version-pinned in `site/vendor/`, MIT license alongside). Upgrade supabase-js deliberately: replace the file, update the three `<script>` tags, re-run the accounts checks.
- **GitHub Pages (free)** requires a public repo — only the Supabase anon key may appear in front-end code.

## Data Model (see `supabase/migrations/`)
- `teams` (id = balldontlie id, abbreviation, city, name, full_name)
- `games` (id = balldontlie id, season, game_date, tipoff_utc, home/away team + score, status, game_type, is_test)
  - status: scheduled | in_progress | final | postponed; game_type: regular | preseason | postseason | cup_final
- `league_members` (league_id, player_id, joined_at) — readable by no API role
- `league_invites` (league_id, code) — readable by no API role; never back it up (the backup branch is public)
- `weeks` (league_id, season, week_num, start_date, end_date, slate_generated_at, slate_inputs jsonb, is_test)
- `slate_games` (week_id, game_id)
- `leagues` (name, slate_size, commissioner_id → players, standings_from [null = count every week], top_weight, team_weights) — read and changed only through functions
- `players` (display_name, user_id → auth.users, must_change_password, access_token [unused after the cutover]) — readable by no API role
- `picks` (league_id, player_id, game_id, picked_team_id, created_at, updated_at) — PK(league_id, player_id, game_id); never readable by anon
- views: `players_public`, `team_records`, `pick_results` + `all_weekly_standings` (internal, every league), `weekly_standings`, `season_standings`
- functions (the only way the site touches picks): `get_me()`, `submit_pick(game_id, team_id)` (one-league players) and `submit_pick(league_id, game_id, team_id)`, `my_league_ids()`, `get_my_picks(week_id)`, `get_week_picks(week_id)`, `password_changed()`, `create_player(name)`, `change_name(name)`; internal: `save_pick`, `current_player_id`; leagues: `get_my_leagues`, `create_league`, `preview_invite`, `join_league`; commissioner only: `update_league`, `get_invite`, `replace_invite`, `remove_member`, `get_team_weights`, `update_team_weights`; commissioner (SQL editor): `link_account`, `reset_password`, `delete_account`, `restart_standings`
- migrations: 001–004 V1; 005 accounts (alongside private links); 006 cutover (drops the link functions; everything members only); 007 `reset_password()` also ends the player's sessions; 008 `leagues` + League settings page; 009 `change_name()`; 010 separate leagues (members, weeks, slates, picks per league); 011 create, invite, join, remove; 012 sign-up, names unique per league, `delete_account`; 013 `restart_standings()` (testing: season standings count from a chosen Monday); 014 `check_sign_up()` (Supabase Auth's Before User Created hook: an account needs a working invite link); 015 team weights per league; 016 one weights list (top 6 weight, "always"; drops the top-team settings)
- Test data: season 0, negative game ids, is_test = true (`jobs/fake_week.py wipe` removes it)

## Build Order
1. Supabase schema + lock/pick functions
2. Python ingestion job: teams, full-season schedule, daily score updates
3. Slate generator (Python) + team preferences config, runs Monday morning
4. Pick page: view this week's games, tap a team, see locked state
5. Standings page (standings only: weekly + season points) and weekly picks page (every player's picks per week, shown only for locked games)
6. Test with friends on fake seeded games; fix what breaks
7. Wipe test data, load real data, generate Week 1 slate Mon Oct 19

## Post-V1 Roadmap (decided Dec 2026)
Accounts (mid-season, decided Dec 22), then multiple leagues (started Dec 28).

1. **Accounts** (built Dec 22; live since the Dec 28 cutover). Decisions:
   - **Email + password** via Supabase Auth. No Google/Discord, no passkeys for now (passkeys are experimental in Supabase; maybe later as an optional add-on, with password as fallback).
   - **Invite only:** public sign-up is off in Supabase; Daniel creates each account with a temporary password. On first sign-in (and after a reset) the player must set their own password (8+ characters).
   - **Resets:** players text Daniel; he runs `reset_password()` in the Supabase SQL editor (never in GitHub Actions, whose logs are public). No email service needed yet; adding one (e.g. Resend) later turns on self-serve "Forgot password?".
   - **Existing players** are matched to accounts by the email Daniel enters, so picks and standings carry over.
   - **Accounts only after a Monday cutover:** private `?t=` links stop working; old links show "Private links have been retired. Sign in…".
   - **Members only:** My Picks, Weekly Picks and Standings all require sign-in.
   - **Front end:** Supabase's official JS library (supabase-js), version-pinned and saved in `site/`: an approved exception to "no JS libraries". Umami gets `data-exclude-hash="true"` too.
   - Help text: "Forgot your password? Email support."
   - Mockups approved Dec 22: sign in, wrong password, set your password, signed-in account menu (Change password / Sign out), old-link notice.
2. **Multiple leagues** (moved up from the offseason, Dec 28 2026: build now, open to the public last). Three stages: separate the leagues (010), create and join for existing members, then public sign-up. Each league has its own slate and settings:
   - **Commissioner controls:** team preferences (weights, top-team overrides, repeat priority), games per week (slate size, guardrail 1–10) and max league size (players). Pick days stay fixed: Thu–Sun games, Mon–Wed pick window. The top 6 weight is per league (016).
   - **League creation:** anyone with an account (since 011).
   - **Players** can join several leagues. Picks are stored per league, since the same game can be in two leagues' slates.
   - **Slates:** one per league per week, seeded by league + season + week. Game data stays shared (one balldontlie ingest).
   - **Migration:** the current league becomes League 1, and `slate_prefs.toml` became its settings in the database (015).
   - **Security:** players see only their own leagues' picks; only a league's commissioner changes its settings. Add security tests for each.

## Out of Scope for V1
Spreads, confidence points, tiebreakers, chat, native app, multiple leagues, public signup, AI features, automated reminders.

## Working Style
- Owner: Daniel. Comfortable with SQL and Python; prefers direct, concise explanations.
- Keep code simple and readable over clever.
- Ask before adding dependencies or anything that could cost money.
- Approved dependencies: `requests` (Python jobs), `pytest` (dev only), `playwright` (dev only, browser tests in `tests/site/`). Front end uses plain `fetch()`; no JS libraries except the approved ones: Umami's tag, supabase-js (for accounts) and Cloudflare Turnstile (bot check).
