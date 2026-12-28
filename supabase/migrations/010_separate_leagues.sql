-- 010_separate_leagues.sql
-- Every league gets its own members, weeks, slates and picks. Everything so far
-- becomes the first league's. Games and teams stay shared.
-- Nothing changes on the site: it still shows one league. The check at the end
-- undoes the whole migration if any pick or point would change.

begin;

-- Hold off pick saves and score updates (seconds) so before and after compare.
lock table leagues, players, weeks, slate_games, picks, games in access exclusive mode;

create temp table points_before on commit drop as
  select season, week_id, player_id, points from weekly_standings;
create temp table picks_before on commit drop as
  select player_id, game_id, picked_team_id, created_at, updated_at from picks;

-- ---------- Tables ----------
create table league_members (
  league_id  int not null references leagues(id) on delete cascade,
  player_id  int not null references players(id) on delete cascade,
  joined_at  timestamptz not null default now(),
  primary key (league_id, player_id)
);
create index league_members_player_idx on league_members (player_id);
alter table league_members enable row level security;

insert into league_members (league_id, player_id, joined_at)
select (select min(id) from leagues), id, created_at from players;

-- No default on league_id: a job that forgets it fails instead of writing to
-- someone else's league.
alter table weeks add column league_id int references leagues(id) on delete cascade;
update weeks set league_id = (select min(id) from leagues);
alter table weeks
  alter column league_id set not null,
  drop constraint weeks_season_week_num_key,
  add constraint weeks_league_season_week_num_key unique (league_id, season, week_num);

-- Picks are per league: the same game can be on two leagues' slates.
alter table picks add column league_id int references leagues(id) on delete cascade;
update picks set league_id = (select min(id) from leagues);
alter table picks
  alter column league_id set not null,
  drop constraint picks_pkey,
  add primary key (league_id, player_id, game_id);

-- ---------- Who belongs where ----------
-- The leagues the signed-in player is in. The policies and views below use it,
-- so members can call it; it only ever returns the caller's own leagues.
create function my_league_ids()
returns setof int
language sql stable security definer set search_path = public
as $$
  select league_id from league_members where player_id = current_player_id();
$$;

-- Members read their own leagues' weeks and slates. (The subquery on weeks
-- follows the weeks policy.)
alter policy "members read" on weeks
  using (league_id in (select my_league_ids()));
alter policy "members read" on slate_games
  using (week_id in (select id from weeks));

-- ---------- Views ----------
-- Views run as the owner and skip the policies above, so each one the site can
-- read filters by my_league_ids() itself. New columns go last.

create or replace view players_public as
select p.id, p.display_name, m.league_id
from players p
join league_members m on m.player_id = p.id
where m.league_id in (select my_league_ids());

-- Every league's picks, graded. Still internal: granted to no one.
create or replace view pick_results as
select p.player_id,
       sg.week_id,
       p.game_id,
       p.picked_team_id,
       case
         when g.status = 'final'
          and (g.tipoff_utc at time zone 'America/Los_Angeles')::date
              between w.start_date and w.end_date
         then p.picked_team_id = case when g.home_score > g.away_score
                                      then g.home_team_id
                                      else g.away_team_id end
       end as is_correct,
       p.league_id
from picks p
join slate_games sg on sg.game_id = p.game_id
join weeks w        on w.id = sg.week_id and w.league_id = p.league_id
join games g        on g.id = p.game_id;

-- Every league's weekly points. Internal: granted to no one. In the SQL editor,
-- read this one; the views below are empty when nobody is signed in.
create view all_weekly_standings as
select w.id      as week_id,
       w.season,
       w.week_num,
       pl.id     as player_id,
       pl.display_name,
       count(*) filter (where r.is_correct)::int as points,
       w.league_id
from weeks w
join league_members m on m.league_id = w.league_id
join players pl       on pl.id = m.player_id
left join pick_results r on r.week_id = w.id and r.player_id = pl.id
group by w.id, w.season, w.week_num, pl.id, pl.display_name, w.league_id;

create or replace view weekly_standings as
select week_id, season, week_num, player_id, display_name, points, league_id
from all_weekly_standings
where league_id in (select my_league_ids());

create or replace view season_standings as
select season,
       player_id,
       display_name,
       sum(points)::int as points,
       league_id
from weekly_standings
group by season, player_id, display_name, league_id;

-- ---------- Functions ----------

-- The pick rules, now per league. Internal: not granted to anyone.
drop function save_pick(int, bigint, int);
create function save_pick(p_league_id int, p_player_id int, p_game_id bigint, p_team_id int)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_game games%rowtype;
begin
  if not exists (select 1 from league_members
                 where league_id = p_league_id and player_id = p_player_id) then
    raise exception 'You are not in this league';
  end if;

  select * into v_game from games where id = p_game_id;
  if not found then
    raise exception 'Game not found';
  end if;

  if not exists (select 1 from slate_games sg join weeks w on w.id = sg.week_id
                 where sg.game_id = p_game_id and w.league_id = p_league_id) then
    raise exception 'Game is not on a slate';
  end if;

  if p_team_id not in (v_game.home_team_id, v_game.away_team_id) then
    raise exception 'Team is not playing in this game';
  end if;

  if v_game.tipoff_utc is null
     or now() >= v_game.tipoff_utc
     or v_game.status <> 'scheduled' then
    raise exception 'Pick is locked';
  end if;

  insert into picks (league_id, player_id, game_id, picked_team_id)
  values (p_league_id, p_player_id, p_game_id, p_team_id)
  on conflict (league_id, player_id, game_id)
  do update set picked_team_id = excluded.picked_team_id,
                updated_at     = now();
