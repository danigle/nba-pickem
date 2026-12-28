-- 011_create_and_join.sql
-- Players create leagues, invite people with a link, and belong to several.
-- Public sign-up stays off: everyone here already has an account from Daniel.
-- Safe to run while the site is live; nothing it uses today changes.

-- Limits, in one place. Easy to raise: replace the function.
create function league_limits()
returns table (leagues_per_player int, players_per_league int)
language sql immutable
as $$ select 3, 20 $$;

create function new_invite_code()
returns text
language sql volatile set search_path = public
as $$ select encode(extensions.gen_random_bytes(9), 'hex') $$;

-- One working link per league. A table of its own, not a column on leagues: the
-- weekly backup of leagues is public, and a link lets people in.
create table league_invites (
  league_id   int primary key references leagues(id) on delete cascade,
  code        text not null unique default new_invite_code(),
  created_at  timestamptz not null default now()
);
alter table league_invites enable row level security;
insert into league_invites (league_id) select id from leagues;

-- ---------- For signed-in players ----------

create function get_my_leagues()
returns table (league_id int, name text, slate_size int, is_commissioner boolean)
language sql stable security definer set search_path = public
as $$
  select id, name, slate_size, coalesce(commissioner_id = current_player_id(), false)
  from leagues
  where id in (select my_league_ids())
  order by id;
$$;

-- Start a league and become its commissioner. Returns the new league's id.
create function create_league(p_name text, p_slate_size int)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  v_player_id int := current_player_id();
  v_name      text := btrim(p_name);
  v_max       int := (select leagues_per_player from league_limits());
  v_league_id int;
begin
  if v_player_id is null then
    raise exception 'No player for this account';
  end if;
  if v_name is null or char_length(v_name) not between 1 and 40 then
    raise exception 'League name must be 1 to 40 characters';
  end if;
  if p_slate_size is null or p_slate_size not between 1 and 10 then
    raise exception 'Games per week must be 1 to 10';
  end if;
  -- One at a time per player, so two quick taps can't slip past the limit.
  perform 1 from players where id = v_player_id for update;
  if (select count(*) from leagues where commissioner_id = v_player_id) >= v_max then
    raise exception 'You already run % leagues, which is the limit', v_max;
  end if;

  insert into leagues (name, slate_size, commissioner_id)
  values (v_name, p_slate_size, v_player_id)
  returning id into v_league_id;
  insert into league_members (league_id, player_id) values (v_league_id, v_player_id);
  insert into league_invites (league_id) values (v_league_id);
  return v_league_id;
end;
$$;

-- What an invite link leads to. Empty if the link doesn't work.
create function preview_invite(p_code text)
returns table (league_id int, name text, players int, is_member boolean)
language sql stable security definer set search_path = public
as $$
  select l.id, l.name,
         (select count(*)::int from league_members m where m.league_id = l.id),
         l.id in (select my_league_ids())
  from league_invites i
  join leagues l on l.id = i.league_id
  where i.code = p_code and current_player_id() is not null;
$$;

-- Join with an invite link. Joining twice is fine. Returns the league's id.
create function join_league(p_code text)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  v_player_id int := current_player_id();
  v_max       int := (select players_per_league from league_limits());
  v_league_id int;
begin
  if v_player_id is null then
    raise exception 'No player for this account';
  end if;
  -- One join (or link replacement) at a time per league, so it can't overfill.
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
  insert into league_members (league_id, player_id) values (v_league_id, v_player_id);
  return v_league_id;
end;
$$;

-- ---------- For a league's commissioner ----------

-- Internal: stop unless the signed-in player runs this league.
create function require_commissioner(p_league_id int)
returns void
language plpgsql stable security definer set search_path = public
as $$
begin
  if not exists (select 1 from leagues
                 where id = p_league_id and commissioner_id = current_player_id()) then
    raise exception 'Only the commissioner can do that';
  end if;
end;
$$;

create function get_invite(p_league_id int)
returns text
language plpgsql stable security definer set search_path = public
as $$
begin
  perform require_commissioner(p_league_id);
  return (select code from league_invites where league_id = p_league_id);
end;
$$;

-- A new link; the old one stops working.
create function replace_invite(p_league_id int)
returns text
language plpgsql security definer set search_path = public
as $$
declare v_code text := new_invite_code();
begin
  perform require_commissioner(p_league_id);
  insert into league_invites (league_id, code) values (p_league_id, v_code)
  on conflict (league_id) do update set code = excluded.code, created_at = now();
  return v_code;
end;
$$;

-- Take a player out. Their picks are kept but no longer shown or counted. The
-- link is replaced too, or they could walk straight back in. Returns the new one.
create function remove_member(p_league_id int, p_player_id int)
returns text
language plpgsql security definer set search_path = public
as $$
begin
  perform require_commissioner(p_league_id);
  if p_player_id = current_player_id() then
    raise exception 'You can''t remove yourself';
  end if;
  delete from league_members where league_id = p_league_id and player_id = p_player_id;
  if not found then
    raise exception 'That player isn''t in this league';
  end if;
  return replace_invite(p_league_id);
end;
$$;

-- ---------- Commissioner tool (SQL editor only) ----------
-- link_account('Sam', 'sam@example.com') still adds the player to the first
-- league. With false as a third value they start in no league, for someone who
-- will join another league by invite link.
drop function link_account(text, text);
create function link_account(p_display_name text, p_email text, p_join_first_league boolean default true)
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

  if p_join_first_league then
    insert into league_members (league_id, player_id)
    values ((select min(id) from leagues), v_player.id)
    on conflict do nothing;
  end if;

  return format('%s is linked to %s. Temporary password: %s',
                p_display_name, trim(p_email), reset_password(p_email));
end;
$$;

-- ---------- Permissions ----------
-- Take back Supabase's default grants, then grant exactly what each role needs.
revoke all on league_invites from public, anon, authenticated;
revoke all on function league_limits()                    from public, anon, authenticated;
revoke all on function new_invite_code()                  from public, anon, authenticated;
revoke all on function require_commissioner(int)          from public, anon, authenticated;
revoke all on function link_account(text, text, boolean)  from public, anon, authenticated;
revoke all on function get_my_leagues()                   from public, anon, authenticated;
revoke all on function create_league(text, int)           from public, anon, authenticated;
revoke all on function preview_invite(text)               from public, anon, authenticated;
revoke all on function join_league(text)                  from public, anon, authenticated;
revoke all on function get_invite(int)                    from public, anon, authenticated;
revoke all on function replace_invite(int)                from public, anon, authenticated;
revoke all on function remove_member(int, int)            from public, anon, authenticated;
grant execute on function get_my_leagues()        to authenticated;
grant execute on function create_league(text, int) to authenticated;
grant execute on function preview_invite(text)    to authenticated;
grant execute on function join_league(text)       to authenticated;
grant execute on function get_invite(int)         to authenticated;
grant execute on function replace_invite(int)     to authenticated;
grant execute on function remove_member(int, int) to authenticated;

notify pgrst, 'reload schema';
