-- League separation tests (010). Runs in CI after change_name_test.sql, reusing
-- its accounts: Daniel (…0d), Erin (…0e), a stranger with no player (…ff), and
-- games 1–6 on league 1's week 1 (game 1 open, game 2 final, game 4 off the slate).

-- ---------- What the migration did ----------
do $$ begin
  if (select count(*) from league_members where league_id = 1) <> (select count(*) from players)
  then raise exception 'FAIL: not every player joined league 1'; end if;
  if (select points from all_weekly_standings where week_id = 1 and player_id = 1) <> 1
  then raise exception 'FAIL: Daniel''s point was lost'; end if;
end $$;

-- ---------- Fixtures: league 2, with Nora (commissioner) and Daniel ----------
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a0', 'nora@example.com');
insert into players (id, display_name, user_id) values (50, 'Nora', '00000000-0000-0000-0000-0000000000a0');
insert into leagues (id, name, slate_size, commissioner_id) values (2, 'Second League', 3, 50);
insert into league_members (league_id, player_id) values (2, 50), (2, 1);
insert into weeks (id, league_id, season, week_num, start_date, end_date)
values (2, 2, 2026, 1, current_date - 1, current_date + 5);
insert into slate_games values (2, 1), (2, 2), (2, 4);
insert into picks (league_id, player_id, game_id, picked_team_id) values (2, 50, 2, 20), (2, 1, 2, 2);

-- ---------- Erin: league 1 only ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ begin
  if exists (select 1 from weeks where league_id <> 1)            then raise exception 'FAIL: read another league''s weeks'; end if;
  if exists (select 1 from slate_games where week_id <> 1)        then raise exception 'FAIL: read another league''s slate'; end if;
  if exists (select 1 from players_public where display_name = 'Nora' or league_id <> 1)
                                                                  then raise exception 'FAIL: read another league''s players'; end if;
  if exists (select 1 from weekly_standings where league_id <> 1) then raise exception 'FAIL: read another league''s week'; end if;
  if exists (select 1 from season_standings where league_id <> 1) then raise exception 'FAIL: read another league''s season'; end if;
  if exists (select 1 from get_week_picks(2))                     then raise exception 'FAIL: read another league''s picks'; end if;
  if (select array_agg(l) from my_league_ids() l) <> array[1]     then raise exception 'FAIL: my_league_ids'; end if;
  if (select league_id from get_league()) <> 1                    then raise exception 'FAIL: get_league'; end if;
  begin perform submit_pick(2, 1, 26); raise exception 'FAIL: picked in another league';
        exception when raise_exception then if sqlerrm not like 'You are not in this league' then raise; end if; end;
  begin perform update_league(2, 'Hacked', 5); raise exception 'FAIL: changed another league';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  begin perform submit_pick(4, 2); raise exception 'FAIL: picked a game only on another league''s slate';
        exception when raise_exception then if sqlerrm not like 'Game is not on a slate' then raise; end if; end;
  begin perform * from league_members; raise exception 'FAIL: read league_members';
        exception when insufficient_privilege then null; end;
  begin insert into league_members values (2, 3); raise exception 'FAIL: joined a league directly';
        exception when insufficient_privilege then null; end;
  begin perform * from all_weekly_standings; raise exception 'FAIL: read every league''s standings';
        exception when insufficient_privilege then null; end;
  begin perform save_pick(1, 1, 1, 26); raise exception 'FAIL: saved a pick as someone else';
        exception when insufficient_privilege then null; end;

  -- Her own league still works, the way today's site calls it.
  perform submit_pick(1, 14);
  if (select picked_team_id from get_my_picks(1) where game_id = 1) <> 14 then raise exception 'FAIL: one-league pick'; end if;
  if (select count(*) from get_week_picks(1) where game_id = 2) <> 2      then raise exception 'FAIL: own league''s locked picks'; end if;
  if not exists (select 1 from season_standings)                          then raise exception 'FAIL: own standings'; end if;
  raise notice 'ok: a player sees and changes nothing outside their own league';
end $$;
reset role;

-- ---------- Nora: league 2's commissioner has no power over league 1 ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a0';
set role authenticated;
do $$ begin
  if exists (select 1 from players_public where display_name = 'Erin') then raise exception 'FAIL: read league 1''s players'; end if;
  if (select league_id from get_league()) <> 2 or not (select is_commissioner from get_league()) then raise exception 'FAIL: own league'; end if;
  perform update_league(2, 'Nora''s League', 4);
  begin perform update_league(1, 'Hacked', 5); raise exception 'FAIL: changed league 1';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  if (select points from season_standings where display_name = 'Nora') <> 1 then raise exception 'FAIL: league 2 points'; end if;
  raise notice 'ok: a commissioner only controls their own league';
