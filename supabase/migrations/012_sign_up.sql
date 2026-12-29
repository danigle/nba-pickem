-- 012_sign_up.sql
-- For public sign-up: a new account picks a name and becomes a player in no
-- league, then creates or joins one. Names are now unique within a league, not
-- across the whole site: strangers can't use up "Matt" for everyone.
-- Safe to run while the site is live. Sign-up itself stays off until it's
-- switched on in Supabase (README → Opening sign-up).

begin;

alter table players drop constraint players_display_name_key;
drop index players_name_any_case;

-- ---------- Name rules (internal: not granted to anyone) ----------

-- Tidy a name so it can't look like someone else's (as in 009): plain forms of
-- styled letters, no invisible characters, single spaces. Stops on a bad length.
create function tidy_name(p_name text)
returns text
language plpgsql immutable set search_path = public
as $$
declare
  v_name text := normalize(p_name, NFKC);
begin
  v_name := regexp_replace(v_name,
    '[\u0001-\u0008\u000E-\u001F\u007F-\u009F\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180B-\u180F'
    '\u200B-\u200F\u2028-\u202E\u2060-\u206F\u2800\uFE00-\uFE0F\uFEFF\U000E0000-\U000E0FFF]', '', 'g');
  v_name := btrim(regexp_replace(v_name, '\s+', ' ', 'g'));
  if v_name is null or char_length(v_name) not between 1 and 20 then
    raise exception 'Name must be 1 to 20 characters';
  end if;
  return v_name;
end;
$$;

-- Is this name used by another player in the league?
create function name_taken(p_league_id int, p_player_id int, p_name text)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from league_members m join players p on p.id = m.player_id
    where m.league_id = p_league_id
      and p.id is distinct from p_player_id
      and lower(p.display_name) = lower(p_name));
$$;

-- ---------- For signed-in players ----------

-- First step after signing up: pick a name. Returns it as stored.
create function create_player(p_name text)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_name text;
begin
  if auth.uid() is null then
    raise exception 'Sign in first';
  end if;
  v_name := tidy_name(p_name);
  insert into players (display_name, user_id, must_change_password) values (v_name, auth.uid(), false);
  return v_name;
exception when unique_violation then
  raise exception 'This account already has a name';
end;
$$;

-- As in 009, but the name only has to be free in the player's own leagues.
-- Locking each league's invite row (join_league does too) means two people
-- can't take the same name at the same moment.
create or replace function change_name(p_name text)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_player_id int := current_player_id();
  v_name      text;
begin
  if v_player_id is null then
    raise exception 'No player for this account';
  end if;
  v_name := tidy_name(p_name);
  perform 1 from league_invites where league_id in (select my_league_ids()) order by league_id for update;
  if exists (select 1 from my_league_ids() l where name_taken(l, v_player_id, v_name)) then
    raise exception 'Another player already has that name';
  end if;
  update players set display_name = v_name where id = v_player_id;
  return v_name;
end;
$$;

-- As in 011, and the player's name must be free in the league.
create or replace function join_league(p_code text)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  v_player_id int := current_player_id();
  v_max       int := (select players_per_league from league_limits());
  v_name      text;
  v_league_id int;
begin
  if v_player_id is null then
    raise exception 'No player for this account';
  end if;
  -- One join, rename or link replacement at a time per league.
  select league_id into v_league_id from league_invites where code = p_code for update;
  if v_league_id is null then
    raise exception 'This invite link no longer works. Ask the commissioner for a new one';
  end if;
  if exists (select 1 from league_members where league_id = v_league_id and player_id = v_player_id) then
    return v_league_id;
  end if;
  if (select count(*) from league_members where league_id = v_league_id) >= v_max then
    raise exception 'This league is full (% players)', v_max;
  end if;
  -- Locked so a rename in another tab can't slip in between.
  select display_name into v_name from players where id = v_player_id for update;
  if name_taken(v_league_id, v_player_id, v_name) then
    raise exception 'This league already has a player named %. Change your name from the account menu, then join', v_name;
  end if;
  insert into league_members (league_id, player_id) values (v_league_id, v_player_id);
  return v_league_id;
end;
$$;

-- ---------- Commissioner tools (SQL editor only) ----------

-- As in 011. A name only identifies a player who has no account yet (after a
-- restore, say); otherwise this adds a new player.
create or replace function link_account(p_display_name text, p_email text, p_join_first_league boolean default true)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_first   int := (select min(id) from leagues);
  v_user_id uuid;
  v_player  players%rowtype;
begin
  select id into v_user_id from auth.users where lower(email) = lower(trim(p_email));
  if v_user_id is null then
    raise exception 'No account for %. Create it first: Authentication → Users → Add user', p_email;
  end if;

  select * into v_player from players where user_id = v_user_id;
  if found then
    if v_player.display_name <> p_display_name then
      raise exception '% is already linked to %', p_email, v_player.display_name;
    end if;
  else
    if (select count(*) from players where user_id is null and display_name = p_display_name) > 1 then
      raise exception 'Several players without an account are named %. Set user_id by hand', p_display_name;
    end if;
    update players set user_id = v_user_id
     where user_id is null and display_name = p_display_name
    returning * into v_player;
    if not found then
      if p_join_first_league and name_taken(v_first, null, p_display_name) then
        raise exception 'The league already has a player named %', p_display_name;
      end if;
      insert into players (display_name, user_id) values (p_display_name, v_user_id)
      returning * into v_player;
    end if;
  end if;

  if p_join_first_league then
    if name_taken(v_first, v_player.id, v_player.display_name) then
      raise exception 'The league already has a player named %', p_display_name;
    end if;
    insert into league_members (league_id, player_id)
    values (v_first, v_player.id)
    on conflict do nothing;
  end if;

  return format('%s is linked to %s. Temporary password: %s',
                p_display_name, trim(p_email), reset_password(p_email));
end;
$$;

-- Delete someone who asked for it: account, name, picks, and any league with
-- nobody else in it. A league they run that has other players must be handed over
-- first.
create function delete_account(p_email text)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_user_id   uuid;
  v_player_id int;
  v_runs      text;
begin
  select id into v_user_id from auth.users where lower(email) = lower(trim(p_email));
  if v_user_id is null then
    raise exception 'No account for %', p_email;
  end if;
  select id into v_player_id from players where user_id = v_user_id;

  select string_agg(format('%s (id %s)', l.name, l.id), ', ') into v_runs
  from leagues l
  where l.commissioner_id = v_player_id
    and exists (select 1 from league_members m where m.league_id = l.id and m.player_id <> v_player_id);
  if v_runs is not null then
    raise exception 'They run leagues with other players: %. Change commissioner_id in leagues first', v_runs;
  end if;

  delete from leagues where commissioner_id = v_player_id;
  delete from players where id = v_player_id;
  delete from auth.users where id = v_user_id;
  return format('Deleted %s', trim(p_email));
end;
$$;

-- ---------- Permissions ----------
-- Take back Supabase's default grants, then grant exactly what each role needs.
-- (Replaced functions keep the grants they had.)
revoke all on function tidy_name(text)             from public, anon, authenticated;
revoke all on function name_taken(int, int, text)  from public, anon, authenticated;
revoke all on function create_player(text)         from public, anon, authenticated;
revoke all on function delete_account(text)        from public, anon, authenticated;
grant execute on function create_player(text) to authenticated;

commit;

notify pgrst, 'reload schema';
