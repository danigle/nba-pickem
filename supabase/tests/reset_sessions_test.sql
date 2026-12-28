-- Reset tests (007). Runs in CI after cutover_test.sql, reusing its accounts.

insert into auth.sessions (user_id) values
  ('00000000-0000-0000-0000-00000000000d'),   -- Daniel's phone
  ('00000000-0000-0000-0000-00000000000d'),   -- Daniel's laptop
  ('00000000-0000-0000-0000-00000000000e');   -- Erin
insert into auth.refresh_tokens (session_id) select id from auth.sessions;

do $$
declare pw text;
begin
  update players set must_change_password = false where display_name = 'Daniel';
  pw := reset_password('Daniel@example.com');
  if exists (select 1 from auth.sessions where user_id = '00000000-0000-0000-0000-00000000000d')
  then raise exception 'FAIL: reset left the player signed in'; end if;
  if (select count(*) from auth.sessions) <> 1 or (select count(*) from auth.refresh_tokens) <> 1
  then raise exception 'FAIL: reset touched someone else''s session, or left refresh tokens'; end if;
  if not exists (select 1 from auth.users where email = 'daniel@example.com'
                   and encrypted_password = extensions.crypt(pw, encrypted_password))
     or not (select must_change_password from players where display_name = 'Daniel')
  then raise exception 'FAIL: reset_password'; end if;
  raise notice 'ok: a reset signs that player out everywhere, and only that player';
end $$;

set role anon;
do $$ begin
  begin perform reset_password('daniel@example.com');
        raise exception 'FAIL: anon reset a password'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set role authenticated;
do $$ begin
  begin perform reset_password('daniel@example.com');
        raise exception 'FAIL: member reset a password'; exception when insufficient_privilege then null; end;
  raise notice 'ok: reset_password is still SQL-editor only';
end $$;
reset role;
