-- Account tests (005). Runs in CI after security_test.sql and reuses its
-- fixtures: games 1–6 in week 1, players Daniel (1) and Pat (2).
-- Signed-in requests are simulated by setting the JWT user id that auth.uid() reads.

-- ---------- Fixtures (as the owner) ----------
-- security_test.sql inserts players with fixed ids; move the id counter past them.
select setval('players_id_seq', (select max(id) from players));
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000d', 'daniel@example.com'),
  ('00000000-0000-0000-0000-00000000000e', 'Erin@Example.com'),
  ('00000000-0000-0000-0000-0000000000ff', 'stranger@example.com');  -- account with no player

-- Commissioner tools: link an existing player (keeps picks) and add a new one.
do $$
declare
  msg text;
  pw  text;
begin
  msg := link_account('Daniel', 'DANIEL@example.com ');
  if msg !~ '^Daniel is linked to DANIEL@example\.com\. Temporary password: pick-[0-9a-f]{10}$'
  then raise exception 'FAIL: link_account message: %', msg; end if;
  pw := substring(msg from 'pick-[0-9a-f]{10}$');
  if not exists (select 1 from auth.users
                 where email = 'daniel@example.com'
                   and encrypted_password = extensions.crypt(pw, encrypted_password))
  then raise exception 'FAIL: temporary password does not match the stored hash'; end if;
  if (select user_id from players where display_name = 'Daniel') <> '00000000-0000-0000-0000-00000000000d'
  then raise exception 'FAIL: Daniel not linked'; end if;

  perform link_account('Erin', 'erin@example.com');
  if (select count(*) from players where display_name = 'Erin' and must_change_password) <> 1
  then raise exception 'FAIL: new player Erin not added'; end if;

  -- Linking twice is fine; linking an account or name that's taken is not.
  perform link_account('Daniel', 'daniel@example.com');
  begin perform link_account('Pat', 'daniel@example.com');
        raise exception 'FAIL: one account linked to two players';
  exception when raise_exception then
    if sqlerrm not like '%already linked to Daniel' then raise; end if; end;
  begin perform link_account('Erin', 'stranger@example.com');
        raise exception 'FAIL: two accounts linked to one player';
  exception when raise_exception then
    if sqlerrm not like 'Erin is already linked to another account' then raise; end if; end;
  begin perform link_account('Nobody', 'nobody@example.com');
        raise exception 'FAIL: linked a missing account';
  exception when raise_exception then
    if sqlerrm not like 'No account for nobody@example.com%' then raise; end if; end;

  -- A reset gives a new password and makes the player change it again.
  update players set must_change_password = false where display_name = 'Daniel';
  pw := reset_password('daniel@example.com');
  if not exists (select 1 from auth.users where email = 'daniel@example.com'
                   and encrypted_password = extensions.crypt(pw, encrypted_password))
     or not (select must_change_password from players where display_name = 'Daniel')
  then raise exception 'FAIL: reset_password'; end if;
  raise notice 'ok: link_account and reset_password (commissioner tools)';
end $$;

-- ---------- The public website, signed out (anon) ----------
set role anon;
do $$ begin
  begin perform get_me();               raise exception 'FAIL: anon called get_me()';         exception when insufficient_privilege then null; end;
  begin perform submit_pick(1, 26);     raise exception 'FAIL: anon called submit_pick';      exception when insufficient_privilege then null; end;
  begin perform get_my_picks(1);        raise exception 'FAIL: anon called get_my_picks';     exception when insufficient_privilege then null; end;
  begin perform password_changed();     raise exception 'FAIL: anon called password_changed'; exception when insufficient_privilege then null; end;
  begin perform reset_password('daniel@example.com');
        raise exception 'FAIL: anon reset a password'; exception when insufficient_privilege then null; end;
  begin perform link_account('X', 'stranger@example.com');
        raise exception 'FAIL: anon linked an account'; exception when insufficient_privilege then null; end;
  begin perform save_pick(1, 1, 26);    raise exception 'FAIL: anon called save_pick';        exception when insufficient_privilege then null; end;
  begin perform * from auth.users;      raise exception 'FAIL: anon read auth.users';         exception when insufficient_privilege then null; end;
  raise notice 'ok: signed-out visitors cannot use account functions or commissioner tools';
end $$;
reset role;

