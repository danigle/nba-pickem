-- 005_accounts.sql
-- Accounts (Supabase Auth, email + password), added alongside the private-link
-- functions so the live site keeps working until the cutover (006).
-- Accounts are invite only: Daniel creates each one, links it with
-- link_account(), and resets passwords with reset_password(). Emails stay in
-- auth.users; players only stores the account id.

alter table players
  add column user_id uuid unique references auth.users(id) on delete set null,
  add column must_change_password boolean not null default true;

-- The signed-in player's id, or null. Internal: not granted to anyone.
create function current_player_id()
returns int
language sql stable security definer set search_path = public
as $$
  select id from players where user_id = auth.uid();
$$;

-- The pick rules, shared by the link and account versions of submit_pick.
-- The lock lives here, not in the UI. Internal: not granted to anyone.
create function save_pick(p_player_id int, p_game_id bigint, p_team_id int)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_game games%rowtype;
begin
  select * into v_game from games where id = p_game_id;
  if not found then
    raise exception 'Game not found';
  end if;

  if not exists (select 1 from slate_games where game_id = p_game_id) then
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

  insert into picks (player_id, game_id, picked_team_id)
  values (p_player_id, p_game_id, p_team_id)
  on conflict (player_id, game_id)
  do update set picked_team_id = excluded.picked_team_id,
                updated_at     = now();
end;
$$;

-- Private-link version (until the cutover), now using the shared rules.
create or replace function submit_pick(p_token text, p_game_id bigint, p_team_id int)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_player_id int;
begin
  select id into v_player_id from players where access_token = p_token;
  if v_player_id is null then
    raise exception 'Invalid player link';
  end if;
  perform save_pick(v_player_id, p_game_id, p_team_id);
end;
$$;

-- ---------- For signed-in players (role: authenticated) ----------

-- Who am I? Empty if this account isn't linked to a player.
create function get_me()
returns table (player_id int, display_name text, must_change_password boolean)
language sql stable security definer set search_path = public
as $$
  select id, display_name, must_change_password from players where user_id = auth.uid();
$$;

create function submit_pick(p_game_id bigint, p_team_id int)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_player_id int := current_player_id();
begin
  if v_player_id is null then
    raise exception 'No player for this account';
  end if;
  perform save_pick(v_player_id, p_game_id, p_team_id);
end;
$$;

-- My own picks for a week, including ones that haven't locked yet.
create function get_my_picks(p_week_id int)
returns table (game_id bigint, picked_team_id int, is_correct boolean)
language sql stable security definer set search_path = public
as $$
  select r.game_id, r.picked_team_id, r.is_correct
  from pick_results r
  where r.player_id = current_player_id()
    and r.week_id = p_week_id;
$$;

-- Called by the site after the player sets their own password.
create function password_changed()
returns void
language sql security definer set search_path = public
as $$
  update players set must_change_password = false where user_id = auth.uid();
$$;

-- ---------- Commissioner tools (SQL editor only; granted to no one) ----------

-- Give an account a new temporary password; the player must change it after
-- signing in. Returns the temporary password to send them.
create function reset_password(p_email text)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_user_id uuid;
  v_temp    text := 'pick-' || encode(extensions.gen_random_bytes(5), 'hex');
begin
  update auth.users
     set encrypted_password = extensions.crypt(v_temp, extensions.gen_salt('bf', 10)),
         updated_at = now()
   where lower(email) = lower(trim(p_email))
  returning id into v_user_id;
  if v_user_id is null then
    raise exception 'No account for %. Create it first: Authentication → Users → Add user', p_email;
  end if;
  update players set must_change_password = true where user_id = v_user_id;
  return v_temp;
end;
$$;

-- Link an account (created in Authentication → Users) to a player: an existing
-- player by name keeps their picks and points; a new name adds a player.
-- Also sets a temporary password and returns it to send to the player.
create function link_account(p_display_name text, p_email text)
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

  return format('%s is linked to %s. Temporary password: %s',
                p_display_name, trim(p_email), reset_password(p_email));
end;
$$;

-- ---------- Permissions ----------
-- Supabase grants new functions to the API roles by default: take that back,
-- then grant exactly what each role needs.
revoke all on all functions in schema public from public, anon, authenticated;

-- Private links, until the cutover (006).
grant execute on function get_me(text)                   to anon;
grant execute on function submit_pick(text, bigint, int) to anon;
grant execute on function get_my_picks(text, int)        to anon;
grant execute on function get_week_picks(int)            to anon, authenticated;

-- Signed-in players.
grant execute on function get_me()                   to authenticated;
grant execute on function submit_pick(bigint, int)   to authenticated;
grant execute on function get_my_picks(int)          to authenticated;
grant execute on function password_changed()         to authenticated;

-- Signed-in players read the same public data and standings as the site does today.
grant select on teams, games, weeks, slate_games to authenticated;
create policy "members read" on teams       for select to authenticated using (true);
create policy "members read" on games       for select to authenticated using (true);
create policy "members read" on weeks       for select to authenticated using (true);
create policy "members read" on slate_games for select to authenticated using (true);
grant select on players_public, team_records, weekly_standings, season_standings to authenticated;

-- players, picks, pick_results and auth.users: still no grants to anon or authenticated.
