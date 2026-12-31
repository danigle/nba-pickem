-- 015_team_weights.sql
-- Each league's commissioner decides how its games are picked: how top teams are
-- treated, and weights for up to 3 teams. Until now only league 1 had
-- preferences, in jobs/slate_prefs.toml. A change applies to the next slate.
-- Run this BEFORE merging: the slate job and the Team weights page need it. The
-- live site and jobs don't use any of it yet, so it's safe to run at any time.

begin;

alter table leagues
  -- off: no special treatment. one: at least one top-team game a week.
  -- favor: that, and top teams count double in the draw for the other games.
  add column top_mode     text  not null default 'one' check (top_mode in ('off', 'one', 'favor')),
  -- How many teams count as top teams, by win %.
  add column top_teams    int   not null default 6 check (top_teams between 1 and 6),
  -- {"SAC": 2, "LAL": "top3"}: teams that aren't at 1. 0 = never; "top3" = only as
  -- the top-team game, and only while ranked in the top 3.
  add column team_weights jsonb not null default '{}' check (jsonb_typeof(team_weights) = 'object');

-- League 1 keeps the preferences it had in slate_prefs.toml.
update leagues set team_weights = '{"SAC": 2, "LAL": "top3"}' where id = 1;

-- For the Team weights page. Commissioner only.
create function get_team_weights(p_league_id int)
returns table (top_mode text, top_teams int, team_weights jsonb)
language plpgsql stable security definer set search_path = public
as $$
begin
  perform require_commissioner(p_league_id);
  return query select l.top_mode, l.top_teams, l.team_weights from leagues l where l.id = p_league_id;
end;
$$;

create function update_team_weights(p_league_id int, p_top_mode text, p_top_teams int, p_team_weights jsonb)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_max int := 3;
begin
  perform require_commissioner(p_league_id);
  if p_top_mode is null or p_top_mode not in ('off', 'one', 'favor') then
    raise exception 'Choose how top teams are treated';
  end if;
  if p_top_teams is null or p_top_teams not between 1 and 6 then
    raise exception 'Top teams must be 1 to 6';
  end if;
  if p_team_weights is null or jsonb_typeof(p_team_weights) <> 'object' then
    raise exception 'Team weights are missing';
  end if;
  if (select count(*) from jsonb_object_keys(p_team_weights)) > v_max then
    raise exception 'You can set weights for up to % teams', v_max;
  end if;
  if exists (select 1 from jsonb_object_keys(p_team_weights) k
             where not exists (select 1 from teams t where t.abbreviation = k)) then
    raise exception 'Unknown team';
  end if;
  if exists (select 1 from jsonb_each(p_team_weights) w
             where w.value not in ('0', '0.25', '0.5', '0.75', '1.5', '2', '3', '4', '5', '"top3"')) then
    raise exception 'Choose a weight from the list';
  end if;
  update leagues
     set top_mode = p_top_mode, top_teams = p_top_teams, team_weights = p_team_weights, updated_at = now()
   where id = p_league_id;
end;
$$;

-- ---------- Permissions ----------
-- Take back Supabase's default grants, then grant exactly what each role needs.
revoke all on function get_team_weights(int)                      from public, anon, authenticated;
revoke all on function update_team_weights(int, text, int, jsonb) from public, anon, authenticated;
grant execute on function get_team_weights(int)                      to authenticated;
grant execute on function update_team_weights(int, text, int, jsonb) to authenticated;

commit;

notify pgrst, 'reload schema';
