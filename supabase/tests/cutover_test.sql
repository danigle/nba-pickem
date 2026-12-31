-- Cutover tests (006). Runs in CI after accounts_test.sql, reusing its fixtures.

-- ---------- Signed out (anon): nothing at all ----------
set role anon;
do $$ begin
  if exists (select 1 from pg_proc where proname in ('get_me', 'submit_pick', 'get_my_picks')
                                     and pg_get_function_identity_arguments(oid) like 'p_token%')
  then raise exception 'FAIL: private-link functions still exist'; end if;
  begin perform get_week_picks(1);       raise exception 'FAIL: anon read week picks';  exception when insufficient_privilege then null; end;
  begin perform * from season_standings; raise exception 'FAIL: anon read standings';   exception when insufficient_privilege then null; end;
  begin perform * from weekly_standings; raise exception 'FAIL: anon read standings';   exception when insufficient_privilege then null; end;
  begin perform * from players_public;   raise exception 'FAIL: anon read player names'; exception when insufficient_privilege then null; end;
  begin perform * from team_records;     raise exception 'FAIL: anon read records';     exception when insufficient_privilege then null; end;
  begin perform * from games;            raise exception 'FAIL: anon read games';       exception when insufficient_privilege then null; end;
  begin perform * from weeks;            raise exception 'FAIL: anon read weeks';       exception when insufficient_privilege then null; end;
  raise notice 'ok: after cutover, signed-out visitors see nothing and private links are gone';
end $$;
reset role;

-- ---------- Signed in, but not a player ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ff';
set role authenticated;
do $$ begin
  if exists (select 1 from get_week_picks(1)) then raise exception 'FAIL: non-player read week picks'; end if;
  raise notice 'ok: an account with no player cannot see anyone''s picks';
end $$;
reset role;

-- ---------- Signed in as a player: everything still works ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
select submit_pick(1, 14);
do $$ begin
  if (select picked_team_id from get_my_picks(1) where game_id = 1) <> 14 then raise exception 'FAIL: pick after cutover'; end if;
  if exists (select 1 from get_week_picks(1) where game_id = 1) then raise exception 'FAIL: unlocked pick visible'; end if;
  if (select count(*) from get_week_picks(1) where game_id = 2) <> 2 then raise exception 'FAIL: locked picks hidden from members'; end if;
  if (select points from season_standings where display_name = 'Daniel') <> 1 then raise exception 'FAIL: standings after cutover'; end if;
  if (select count(*) from games) <> 6 or (select count(*) from teams) <> 4 then raise exception 'FAIL: members read schedule'; end if;
  if not exists (select 1 from team_records where wins + losses > 0) then raise exception 'FAIL: members read team records'; end if;
  raise notice 'ok: after cutover, players pick, see locked picks and standings';
end $$;
reset role;
reset request.jwt.claim.sub;
