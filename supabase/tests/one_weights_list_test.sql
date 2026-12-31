-- One weights list (016), after one_weights_list_setup.sql. Accounts: Daniel (…0d) runs
-- league 1, Erin (…0e) plays in it, Nora (…a0) runs league 2.
do $$ begin
  if (select top_weight || '/' || team_weights from leagues where id = 1) <> '2/{"LAL": 0.25, "OKC": 3, "SAC": 2}'
     or (select top_weight || '/' || team_weights from leagues where id = 2) <> '1/{"BOS": 0.5, "SAC": 0}'
     or exists (select 1 from leagues where id > 2 and (top_weight, team_weights) is distinct from (2, '{}'::jsonb))
  then raise exception 'FAIL: saved settings did not move over'; end if;
end $$;

set role anon;
do $$ begin
  begin perform get_team_weights(1); raise exception 'FAIL: anon read weights'; exception when insufficient_privilege then null; end;
  begin perform update_team_weights(1, 1, '{}'); raise exception 'FAIL: anon changed weights'; exception when insufficient_privilege then null; end;
end $$;
reset role;

-- A player in the league, and another league's commissioner.
create function pg_temp.still_refused() returns void language plpgsql as $$ begin
  begin perform get_team_weights(1); raise exception 'FAIL: read weights';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
  begin perform update_team_weights(1, 1, '{}'); raise exception 'FAIL: changed weights';
        exception when raise_exception then if sqlerrm not like 'Only the commissioner%' then raise; end if; end;
end $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.still_refused();
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a0';
set role authenticated;
select pg_temp.still_refused();
do $$ begin
  perform update_team_weights(2, 3, '{}');
  if (select top_weight from get_team_weights(2)) <> 3 then raise exception 'FAIL: could not change their own league'; end if;
  raise notice 'ok: only a league''s own commissioner sees or changes its weights';
end $$;
reset role;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
do $$
declare bad record;
begin
  perform update_team_weights(1, 2, '{"SAC": "always", "LAL": 0.25, "OKC": 0}');
  perform update_team_weights(1, 1, '{"SAC": 3, "LAL": 0.5, "OKC": 2}');
  for bad in select * from (values
      (0, '{}'), (4, '{}'), (null, '{}'), (2, null), (2, '[]'), (2, '{"XXX": 2}'), (2, '{"SAC": "top3"}'),
      (2, '{"SAC": 5}'), (2, '{"SAC": 1}'), (2, '{"SAC": -1}'), (2, '{"SAC": null}'), (2, '{"SAC": "2"}'),
      (2, '{"SAC": 2, "LAL": 2, "OKC": 2, "BOS": 2}')) v(top, weights)
  loop
    begin perform update_team_weights(1, bad.top, bad.weights::jsonb); raise exception 'FAIL: accepted % %', bad.top, bad.weights;
          exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; end;
  end loop;
  if (select top_weight || '/' || team_weights from get_team_weights(1)) <> '1/{"LAL": 0.5, "OKC": 2, "SAC": 3}'
  then raise exception 'FAIL: settings not kept'; end if;
  raise notice 'ok: only the weights on the list are accepted';
end $$;
reset role;
reset request.jwt.claim.sub;

set role service_role;
do $$ begin
  if (select top_weight from leagues where id = 1) <> 1 then raise exception 'FAIL: jobs cannot read weights'; end if;
end $$;
reset role;
