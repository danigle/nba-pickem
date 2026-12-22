-- 006_cutover.sql
-- Run on cutover Monday, right after the accounts site is live:
-- private links stop working and everything becomes members only.
-- (The access_token column stays for now; nothing can read or use it.)

drop function get_me(text);
drop function submit_pick(text, bigint, int);
drop function get_my_picks(text, int);

-- Everyone's locked picks for a week: members only.
create or replace function get_week_picks(p_week_id int)
returns table (player_id int, game_id bigint, picked_team_id int, is_correct boolean)
language sql stable security definer set search_path = public
as $$
  select r.player_id, r.game_id, r.picked_team_id, r.is_correct
  from pick_results r
  join games g on g.id = r.game_id
  where r.week_id = p_week_id
    and g.tipoff_utc <= now()
    and current_player_id() is not null;
$$;
revoke all on function get_week_picks(int) from public, anon;
grant execute on function get_week_picks(int) to authenticated;

-- Signed-out visitors see nothing: no names, standings or schedule.
revoke all on teams, games, weeks, slate_games,
              players_public, team_records, weekly_standings, season_standings from anon;
drop policy "public read" on teams;
drop policy "public read" on games;
drop policy "public read" on weeks;
drop policy "public read" on slate_games;
