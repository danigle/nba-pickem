-- Team weights tests (015). Runs in CI last, reusing the earlier accounts:
-- Daniel (…0d) runs league 1, Erin (…0e) plays in it, Nora (…a0) runs league 2.
insert into teams (id, abbreviation, city, name, full_name)
select 900 + n, a, a, a, a from unnest(array['SAC', 'LAL', 'OKC', 'BOS']) with ordinality v(a, n)
where not exists (select 1 from teams where abbreviation = a);

do $$ begin
  if (select top_mode || '/' || top_teams || '/' || team_weights from leagues where id = 1)
     <> 'one/6/{"LAL": "top3", "SAC": 2}' then raise exception 'FAIL: league 1 lost its preferences'; end if;
  if exists (select 1 from leagues where id <> 1 and (top_mode, top_teams, team_weights) is distinct from ('one', 6, '{}'::jsonb))
  then raise exception 'FAIL: another league is not neutral'; end if;
end $$;

-- ---------- Signed out ----------
set role anon;
do $$ begin
  begin perform get_team_weights(1); raise exception 'FAIL: anon read weights'; exception when insufficient_privilege then null; end;
  begin perform update_team_weights(1, 'off', 6, '{}'); raise exception 'FAIL: anon changed weights'; exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ---------- A player, and another league's commissioner ----------
create function pg_temp.refused() returns void language plpgsql as $$ begin
  begin perform get_team_weights(1); raise exception 'FAIL: read weights';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  begin perform update_team_weights(1, 'off', 1, '{}'); raise exception 'FAIL: changed weights';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
end $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.refused();
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a0';
set role authenticated;
select pg_temp.refused();
do $$ begin
  perform update_team_weights(2, 'favor', 3, '{"BOS": 0}');
  if (select top_mode from get_team_weights(2)) <> 'favor' then raise exception 'FAIL: could not change their own league'; end if;
  raise notice 'ok: only a league''s own commissioner sees or changes its weights';
end $$;
reset role;

-- ---------- The commissioner, within the limits ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$
declare bad record;
begin
  perform update_team_weights(1, 'off', 1, '{"SAC": 0.25, "LAL": "top3", "OKC": 5}');
  for bad in select * from (values
      (null, 6, '{}'), ('always', 6, '{}'), ('one', 0, '{}'), ('one', 7, '{}'), ('one', null, '{}'),
      ('one', 6, null), ('one', 6, '[]'), ('one', 6, '5'), ('one', 6, '{"XXX": 2}'),
      ('one', 6, '{"SAC": 1}'), ('one', 6, '{"SAC": 100}'), ('one', 6, '{"SAC": -1}'), ('one', 6, '{"SAC": null}'),
      ('one', 6, '{"SAC": "2"}'), ('one', 6, '{"SAC": {"a": 1}}'),
      ('one', 6, '{"SAC": 2, "LAL": 2, "OKC": 2, "BOS": 2}')) v(mode, top, weights)
  loop
    begin perform update_team_weights(1, bad.mode, bad.top, bad.weights::jsonb); raise exception 'FAIL: accepted % % %', bad.mode, bad.top, bad.weights;
          exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; end;
  end loop;
  if (select top_mode || '/' || top_teams || '/' || team_weights from get_team_weights(1))
     <> 'off/1/{"LAL": "top3", "OKC": 5, "SAC": 0.25}' then raise exception 'FAIL: settings not kept'; end if;
  raise notice 'ok: the commissioner can set weights, within the limits';
end $$;
reset role;
reset request.jwt.claim.sub;

-- ---------- The Python jobs ----------
set role service_role;
do $$ begin
  if (select team_weights ->> 'SAC' from leagues where id = 1) <> '0.25' then raise exception 'FAIL: jobs cannot read weights'; end if;
end $$;
reset role;
