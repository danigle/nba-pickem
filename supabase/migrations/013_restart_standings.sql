-- 013_restart_standings.sql
-- Start a league's season standings over at 0, for testing. Points are added up
-- from saved picks each time, so this only sets the date to count from: picks and
-- weekly results stay as they are, and clearing the date brings the points back.
-- SQL editor only: league commissioners can't do this.
-- Safe to run while the site is live; no points change until a date is set.

begin;

-- Season standings count weeks starting on or after this Monday. Null = every week.
alter table leagues add column standings_from date
  check (extract(isodow from standings_from) = 1);

-- As in 010, minus the weeks before standings_from. Those are filtered inside the
-- sum, not dropped, so everyone still shows (with 0) right after a restart.
create or replace view season_standings as
select s.season,
       s.player_id,
       s.display_name,
       coalesce(sum(s.points) filter (
         where l.standings_from is null or w.start_date >= l.standings_from), 0)::int as points,
       s.league_id
from weekly_standings s
join weeks w   on w.id = s.week_id
join leagues l on l.id = s.league_id
group by s.season, s.player_id, s.display_name, s.league_id;

-- Daniel's tool (SQL editor only). A null date undoes it.
create function restart_standings(p_league_id int, p_from date)
returns text
language plpgsql set search_path = public
as $$
declare
  v_name text;
begin
  if extract(isodow from p_from) <> 1 then
    raise exception '% is not a Monday. Weeks start on Mondays', p_from;
  end if;
  update leagues set standings_from = p_from where id = p_league_id returning name into v_name;
  if not found then
    raise exception 'No league with id %', p_league_id;
  end if;
  if p_from is null then
    return format('%s: season standings count every week again', v_name);
  end if;
  return format('%s: season standings count from the week of %s', v_name, p_from);
end;
$$;

-- ---------- Permissions ----------
-- Take back Supabase's default grants. (The replaced view keeps the grants it had.)
revoke all on function restart_standings(int, date) from public, anon, authenticated;

commit;

notify pgrst, 'reload schema';
