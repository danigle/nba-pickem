-- Invite-link sign-up tests (014). Runs in CI last. Calls the hook as Supabase Auth does.
do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    execute format('set local role %I', r);
    begin perform check_sign_up('{}'); raise exception 'FAIL: % called check_sign_up', r;
          exception when insufficient_privilege then null; end;
    reset role;
  end loop;
end $$;

create temp table invite as select code from league_invites where league_id = 1;
grant select on invite to supabase_auth_admin;

create function pg_temp.sign_up(p_meta jsonb) returns text language sql as $$
  select coalesce(check_sign_up(jsonb_build_object('user',
    jsonb_build_object('email', 'zed@example.com', 'user_metadata', p_meta)))->'error'->>'message', 'allowed') $$;

set role supabase_auth_admin;
do $$
declare bad jsonb;
begin
  foreach bad in array array['{}', '{"invite_code": ""}', '{"invite_code": null}', 'null']::jsonb[] loop
    if pg_temp.sign_up(bad) not like 'You need an invite link%' then raise exception 'FAIL: % got in', bad; end if;
  end loop;
  if check_sign_up('{}')->'error' is null then raise exception 'FAIL: an empty event got in'; end if;
  if pg_temp.sign_up('{"invite_code": "wrong"}') not like 'This invite link no longer works%' then raise exception 'FAIL: wrong code got in'; end if;
  if pg_temp.sign_up((select jsonb_build_object('invite_code', code) from invite)) <> 'allowed' then raise exception 'FAIL: a working link was refused'; end if;
  begin perform 1 from league_invites; raise exception 'FAIL: Auth can read invite codes';
        exception when insufficient_privilege then null; end;
end $$;
reset role;

-- A replaced link and a full league.
begin;
update league_invites set code = 'replaced' where league_id = 1;
do $$ begin
  if pg_temp.sign_up((select jsonb_build_object('invite_code', code) from invite)) not like 'This invite link no longer%' then
    raise exception 'FAIL: a replaced link still works'; end if;
end $$;
with new as (insert into players (display_name) select 'Crowd ' || n from generate_series(1, 20) n returning id)
insert into league_members (league_id, player_id) select 1, id from new;
do $$ begin
  if pg_temp.sign_up('{"invite_code": "replaced"}') <> 'This league is full.' then raise exception 'FAIL: signed up to a full league'; end if;
  raise notice 'ok: an account needs a working invite link to a league with room';
end $$;
rollback;
