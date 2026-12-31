-- Restarting standings (013). Runs in CI after sign_up_test.sql, reusing its
-- accounts: Daniel (…0d, league 1's commissioner, 1 point in week 1) and Nora
-- (…a0, runs league 2, 1 point there).

-- Real weeks start on Mondays; the earlier tests' week 1 may not.
create temp table t as
select date_trunc('week', start_date)::date as this_week, date_trunc('week', start_date)::date + 7 as next_week
from weeks where id = 1;
create temp table before_restart as
select (select jsonb_agg(p order by p) from picks p)                  as picks,
       (select jsonb_agg(s order by s) from all_weekly_standings s)   as weekly;
grant select on t to authenticated;

-- ---------- Nobody on the site can do it, commissioners included ----------
set role anon;
do $$ begin
  begin perform restart_standings(1, null); raise exception 'FAIL: anon restarted standings';
        exception when insufficient_privilege then null; end;
end $$;
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$ begin
  begin perform restart_standings(1, null); raise exception 'FAIL: a commissioner restarted standings';
        exception when insufficient_privilege then null; end;
  begin update leagues set standings_from = null; raise exception 'FAIL: a commissioner set the date directly';
        exception when insufficient_privilege then null; end;
  if (select points from season_standings where league_id = 1 and player_id = 1) <> 1
  then raise exception 'FAIL: points changed before any restart'; end if;
end $$;
reset role;

-- ---------- Restart league 1 from next week ----------
do $$ begin
  begin perform restart_standings(1, (select next_week + 1 from t)); raise exception 'FAIL: accepted a Tuesday';
        exception when raise_exception then if sqlerrm not like '%not a Monday%' then raise; end if; end;
  begin perform restart_standings(9999, (select next_week from t)); raise exception 'FAIL: accepted an unknown league';
        exception when raise_exception then if sqlerrm not like 'No league%' then raise; end if; end;
  perform restart_standings(1, (select next_week from t));
end $$;
set role authenticated;
do $$ begin
  if (select count(*) from season_standings where league_id = 1) <> (select count(*) from players_public where league_id = 1)
  then raise exception 'FAIL: players missing after a restart'; end if;
  if exists (select 1 from season_standings where league_id = 1 and points <> 0)
  then raise exception 'FAIL: someone does not start at 0'; end if;
  if (select points from weekly_standings where week_id = 1 and player_id = 1) <> 1
  then raise exception 'FAIL: weekly results changed'; end if;
end $$;
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a0';
set role authenticated;
do $$ begin
  if (select points from season_standings where league_id = 2 and display_name = 'Nora') <> 1
  then raise exception 'FAIL: another league was restarted'; end if;
end $$;
reset role;

-- ---------- A new week counts; the old one still doesn't ----------
insert into weeks (id, league_id, season, week_num, start_date, end_date)
select 900, 1, 2026, 2, next_week, next_week + 6 from t;
insert into games (id, season, game_date, tipoff_utc, home_team_id, away_team_id, home_score, away_score, status, game_type)
select 900, 2026, next_week + 3, (next_week + 3 + time '19:00') at time zone 'America/Los_Angeles', 2, 20, 100, 90, 'final', 'regular' from t;
insert into slate_games values (900, 900);
insert into picks (league_id, player_id, game_id, picked_team_id) values (1, 1, 900, 2);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$ begin
  if (select points from season_standings where league_id = 1 and player_id = 1) <> 1
  then raise exception 'FAIL: should count only the new week'; end if;
end $$;
reset role;

-- ---------- Undo ----------
select restart_standings(1, null);
set role authenticated;
do $$ begin
  if (select points from season_standings where league_id = 1 and player_id = 1) <> 2
  then raise exception 'FAIL: undo did not bring the points back'; end if;
end $$;
reset role;
reset request.jwt.claim.sub;

delete from weeks where id = 900;
delete from games where id = 900;
do $$ begin
  if (select picks from before_restart)  is distinct from (select jsonb_agg(p order by p) from picks p)
  or (select weekly from before_restart) is distinct from (select jsonb_agg(s order by s) from all_weekly_standings s)
  then raise exception 'FAIL: picks or weekly results changed'; end if;
  raise notice 'ok: standings restart per league, SQL editor only, undoable, picks untouched';
end $$;