end;
$$;

-- Make or change a pick in one league.
create function submit_pick(p_league_id int, p_game_id bigint, p_team_id int)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_player_id int := current_player_id();
begin
  if v_player_id is null then
    raise exception 'No player for this account';
  end if;
  perform save_pick(p_league_id, v_player_id, p_game_id, p_team_id);
end;
$$;

-- The version today's site calls, which doesn't name a league. Fine while the
-- player is in one league; with more it refuses rather than guess.
create or replace function submit_pick(p_game_id bigint, p_team_id int)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_leagues int[] := array(select my_league_ids());
begin
  if current_player_id() is null then
    raise exception 'No player for this account';
  end if;
  if cardinality(v_leagues) = 0 then
    raise exception 'You are not in a league yet';
  end if;
  if cardinality(v_leagues) > 1 then
    raise exception 'Reload the page to choose a league';
  end if;
  perform save_pick(v_leagues[1], current_player_id(), p_game_id, p_team_id);
end;
$$;

-- Everyone's locked picks for a week: members of that week's league only.
create or replace function get_week_picks(p_week_id int)
returns table (player_id int, game_id bigint, picked_team_id int, is_correct boolean)
language sql stable security definer set search_path = public
as $$
  select r.player_id, r.game_id, r.picked_team_id, r.is_correct
  from pick_results r
  join games g on g.id = r.game_id
  where r.week_id = p_week_id
    and g.tipoff_utc <= now()
    and r.league_id in (select my_league_ids())
    -- Former members drop out of the standings, so their picks do too.
    and exists (select 1 from league_members m
                where m.league_id = r.league_id and m.player_id = r.player_id);
$$;

-- The signed-in player's league (their first, until the site can switch).
create or replace function get_league()
returns table (league_id int, name text, slate_size int, is_commissioner boolean)
language sql stable security definer set search_path = public
as $$
  select id, name, slate_size, coalesce(commissioner_id = current_player_id(), false)
  from leagues
  where id in (select my_league_ids())
  order by id
  limit 1;
$$;

-- As in 005, and also puts the player in the first league.
create or replace function link_account(p_display_name text, p_email text)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_user_id uuid;
  v_player  players%rowtype;
begin
  select id into v_user_id from auth.users where lower(email) = lower(trim(p_email));
  if v_user_id is null then
    raise exception 'No account for %. Create it first: Authentication → Users → Add user', p_email;
  end if;

  select * into v_player from players where user_id = v_user_id;
  if found and v_player.display_name <> p_display_name then
    raise exception '% is already linked to %', p_email, v_player.display_name;
  end if;

  insert into players (display_name, user_id)
  values (p_display_name, v_user_id)
  on conflict (display_name) do update set user_id = excluded.user_id
  where players.user_id is null or players.user_id = excluded.user_id
  returning * into v_player;
  if not found then
    raise exception '% is already linked to another account', p_display_name;
  end if;

  insert into league_members (league_id, player_id)
  values ((select min(id) from leagues), v_player.id)
  on conflict do nothing;

  return format('%s is linked to %s. Temporary password: %s',
                p_display_name, trim(p_email), reset_password(p_email));
end;
$$;

-- ---------- Permissions ----------
-- Take back Supabase's default grants, then grant exactly what each role needs.
-- (Replaced views and functions keep the grants they had.)
revoke all on league_members, all_weekly_standings from public, anon, authenticated;
revoke all on function my_league_ids()                   from public, anon, authenticated;
revoke all on function save_pick(int, int, bigint, int)  from public, anon, authenticated;
revoke all on function submit_pick(int, bigint, int)     from public, anon, authenticated;
grant execute on function my_league_ids()                to authenticated;
grant execute on function submit_pick(int, bigint, int)  to authenticated;

-- The Python jobs (backup, restore).
grant select, insert, update on league_members to service_role;

-- ---------- Check: nobody's points or picks changed ----------
do $$ begin
  if exists (select * from points_before
             except all select season, week_id, player_id, points from all_weekly_standings)
     or exists (select season, week_id, player_id, points from all_weekly_standings
                except all select * from points_before)
  then raise exception 'Points would change. Nothing was saved.'; end if;
  if exists (select * from picks_before
             except all select player_id, game_id, picked_team_id, created_at, updated_at from picks)
     or (select count(*) from picks) <> (select count(*) from picks_before)
  then raise exception 'Picks would change. Nothing was saved.'; end if;
end $$;

commit;

-- Tell Supabase's API about the new columns and functions right away.
notify pgrst, 'reload schema';
