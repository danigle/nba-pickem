-- Sign-up tests (012). Runs in CI after create_and_join_test.sql, reusing its
-- accounts: Daniel (…0d, in leagues 1 and 2), Erin (…0e), Nora (…a0, runs league
-- 2), and …ff, an account with no player: just what a new sign-up looks like.
delete from league_members where player_id in (select id from players where display_name like 'Filler%');

set role anon;
do $$
declare f text;
begin
  foreach f in array array['create_player(''x'')', 'tidy_name(''x'')', 'name_taken(1, 1, ''x'')', 'delete_account(''x'')'] loop
    begin execute 'select ' || f; raise exception 'FAIL: anon called %', f;
          exception when insufficient_privilege then null; end;
  end loop;
end $$;
reset role;

-- ---------- A new account picks a name ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ff';
set role authenticated;
do $$
declare bad text; f text;
begin
  foreach f in array array['tidy_name(''x'')', 'name_taken(1, 1, ''x'')', 'delete_account(''nora@example.com'')'] loop
    begin execute 'select ' || f; raise exception 'FAIL: a member called %', f;
          exception when insufficient_privilege then null; end;
  end loop;
  foreach bad in array array['', '   ', null, repeat('x', 21), U&'\200B'] loop
    begin perform create_player(bad); raise exception 'FAIL: accepted "%"', bad;
          exception when raise_exception then if sqlerrm not like 'Name must be%' then raise; end if; end;
  end loop;
  -- "Erin" is taken in league 1, which this person isn't in: no matter.
  if create_player(E'  Erin ') <> 'Erin' then raise exception 'FAIL: name not tidied'; end if;
  if (select must_change_password from get_me()) then raise exception 'FAIL: asked to replace the password they just chose'; end if;
  begin perform create_player('Second'); raise exception 'FAIL: one account made two players';
        exception when raise_exception then if sqlerrm not like 'This account already%' then raise; end if; end;
  if exists (select 1 from get_my_leagues()) or exists (select 1 from players_public) or exists (select 1 from weeks)
  then raise exception 'FAIL: a new sign-up can see a league'; end if;
  raise notice 'ok: a new sign-up picks a name and starts in no league, seeing nobody';
end $$;
reset role;

-- ---------- Names are unique within a league ----------
create temp table codes2 as select league_id, code from league_invites;
grant select on codes2 to authenticated;
set role authenticated;
do $$ begin
  begin perform join_league((select code from codes2 where league_id = 1)); raise exception 'FAIL: two Erins in league 1';
        exception when raise_exception then if sqlerrm not like 'This league already has a player named Erin%' then raise; end if; end;
  perform join_league((select code from codes2 where league_id = 2));
  begin perform change_name('nORA'); raise exception 'FAIL: took a name in their own league';
        exception when raise_exception then if sqlerrm not like 'Another player%' then raise; end if; end;
  perform change_name('Tess');   -- a league 1 name; not in league 2
  perform change_name('TESS');   -- own name, new capitals
  perform change_name('Zed');
  perform join_league((select code from codes2 where league_id = 1));
  begin perform change_name('Tess'); raise exception 'FAIL: checked only one of their leagues';
        exception when raise_exception then if sqlerrm not like 'Another player%' then raise; end if; end;
  raise notice 'ok: names are unique within each of a player''s leagues, and free elsewhere';
end $$;
reset role;
reset request.jwt.claim.sub;

-- ---------- Commissioner tools ----------
insert into auth.users (email) values ('tess2@example.com'), ('vic@example.com');
insert into players (display_name) values ('Vic');   -- restored from a backup: no account yet
do $$
declare v_id int := (select id from players where display_name = 'Vic');
begin
  begin perform link_account('tess', 'tess2@example.com'); raise exception 'FAIL: two Tesses in league 1';
        exception when raise_exception then if sqlerrm not like 'The league already has%' then raise; end if; end;
  perform link_account('Tess', 'tess2@example.com', false);
  perform link_account('Vic', 'vic@example.com');
  if (select id from players where display_name = 'Vic' and user_id is not null) <> v_id
  then raise exception 'FAIL: link_account did not reuse the restored player'; end if;
  if (select count(*) from players where display_name = 'Tess') <> 2 then raise exception 'FAIL: link_account'; end if;

  -- Deleting: refused while others depend on them, complete otherwise.
  begin perform delete_account('nora@example.com'); raise exception 'FAIL: deleted a commissioner with players';
        exception when raise_exception then if sqlerrm not like 'They run leagues with other players: Nora''s League%' then raise; end if; end;
  begin perform delete_account('nobody@example.com'); raise exception 'FAIL: deleted nobody';
        exception when raise_exception then if sqlerrm not like 'No account%' then raise; end if; end;
  insert into picks (league_id, player_id, game_id, picked_team_id) values (1, v_id, 1, 26);
  insert into leagues (id, name, commissioner_id) values (500, 'Solo', v_id);
  insert into league_members (league_id, player_id) values (500, v_id);
  perform delete_account(' VIC@example.com');
  if exists (select 1 from auth.users where email = 'vic@example.com') or exists (select 1 from players where id = v_id)
     or exists (select 1 from picks where player_id = v_id) or exists (select 1 from leagues where id = 500)
  then raise exception 'FAIL: something was left behind'; end if;
  if not exists (select 1 from players where display_name = 'Erin') or not exists (select 1 from leagues where id = 1)
  then raise exception 'FAIL: deleted too much'; end if;
  raise notice 'ok: link_account and delete_account';
end $$;