-- ---------- A signed-in account that isn't linked to a player ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ff';
set role authenticated;
do $$
declare got text;
begin
  if exists (select 1 from get_me()) then raise exception 'FAIL: unlinked account has a player'; end if;
  begin perform submit_pick(1, 26); exception when raise_exception then got := sqlerrm; end;
  if got is distinct from 'No player for this account' then raise exception 'FAIL: unlinked submit_pick: %', got; end if;
  if exists (select 1 from get_my_picks(1)) then raise exception 'FAIL: unlinked account sees picks'; end if;
  raise notice 'ok: an account with no player can do nothing';
end $$;
reset role;

-- ---------- Signed in as Daniel ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;

do $$ begin
  begin perform * from picks;        raise exception 'FAIL: member read picks';        exception when insufficient_privilege then null; end;
  begin perform * from players;      raise exception 'FAIL: member read players';      exception when insufficient_privilege then null; end;
  begin perform * from pick_results; raise exception 'FAIL: member read pick_results'; exception when insufficient_privilege then null; end;
  begin perform * from auth.users;   raise exception 'FAIL: member read auth.users';   exception when insufficient_privilege then null; end;
  begin insert into picks values (1, 1, 26);
        raise exception 'FAIL: member inserted a pick directly'; exception when insufficient_privilege then null; end;
  begin update games set home_score = 0;
        raise exception 'FAIL: member updated games'; exception when insufficient_privilege then null; end;
  begin perform reset_password('erin@example.com');
        raise exception 'FAIL: member reset a password'; exception when insufficient_privilege then null; end;
  begin perform link_account('Daniel', 'stranger@example.com');
        raise exception 'FAIL: member linked an account'; exception when insufficient_privilege then null; end;
  begin perform save_pick(2, 1, 26); raise exception 'FAIL: member saved a pick as someone else'; exception when insufficient_privilege then null; end;
  if exists (select 1 from information_schema.columns
             where table_name in ('players_public', 'weekly_standings', 'season_standings')
               and column_name in ('access_token', 'user_id', 'email'))
  then raise exception 'FAIL: a member view exposes tokens, account ids or emails'; end if;
  raise notice 'ok: members cannot read or write picks/players/accounts directly';
end $$;

-- The same pick rules apply when signed in.
do $$
declare
  cases text[][] := array[
    array['2', '20', 'Pick is locked'],                  -- final
    array['6', '20', 'Pick is locked'],                  -- tipped off, status not updated yet
    array['5', '14', 'Pick is locked'],                  -- postponed
    array['1', '2',  'Team is not playing in this game'],
    array['4', '26', 'Game is not on a slate'],
    array['99','26', 'Game not found']
  ];
  c text[];
  got text;
begin
  foreach c slice 1 in array cases loop
    got := null;
    begin
      perform submit_pick(c[1]::bigint, c[2]::int);
    exception when raise_exception then got := sqlerrm;
    end;
    if got is distinct from c[3] then
      raise exception 'FAIL: submit_pick(%, %) expected "%", got "%"', c[1], c[2], c[3], coalesce(got, 'success');
    end if;
  end loop;
  raise notice 'ok: signed-in submit_pick enforces locks, slate, team and game';
end $$;

-- Picks save under the signed-in player only, and can be edited before tip-off.
select submit_pick(1, 14);
select submit_pick(1, 26);
do $$ begin
  if (select picked_team_id from get_my_picks(1) where game_id = 1) <> 26
  then raise exception 'FAIL: pick edit did not stick'; end if;
  if (select count(*) from get_my_picks(1)) <> 3   -- game 1, plus Daniel's earlier picks on 2 and 3
  then raise exception 'FAIL: get_my_picks returned someone else''s picks'; end if;
  if (select display_name from get_me()) <> 'Daniel' or not (select must_change_password from get_me())
  then raise exception 'FAIL: get_me()'; end if;
  perform password_changed();
  if (select must_change_password from get_me()) then raise exception 'FAIL: password_changed'; end if;
  if exists (select 1 from get_week_picks(1) where game_id = 1)
  then raise exception 'FAIL: unlocked pick visible to members'; end if;
  if (select count(*) from season_standings) <> 3 then raise exception 'FAIL: members read standings'; end if;
  if (select count(*) from games) <> 6 then raise exception 'FAIL: members read games'; end if;
  raise notice 'ok: signed-in picks save, edit, stay private until tip-off; standings readable';
end $$;
reset role;

do $$ begin
  if (select picked_team_id from picks where player_id = 1 and game_id = 1) <> 26
     or (select picked_team_id from picks where player_id = 2 and game_id = 1) <> 26
     or (select must_change_password from players where display_name = 'Erin') is not true
  then raise exception 'FAIL: picks or password flag saved under the wrong player'; end if;
  raise notice 'ok: each change landed on the signed-in player only';
end $$;
reset request.jwt.claim.sub;
