-- Create and join tests (011). Runs in CI after separate_leagues_test.sql, reusing
-- its accounts: Daniel (…0d, league 1's commissioner), Erin (…0e, league 1), Nora
-- (…a0, runs league 2) and an account with no player (…ff).
select setval('leagues_id_seq', (select max(id) from leagues));

do $$ begin
  if (select count(*) from league_invites) <> 2 then raise exception 'FAIL: existing leagues got no invite link'; end if;
end $$;

-- Tests need the codes; the site can only get them through get_invite().
create temp table codes as select league_id, code from league_invites;
grant select, insert, update on codes to authenticated;

-- ---------- Signed out, and accounts with no player ----------
set role anon;
do $$
declare f text;
begin
  foreach f in array array['get_my_leagues()', 'create_league(''x'', 7)', 'preview_invite(''x'')', 'join_league(''x'')',
                           'get_invite(1)', 'replace_invite(1)', 'remove_member(1, 1)', 'link_account(''x'', ''x'')'] loop
    begin execute 'select ' || f; raise exception 'FAIL: anon called %', f;
          exception when insufficient_privilege then null; end;
  end loop;
  begin perform * from league_invites; raise exception 'FAIL: anon read invites'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ff';
set role authenticated;
do $$ begin
  if exists (select 1 from preview_invite((select code from codes where league_id = 1)))
     or exists (select 1 from get_my_leagues()) then raise exception 'FAIL: non-player saw a league'; end if;
  begin perform create_league('x', 7); raise exception 'FAIL: non-player created a league';
        exception when raise_exception then if sqlerrm not like 'No player%' then raise; end if; end;
  begin perform join_league((select code from codes where league_id = 1)); raise exception 'FAIL: non-player joined';
        exception when raise_exception then if sqlerrm not like 'No player%' then raise; end if; end;
  raise notice 'ok: only players can create, preview or join';
end $$;
reset role;

-- ---------- Erin creates leagues ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$
declare
  v_id int;
  bad  record;
begin
  v_id := create_league('  Hoop Dreams ', 5);
  if (select name || '/' || slate_size || '/' || is_commissioner from get_my_leagues() where league_id = v_id) <> 'Hoop Dreams/5/true'
  then raise exception 'FAIL: league not created as asked'; end if;
  if (select array_agg(display_name) from players_public where league_id = v_id) <> array['Erin']
  then raise exception 'FAIL: the creator is not the only member'; end if;
  insert into codes values (v_id, get_invite(v_id));
  if (select code from codes where league_id = v_id) !~ '^[0-9a-f]{18}$' then raise exception 'FAIL: invite code'; end if;

  for bad in select * from (values ('', 7), (null, 7), (repeat('x', 41), 7), ('ok', 0), ('ok', 11), ('ok', null)) v(name, size) loop
    begin perform create_league(bad.name, bad.size); raise exception 'FAIL: accepted % / %', bad.name, bad.size;
          exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; end;
  end loop;

  perform create_league('Two', 7);
  perform create_league('Three', 7);
  begin perform create_league('Four', 7); raise exception 'FAIL: created a fourth league';
        exception when raise_exception then if sqlerrm not like '%the limit' then raise; end if; end;

  -- Other people's leagues: no link, no changes.
  begin perform get_invite(1);       raise exception 'FAIL: read league 1''s link';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  begin perform replace_invite(1);   raise exception 'FAIL: replaced league 1''s link';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  begin perform remove_member(1, 1); raise exception 'FAIL: removed a player from league 1';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  begin perform * from league_invites; raise exception 'FAIL: read invites directly';
        exception when insufficient_privilege then null; end;
  begin perform require_commissioner(1); raise exception 'FAIL: called an internal function';
        exception when insufficient_privilege then null; end;
  raise notice 'ok: players create leagues within the limits and control only their own';
end $$;
reset role;

-- ---------- Daniel joins with the link ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$
declare
  v_id   int := (select max(league_id) from codes);
  v_code text := (select code from codes order by league_id desc limit 1);
begin
  if exists (select 1 from preview_invite('nope')) then raise exception 'FAIL: previewed a bad link'; end if;
  if (select name || '/' || players || '/' || is_member from preview_invite(v_code)) <> 'Hoop Dreams/1/false'
  then raise exception 'FAIL: preview'; end if;
  begin perform join_league('nope'); raise exception 'FAIL: joined with a bad link';
        exception when raise_exception then if sqlerrm not like 'This invite link no longer works%' then raise; end if; end;
  begin perform join_league(null); raise exception 'FAIL: joined with no link';
        exception when raise_exception then if sqlerrm not like 'This invite link no longer works%' then raise; end if; end;
  if join_league(v_code) <> v_id or join_league(v_code) <> v_id then raise exception 'FAIL: join'; end if;
  if not (select is_member from preview_invite(v_code)) then raise exception 'FAIL: preview after joining'; end if;
  if (select is_commissioner from get_my_leagues() where league_id = v_id) then raise exception 'FAIL: joining made a commissioner'; end if;
  if (select count(*) from players_public where league_id = v_id) <> 2 then raise exception 'FAIL: joined twice'; end if;
  raise notice 'ok: a working link lets a player in once';
end $$;
reset role;

-- ---------- Erin removes Daniel: the old link dies with it ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$
declare v_id int := (select max(league_id) from codes); v_new text;
begin
  begin perform remove_member(v_id, (select player_id from get_me())); raise exception 'FAIL: commissioner removed themselves';
        exception when raise_exception then if sqlerrm not like 'You can''t remove yourself' then raise; end if; end;
  begin perform remove_member(v_id, 50); raise exception 'FAIL: removed a non-member';
        exception when raise_exception then if sqlerrm not like 'That player isn''t%' then raise; end if; end;
  v_new := remove_member(v_id, 1);
  if v_new = (select code from codes where league_id = v_id) or v_new <> get_invite(v_id) then raise exception 'FAIL: link not replaced'; end if;
end $$;
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$
declare v_id int := (select max(league_id) from codes);
begin
  if exists (select 1 from get_my_leagues() where league_id = v_id) then raise exception 'FAIL: still a member'; end if;
  begin perform join_league((select code from codes where league_id = v_id)); raise exception 'FAIL: walked back in with the old link';
        exception when raise_exception then if sqlerrm not like 'This invite link no longer works%' then raise; end if; end;
  if not exists (select 1 from get_my_leagues() where league_id = 1 and is_commissioner) then raise exception 'FAIL: lost league 1'; end if;
  raise notice 'ok: a removed player is out, and the old link no longer works';
end $$;
reset role;

-- ---------- A league holds 20 players ----------
do $$ begin
  for i in 1..18 loop
    insert into players (display_name) values ('Filler ' || i);
    insert into league_members (league_id, player_id) select 2, id from players where display_name = 'Filler ' || i;
  end loop;
end $$;
set role authenticated;
select join_league((select code from codes where league_id = 2));   -- Daniel is the 20th
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ begin
  begin perform join_league((select code from codes where league_id = 2)); raise exception 'FAIL: 21st player joined';
        exception when raise_exception then if sqlerrm not like 'This league is full%' then raise; end if; end;
  raise notice 'ok: a full league turns people away';
end $$;
reset role;
reset request.jwt.claim.sub;

-- ---------- link_account, with and without the first league ----------
insert into auth.users (email) values ('tess@example.com'), ('uma@example.com');
do $$ begin
  perform link_account('Tess', 'tess@example.com');
  perform link_account('Uma', 'uma@example.com', false);
  if (select count(*) from league_members m join players p on p.id = m.player_id where p.display_name = 'Tess') <> 1
     or exists (select 1 from league_members m join players p on p.id = m.player_id where p.display_name = 'Uma')
  then raise exception 'FAIL: link_account leagues'; end if;
  raise notice 'ok: link_account can add a player to no league';
end $$;
