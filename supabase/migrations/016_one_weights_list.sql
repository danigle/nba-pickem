-- 016_one_weights_list.sql
-- One list decides how a league's games are picked: a weight for the top 6 teams,
-- and up to 3 teams with their own. The separate top-team settings from 015
-- are gone, and there are fewer weights: "always", 3, 2, 0.5, 0.25 and 0 (never).
-- Run this, then merge right away: the Team weights page can't load in between, and
-- the Monday slate job needs both. The rest of the site isn't affected.

begin;

-- Chances for each of the top 6 teams by win %, unless the team has its own weight.
alter table leagues add column top_weight int not null default 2 check (top_weight in (1, 2, 3));
update leagues set top_weight = 1 where top_mode = 'off';

-- Weights already saved move to the closest one left.
update leagues l
   set team_weights = (
     select jsonb_object_agg(w.key, case w.value
              when '"top3"' then '0.25'::jsonb
              when '5'      then '3'
              when '4'      then '3'
              when '1.5'    then '2'
              when '0.75'   then '0.5'
              else w.value end)
     from jsonb_each(l.team_weights) w)
 where team_weights <> '{}';

drop function get_team_weights(int);
drop function update_team_weights(int, text, int, jsonb);
alter table leagues drop column top_mode, drop column top_teams;

-- For the Team weights page. Commissioner only.
create function get_team_weights(p_league_id int)
returns table (top_weight int, team_weights jsonb)
language plpgsql stable security definer set search_path = public
as $$
begin
  perform require_commissioner(p_league_id);
  return query select l.top_weight, l.team_weights from leagues l where l.id = p_league_id;
end;
$$;

create function update_team_weights(p_league_id int, p_top_weight int, p_team_weights jsonb)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_max int := 3;
begin
  perform require_commissioner(p_league_id);
  if p_top_weight is null or p_top_weight not in (1, 2, 3) then
    raise exception 'Choose a weight for the top teams';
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
             where w.value not in ('"always"', '3', '2', '0.5', '0.25', '0')) then
    raise exception 'Choose a weight from the list';
  end if;
  update leagues
     set top_weight = p_top_weight, team_weights = p_team_weights, updated_at = now()
   where id = p_league_id;
end;
$$;

-- ---------- Permissions ----------
-- Take back Supabase's default grants, then grant exactly what each role needs.
revoke all on function get_team_weights(int)                from public, anon, authenticated;
revoke all on function update_team_weights(int, int, jsonb) from public, anon, authenticated;
grant execute on function get_team_weights(int)                to authenticated;
grant execute on function update_team_weights(int, int, jsonb) to authenticated;

commit;

notify pgrst, 'reload schema';
