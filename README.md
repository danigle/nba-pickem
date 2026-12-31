# NBA Pick'em

A $0 pick'em league for friends. Each week there are 7 (by default) Thu–Sun regular-season games, picked straight up, 1 point each.
The project brief and rules are in [`CLAUDE.md`](CLAUDE.md).

## Layout

| Path | What |
|---|---|
| `supabase/migrations/` | Database: tables, views, pick functions, security. Run in order. |
| `jobs/` | Python jobs: load teams and games, generate slates, add players, fake test weeks |
| `jobs/league.toml` | Season settings (season, week 1 Monday, site URL, Cup Final ids) |
| `site/` | Static website: My Picks, Weekly Picks, Standings, My leagues, League settings, Team weights, Join |
| `.github/workflows/` | Daily scores, Monday slate, Pages deploy, tests |

## Setup (one time)

### Supabase (~15 min)
1. Sign up at supabase.com → **New project**. Free plan; region **West US**; save the database password in your password manager. Leave the Data API enabled.
2. **SQL Editor → New query:** paste and **Run** each file in `supabase/migrations/`, in order: `001` → `002` → `003` → `004` → `005` → `006` → `007` → `008` → `009` → `010` → `011` → `012` → `013` → `014` → `015`. Each should say "Success. No rows returned." (A live league that predates accounts runs `005` and `006` as part of the [cutover](#cutover-to-accounts-one-time).)
3. **Check:** Table Editor lists 9 tables, none flagged "RLS disabled". (RLS is switched on by `004`; nothing to toggle by hand.) Security Advisor may flag the views as "Security Definer View". That's intentional: it's how the views show standings without exposing tokens.
4. **Keys:** Project Settings → API Keys. Note the project URL, the **publishable** key (or legacy anon), and the **secret** key (or legacy service_role).

### GitHub (~10 min)
5. **Secrets** (Settings → Secrets and variables → Actions → Secrets):
   `BALLDONTLIE_API_KEY`, `SUPABASE_URL`, `SUPABASE_SERVICE_KEY` (the secret key), and `BACKUP_PASSPHRASE`
   (20+ random characters; also keep it in your password manager, since backups can't be opened without it).
6. **Site config:** put the project URL and **publishable** key in `site/config.js`.
7. **Pages:** Settings → Pages → Source: **GitHub Actions**.
8. **Turn it on:** Settings → Secrets and variables → Actions → Variables → `PICKEM_ENABLED` = `true`.
   Until this exists, the scheduled jobs and the Pages deploy skip themselves.

### Data and players
9. **Load data:** Actions → **Admin** → Run workflow → `load-data` (~6 min: teams, last season, this season).
10. **Accounts:** set up sign-in, then add each player (see [Accounts](#accounts)).

## Accounts

Players sign in with email + password. New players create their own account from an invite link once [sign-up is open](#opening-sign-up);
until then Daniel creates each one. No emails are sent: players who forget their password email support
(`contactEmail` in `site/config.js`). Emails stay in Supabase Auth; the league
tables only store the account id.

### One-time Supabase settings
- **Authentication → Sign In / Providers → Email:** enabled. Turn **off** "Allow new users to sign up"
  (until [sign-up opens](#opening-sign-up)). Minimum password length: **8**.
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

### Opening sign-up
**With an invite link (no Turnstile).** A new player opens a league's invite link and creates their own account.
Supabase asks `check_sign_up()` (`014`) first, and it refuses anyone without a working link. In this order:
1. Run `supabase/migrations/014_invite_sign_up.sql` in the SQL editor.
2. **Supabase → Authentication → Hooks:** add a **Before User Created** hook, type Postgres, schema `public`,
   function `check_sign_up`, enabled. Do this **before** step 3, or anyone can create an account.
3. **Supabase → Authentication → Sign In / Providers:** turn **off** "Confirm email" (no emails are sent), then turn **on**
   "Allow new users to sign up". "Create an account" appears on invite links.

If **Add user** in the dashboard is refused while the hook is on, send that person an invite link instead.

**To everyone, later.** Add a bot check before dropping the invite rule:
1. **Cloudflare → Turnstile → Add widget:** hostname `nba-pickem.dackie.com`, mode Managed. It gives a **site key**
   (public) and a **secret key**.
2. Put the site key in `site/config.js` (`turnstileSiteKey`) and deploy. Do this **before** step 3, or nobody can sign in.
3. **Supabase → Project Settings → Authentication → Bot and Abuse Protection:** enable CAPTCHA protection, choose
   Turnstile, paste the secret key. Sign in on the site to check it.
4. Turn the `check_sign_up` hook off, set `inviteOnly: false` in `site/config.js` and deploy.

To close sign-up, turn "Allow new users to sign up" off again.

**Nobody proves they own the email they sign up with.** So send a new password only as a reply to an email from
that same address, never to a request from somewhere else.

### Delete an account
When someone asks, from the address they sign in with: `select delete_account('matt@example.com');`
It deletes their account, name, picks, and any league with nobody else in it. If they run a league with other
players, it stops and says which; give that league a new `commissioner_id` first.

### Change a name
Players change their own name on the site: account menu → **Change name** (up to 20 characters, no
duplicates within a league, in any capitalization). Picks and points stay with them. After a change, use the new name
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

**Team weights** (League settings → Change team weights, `015`) decide which games are picked. Changes apply to the next slate.
- **Top teams:** no special treatment, at least one top-team game a week (the default), or that plus 2× chances
  for top teams in the other games. "Top" is the best 1 to 6 teams by win %.
- **Up to 3 teams** can get a weight from 0.25× to 5×, "Only if top 3", or "Never". The rest are 1×.
- The "% of weeks" estimates come from `python jobs/weight_odds.py`. Rerun it after changing the slate rules.
- **Upgrading a live league:** run `015` *before* merging, or the next slate job fails.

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
- **While sign-up is closed,** someone new needs an account from Daniel first. To add them without putting them in
  League 1, pass `false`: `select link_account('Sam', 'sam@example.com', false);`
  Then they open the invite link.
- **League 1** is the original: it keeps its first random seeds (`house_league_id` in `jobs/league.toml`).
- **Standings in the SQL editor:** read `all_weekly_standings`. `weekly_standings` and `season_standings`
  only show the signed-in player's leagues, so they're empty there.

## Restarting the season standings

For testing: put everyone in one league back to 0 without touching picks. SQL editor only (`013`); commissioners can't.
```sql
select id, name from leagues;                    -- find the league's id
select restart_standings(1, '2027-01-04');       -- count from the week starting that Monday
select restart_standings(1, null);               -- undo: count every week again
```
- Everyone shows 0 as soon as it runs, even if that Monday is still ahead.
- Picks, Weekly Picks and each week's own table stay as they are. Other leagues aren't affected.
- The site doesn't say the standings were restarted, so tell the players.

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
an encrypted archive of `players.json`, `leagues.json`, `league_members.json`, `weeks.json`, `slate_games.json` and `picks.json` to the **`backups`** branch.
Each week is a commit, so git history holds every version. The branch is public, so the archive needs
`BACKUP_PASSPHRASE` to open; without that secret the job fails and saves nothing. It holds **no access tokens, emails,
account ids or invite links**, and only picks for games that had already tipped off. Backups before Dec 29 2026 were
plain JSON and are still in the branch's history.

### Restoring from a backup
1. Set up a fresh Supabase project and run migrations `001`–`015` (Setup steps 1–3).
2. Run Admin → `load-data` so the teams and games exist (picks reference them).
3. Restore (locally, with the three env vars set):
   ```
   git fetch origin backups && git worktree add /tmp/bk origin/backups
   mkdir /tmp/open && gpg -d /tmp/bk/backup.tar.gz.gpg | tar -xz -C /tmp/open   # asks for the passphrase
   python jobs/restore.py --dir /tmp/open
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
  - `sign_up_test.sql`: a new account sees nobody until it joins a league, names are unique per league, deleting an account
  - `restart_standings_test.sql`: restarting one league's standings from the SQL editor, and undoing it
  - `team_weights_test.sql`: only a league's own commissioner sees or changes its weights, within the limits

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
