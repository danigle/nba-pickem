-- League settings tests (008). Runs in CI after reset_sessions_test.sql, reusing
-- its accounts: Daniel (…0d, commissioner), Erin (…0e, player), a stranger (…ff).

do $$ begin
  if (select count(*) from leagues) <> 1
     or (select name || '/' || slate_size from leagues) <> 'NBA Pick''em/7'
     or (select commissioner_id from leagues) <> (select id from players where display_name = 'Daniel')
  then raise exception 'FAIL: league not seeded with today''s settings'; end if;
end $$;

-- ---------- Signed out: nothing ----------
set role anon;
do $$ begin
  begin perform * from leagues;    raise exception 'FAIL: anon read leagues';       exception when insufficient_privilege then null; end;
  begin perform get_league();      raise exception 'FAIL: anon called get_league';  exception when insufficient_privilege then null; end;
  begin perform update_league(1, 'x', 5);
        raise exception 'FAIL: anon called update_league'; exception when insufficient_privilege then null; end;
  raise notice 'ok: signed-out visitors cannot see or change the league';
end $$;
reset role;

-- ---------- Account with no player: sees nothing, changes nothing ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ff';
set role authenticated;
do $$ begin
  if exists (select 1 from get_league()) then raise exception 'FAIL: non-player read the league'; end if;
  begin perform update_league(1, 'Hacked', 5); raise exception 'FAIL: non-player changed the league';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
end $$;
reset role;

-- A league with no commissioner belongs to nobody (null must not match null).
update leagues set commissioner_id = null;
set role authenticated;
do $$ begin
  begin perform update_league(1, 'Hacked', 5); raise exception 'FAIL: non-player owned an unowned league';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  raise notice 'ok: an account with no player cannot see or change the league';
end $$;
reset role;
update leagues set commissioner_id = (select id from players where display_name = 'Daniel');

-- ---------- Player who isn't the commissioner: reads only ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ begin
  if (select is_commissioner from get_league()) is distinct from false then raise exception 'FAIL: Erin is commissioner'; end if;
  if (select name from get_league()) <> 'NBA Pick''em' then raise exception 'FAIL: member cannot read the league name'; end if;
  begin perform update_league(1, 'Hacked', 5); raise exception 'FAIL: player changed the league';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  begin update leagues set slate_size = 1; raise exception 'FAIL: player updated leagues directly';
        exception when insufficient_privilege then null; end;
  begin perform * from leagues; raise exception 'FAIL: player read leagues directly';
        exception when insufficient_privilege then null; end;
  raise notice 'ok: players see the league but cannot change it';
end $$;
reset role;

-- ---------- Commissioner: saves, within the limits ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$
declare bad record;
begin
  if not (select is_commissioner from get_league()) then raise exception 'FAIL: Daniel is not commissioner'; end if;
  perform update_league(1, '  Dunk Dynasty ', 10);
  if (select name || '/' || slate_size from get_league()) <> 'Dunk Dynasty/10' then raise exception 'FAIL: settings not saved'; end if;
  for bad in select * from (values ('', 7), ('   ', 7), (null, 7), (repeat('x', 41), 7),
                                   ('ok', 0), ('ok', 11), ('ok', null)) v(name, size)
  loop
    begin perform update_league(1, bad.name, bad.size); raise exception 'FAIL: accepted % / %', bad.name, bad.size;
          exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; end;
  end loop;
  begin perform update_league(999, 'Other', 5); raise exception 'FAIL: changed a league that is not theirs';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  if (select name || '/' || slate_size from get_league()) <> 'Dunk Dynasty/10' then raise exception 'FAIL: a rejected save changed settings'; end if;
  raise notice 'ok: the commissioner can change settings, within the limits';
end $$;
reset role;
reset request.jwt.claim.sub;

-- ---------- The Python jobs ----------
set role service_role;
do $$ begin
  if (select slate_size from leagues) <> 10 then raise exception 'FAIL: jobs cannot read the league'; end if;
  raise notice 'ok: the slate job reads the setting';
end $$;
reset role;