end $$;
reset role;

-- ---------- Daniel: in both. Same game, separate picks and points ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$ begin
  perform submit_pick(1, 1, 26);
  perform submit_pick(2, 1, 14);
  if (select picked_team_id from get_my_picks(1) where game_id = 1) <> 26
     or (select picked_team_id from get_my_picks(2) where game_id = 1) <> 14
  then raise exception 'FAIL: the same game''s picks mixed between leagues'; end if;
  if (select points from season_standings where player_id = 1 and league_id = 1) <> 1
     or (select points from season_standings where player_id = 1 and league_id = 2) <> 0
  then raise exception 'FAIL: points mixed between leagues'; end if;
  if exists (select 1 from get_week_picks(2) where game_id = 1) then raise exception 'FAIL: unlocked pick visible'; end if;
  begin perform submit_pick(2, 2, 20); raise exception 'FAIL: picked after tip-off';
        exception when raise_exception then if sqlerrm not like 'Pick is locked' then raise; end if; end;
  begin perform submit_pick(1, 26); raise exception 'FAIL: guessed the league';
        exception when raise_exception then if sqlerrm not like 'Reload%' then raise; end if; end;
  raise notice 'ok: one player''s picks and points stay separate per league';
end $$;
reset role;

-- ---------- Leaving a league ends access to it ----------
delete from league_members where league_id = 2 and player_id = 1;
set role authenticated;
do $$ begin
  if exists (select 1 from weeks where league_id = 2) or exists (select 1 from get_week_picks(2))
     or exists (select 1 from season_standings where league_id = 2)
  then raise exception 'FAIL: a former member still sees the league'; end if;
end $$;
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a0';
set role authenticated;
do $$ begin
  if exists (select 1 from get_week_picks(2) where player_id = 1) then raise exception 'FAIL: a former member''s picks still show'; end if;
  raise notice 'ok: leaving a league ends access to it';
end $$;
reset role;

-- ---------- Accounts in no league, and signed-out visitors ----------
-- This is what a stranger would see if public sign-up were on.
do $$
declare who text;
begin
  insert into players (id, display_name, user_id) values (51, 'Loner', '00000000-0000-0000-0000-0000000000ff');
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000ff', false);
end $$;
set role authenticated;
do $$ begin
  if exists (select 1 from weeks) or exists (select 1 from slate_games) or exists (select 1 from players_public)
     or exists (select 1 from weekly_standings) or exists (select 1 from season_standings)
     or exists (select 1 from get_league()) or exists (select 1 from get_week_picks(1))
  then raise exception 'FAIL: a player in no league can see one'; end if;
  begin perform submit_pick(1, 26); raise exception 'FAIL: picked without a league';
        exception when raise_exception then if sqlerrm not like 'You are not in a league%' then raise; end if; end;
end $$;
reset role;
delete from players where id = 51;  -- now an account with no player at all
set role authenticated;
do $$ begin
  if exists (select 1 from weeks) or exists (select 1 from slate_games) or exists (select 1 from players_public)
     or exists (select 1 from weekly_standings) or exists (select 1 from season_standings) or exists (select 1 from my_league_ids())
  then raise exception 'FAIL: an account with no player can see a league'; end if;
  raise notice 'ok: an account in no league sees no names, slates or standings';
end $$;
reset role;
reset request.jwt.claim.sub;
set role anon;
do $$ begin
  begin perform my_league_ids();       raise exception 'FAIL: anon called my_league_ids'; exception when insufficient_privilege then null; end;
  begin perform submit_pick(1, 1, 26); raise exception 'FAIL: anon called submit_pick';   exception when insufficient_privilege then null; end;
  begin perform * from league_members; raise exception 'FAIL: anon read league_members';  exception when insufficient_privilege then null; end;
  begin perform * from players_public; raise exception 'FAIL: anon read player names';    exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ---------- New players added by Daniel land in league 1 ----------
insert into auth.users (email) values ('sam@example.com');
select setval('players_id_seq', 100);
do $$ begin
  perform link_account('Sam', 'sam@example.com');
  perform link_account('Sam', 'sam@example.com');
  if (select array_agg(m.league_id) from league_members m join players p on p.id = m.player_id
      where p.display_name = 'Sam') is distinct from array[1]
  then raise exception 'FAIL: link_account did not add the player to league 1'; end if;
  raise notice 'ok: link_account adds the player to the first league';
end $$;
