-- Name change tests (009). Runs in CI after league_test.sql, reusing its
-- accounts: Daniel (…0d), Erin (…0e), a stranger with no player (…ff).

-- ---------- Signed out, or no player: refused ----------
set role anon;
do $$ begin
  begin perform change_name('Hacked'); raise exception 'FAIL: anon called change_name';
        exception when insufficient_privilege then null; end;
end $$;
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ff';
set role authenticated;
do $$ begin
  begin perform change_name('Hacked'); raise exception 'FAIL: non-player changed a name';
        exception when raise_exception then if sqlerrm not like 'No player%' then raise; end if; end;
  raise notice 'ok: only players can change a name';
end $$;
reset role;

-- ---------- A player changes their own name, and nothing else ----------
create temp table before_names as select id, display_name from players;
create temp table before_points as select player_id, season, points from season_standings;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$
declare bad text;
begin
  if change_name(E'  Dunk \t\n Lord ') <> 'Dunk Lord' then raise exception 'FAIL: spaces not tidied'; end if;
  if (select display_name from get_me()) <> 'Dunk Lord' then raise exception 'FAIL: name not saved'; end if;

  foreach bad in array array['', '   ', null, repeat('x', 21), U&'\200B\2800\FEFF'] loop
    begin perform change_name(bad); raise exception 'FAIL: accepted "%"', bad;
          exception when raise_exception then if sqlerrm not like 'Name must be%' then raise; end if; end;
  end loop;

  -- Someone else's name, however it's dressed up: case, spaces, invisible
  -- characters, full-width letters, text-direction marks.
  foreach bad in array array['Erin', 'eRIN', ' Erin ', U&'Er\200Bin', U&'Erin\FE0F',
                             U&'\FF25rin', U&'\202EErin', U&'Er\+0E0061in'] loop
    begin perform change_name(bad); raise exception 'FAIL: took Erin''s name as "%"', bad;
          exception when raise_exception then if sqlerrm not like 'Another player%' then raise; end if; end;
  end loop;
  if (select display_name from get_me()) <> 'Dunk Lord' then raise exception 'FAIL: a refused name was saved'; end if;

  -- Your own name in different capitals is fine, and so are accents and 20 characters.
  if change_name('DUNK LORD') <> 'DUNK LORD' then raise exception 'FAIL: own name refused'; end if;
  if change_name('Jokić 🏀') <> 'Jokić 🏀' then raise exception 'FAIL: accents or emoji lost'; end if;
  perform change_name(repeat('x', 20));

  begin update players set display_name = 'Hacked'; raise exception 'FAIL: player updated players directly';
        exception when insufficient_privilege then null; end;
end $$;
reset role;

do $$ begin
  if (select count(*) from players p join before_names b using (id) where p.display_name <> b.display_name) <> 1
     or (select display_name from players where user_id = '00000000-0000-0000-0000-00000000000d') <> repeat('x', 20)
  then raise exception 'FAIL: changed someone else''s name'; end if;
  if exists (select player_id, season, points from season_standings except select * from before_points)
     or exists (select * from before_points except select player_id, season, points from season_standings)
  then raise exception 'FAIL: a new name changed the standings'; end if;
  begin insert into players (display_name) values ('ERIN'); raise exception 'FAIL: added a second Erin';
        exception when unique_violation then null; end;
  raise notice 'ok: players change only their own name, no look-alikes, points carry over';
end $$;
reset request.jwt.claim.sub;
