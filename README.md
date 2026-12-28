# NBA Pick'em

A $0 pick'em league for friends. Each week there are 7 (by default) Thu–Sun regular-season games, picked straight up, 1 point each.
The project brief and rules are in [`CLAUDE.md`](CLAUDE.md).

## Layout

| Path | What |
|---|---|
| `supabase/migrations/` | Database: tables, views, pick functions, security. Run in order. |
| `jobs/` | Python jobs: load teams and games, generate slates, add players, fake test weeks |
| `jobs/league.toml` | Season settings (season, week 1 Monday, site URL, Cup Final ids) |
| `jobs/slate_prefs.toml` | Commissioner preferences (Kings 2.0, Lakers 0, …) |
| `site/` | Static website: My Picks, Weekly Picks, Standings, My leagues, League settings, Join |
| `.github/workflows/` | Daily scores, Monday slate, Pages deploy, tests |

## Setup (one time)

### Supabase (~15 min)
1. Sign up at supabase.com → **New project**. Free plan; region **West US**; save the database password in your password manager. Leave the Data API enabled.
2. **SQL Editor → New query:** paste and **Run** each file in `supabase/migrations/`, in order: `001` → `002` → `003` → `004` → `005` → `006` → `007` → `008` → `009` → `010` → `011`. Each should say "Success. No rows returned." (A live league that predates accounts runs `005` and `006` as part of the [cutover](#cutover-to-accounts-one-time).)
3. **Check:** Table Editor lists 9 tables, none flagged "RLS disabled". (RLS is switched on by `004`; nothing to toggle by hand.) Security Advisor may flag the views as "Security Definer View". That's intentional: it's how the views show standings without exposing tokens.
4. **Keys:** Project Settings → API Keys. Note the project URL, the **publishable** key (or legacy anon), and the **secret** key (or legacy service_role).

### GitHub (~10 min)
5. **Secrets** (Settings → Secrets and variables → Actions → Secrets):
   `BALLDONTLIE_API_KEY`, `SUPABASE_URL`, `SUPABASE_SERVICE_KEY` (the secret key).
6. **Site config:** put the project URL and **publishable** key in `site/config.js`.
7. **Pages:** Settings → Pages → Source: **GitHub Actions**.
8. **Turn it on:** Settings → Secrets and variables → Actions → Variables → `PICKEM_ENABLED` = `true`.
   Until this exists, the scheduled jobs and the Pages deploy skip themselves.

### Data and players
9. **Load data:** Actions → **Admin** → Run workflow → `load-data` (~6 min: teams, last season, this season).
10. **Accounts:** set up sign-in, then add each player (see [Accounts](#accounts)).

## Accounts

Players sign in with email + password. Accounts are invite only: the commissioner creates each one,
and players text him when they forget their password. Emails stay in Supabase Auth; the league
tables only store the account id.

### One-time Supabase settings
- **Authentication → Sign In / Providers → Email:** enabled. Turn **off** "Allow new users to sign up"
  (invite only). Minimum password length: **8**.
- **Authentication → Sign In / Providers → Email:** leave "Secure password change" **off**, so players can
  change a temporary password right after signing in.

### Add a player
1. **Authentication → Users → Add user → Create new user:** their email, any password (it gets
   replaced), and tick **Auto Confirm User**.
2. **SQL Editor:**
   ```sql
   select link_account('Matt', 'matt@example.com');
   ```
   An existing player name keeps their picks and points; a new name adds a player. It returns a
   **temporary password**: text it to them with the site address. On first sign-in they choose
   their own password.

### Change a name
Players change their own name on the site: account menu → **Change name** (up to 20 characters, no
duplicates in any capitalization). Picks and points stay with them. After a change, use the new name
in `link_account()`. To change a name for someone, run this in the SQL editor:
```sql
update players set display_name = 'New Name' where display_name = 'Old Name';
```

### Reset a password
```sql
select reset_password('matt@example.com');
```
Returns a new temporary password to text them; they choose their own after signing in.
It also signs them out on every device (within an hour, when the current access token expires).
Run these in the SQL editor only, never in GitHub Actions (public logs).

### Cutover to accounts (one time)
Do it on a **Monday or Tuesday**, when no picks lock.
1. Run `supabase/migrations/005_accounts.sql` in the SQL editor. The live site keeps working.
2. Do the one-time settings above, then **Add a player** for everyone (existing names keep their history).
   Keep the temporary passwords for step 5.
3. Merge the accounts pull request. The site switches to sign-in when the deploy finishes (~1 min).
4. **Check it yourself before going further:** sign in, set your password, make a pick, open Weekly Picks
   and Standings. If anything's wrong, revert the merge: private links still work until step 5.
5. Run `supabase/migrations/006_cutover.sql`: private links stop working and everything is members only.
6. Text each player the site address and their temporary password. Old links show "Private links have
   been retired. Sign in…".

## League settings

The commissioner sets the **league name** and **games per week** (1–10) on the site: account menu →
**League settings**. Nobody else sees the page, and the database refuses anyone else's changes.
A new number of games applies to the next slate generated; a posted slate never changes.
Team preferences stay in `jobs/slate_prefs.toml`.

`008` makes the player named Daniel the commissioner. In a new database, where players are added
after the migrations (or to hand the league over), run this in the SQL editor:
```sql
update leagues set commissioner_id = (select id from players where display_name = 'Daniel') where id = 1;
```

## Leagues

Each league has its own members, weeks, slates and picks (`010`), and nobody sees into a league they aren't in.

- **Create, switch:** account menu → **My leagues**. The creator is the commissioner. Limits: 3 leagues per
  commissioner, 20 players per league (`league_limits()` in `011`).
- **Invite, remove players:** account menu → **League settings**. Each league has one invite link; replacing it, or
  removing a player, stops the old one working.
- **New leagues** get their first slate from the next Weekly slate run (Mondays, with retries into Tuesday).
- **Accounts are still invite only.** Someone who isn't on the site yet needs an account first. To add them without
  putting them in League 1, pass `false`: `select link_account('Sam', 'sam@example.com', false);`
  Then they open the invite link.
- **League 1** is the original: it alone uses `jobs/slate_prefs.toml` (`house_league_id` in `jobs/league.toml`).
- **Standings in the SQL editor:** read `all_weekly_standings`. `weekly_standings` and `season_standings`
  only show the signed-in player's leagues, so they're empty there.
- **Keep public sign-up off** until the last stage (email, bot check, private backups) is live.

## Testing with fake games

Actions → **Admin** → `fake-week-create` / `fake-week-finish` / `fake-week-wipe`, or locally:

```
python jobs/fake_week.py create --start-in 30 --spacing 20   # 7 fake games, first tips in 30 min
python jobs/fake_week.py finish                               # final scores for games that tipped
python jobs/fake_week.py wipe                                 # delete all test data before launch
```

## Automatic jobs

| Job | When | What |
|---|---|---|
| **Daily scores** | Daily ~2:23 AM PT | Full season refresh: scores, statuses, reschedules. Keeps Supabase awake. |
| **Live scores** | Every 30 min, Thu–Sun nights | Same-night results for games in progress. Exits without API calls when nothing is on. |
| **Weekly slate** | Mondays from ~12:37 AM PT (retries through Tue ~5:37 AM PT; GitHub often starts it hours late) | Refresh, then generate the Thu–Sun slate. Fails loudly on missing data; a retry after success does nothing. |

- **Failures** of these jobs or a site deploy (including GitHub failing to start a job) open a GitHub issue that @mentions the commissioner, via the separate **Failure alert** workflow (one issue per job; repeat failures add comments). Close it once fixed.
- **Timing:** GitHub can start scheduled jobs late, sometimes by hours; schedules avoid the top of the hour, which is the worst.
- Preview a slate without saving: Actions → Admin → `slate-preview`, or `python jobs/generate_slate.py --dry-run --week 1`

## Backups

**Weekly backup** (Tuesdays ~3:41 AM PT, or Actions → Weekly backup → Run workflow) commits
`players.json`, `leagues.json`, `league_members.json`, `weeks.json`, `slate_games.json` and `picks.json` to the **`backups`** branch.
Each week is a commit, so git history holds every version. Backups are public-safe: **no access
tokens, emails or account ids**, and only picks for games that had already tipped off.

### Restoring from a backup
1. Set up a fresh Supabase project and run migrations `001`–`011` (Setup steps 1–3).
2. Run Admin → `load-data` so the teams and games exist (picks reference them).
3. Restore (locally, with the three env vars set):
   ```
   git fetch origin backups && git worktree add /tmp/bk origin/backups
   python jobs/restore.py --dir /tmp/bk
   ```
   It loads players → leagues → league_members → weeks → slate_games → picks, keeping ids, then prints three `setval` lines to
   run in the SQL editor so the id counters catch up.
4. Accounts aren't in the backup (they live in Supabase Auth): **Add a player** for everyone, using
   their existing names so they keep their picks and points. Invite links aren't in the backup either
   (it's public): each commissioner clicks **Replace link** for a new one.

## Tests

- `pytest`: slate rules, API parsing, live-score gating, backup filtering.
- **Database security tests** run in CI on a clean Postgres 16 (`supabase/tests/`):
  - `security_test.sql`: pick locks (including a game that tipped off before its status updated),
    hidden picks, token privacy and scoring
  - `accounts_test.sql`: signed-in picks follow the same rules, players only touch their own data,
    commissioner tools are SQL-editor only
  - `cutover_test.sql`: after the cutover, signed-out visitors see nothing and private links are gone
  - `reset_sessions_test.sql`: a password reset signs that player out everywhere
  - `league_test.sql`: only the commissioner can change league settings, within the limits
  - `change_name_test.sql`: players change only their own name, and can't copy someone else's
  - `separate_leagues_test.sql`: nobody sees or changes anything in a league they aren't in
  - `create_and_join_test.sql`: creating, inviting, joining and removing, within the limits

```
pip install -r jobs/requirements-dev.txt
pytest
```

- **Site tests** (`tests/site/`) run the real pages in Chromium with a fake Supabase, so they never
  touch real data: saving picks, changing weeks, keyboard focus and announcements.

```
pip install -r tests/site/requirements.txt
playwright install chromium
pytest tests/site
```
