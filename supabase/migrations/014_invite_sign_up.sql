-- 014_invite_sign_up.sql
-- Sign-up with an invite link: Supabase Auth calls check_sign_up() before it
-- creates an account, and it refuses anyone without a working invite code.
-- Does nothing until it's switched on (README → Opening sign-up). Switch it on
-- BEFORE allowing sign-ups, or anyone can create an account.

begin;

-- Supabase's "Before User Created" hook. Returns {} to allow the account, or an
-- error that the sign-up form shows.
create function check_sign_up(event jsonb)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_code      text := event->'user'->'user_metadata'->>'invite_code';
  v_league_id int;
  v_message   text;
begin
  select league_id into v_league_id from league_invites where code = v_code;
  if coalesce(v_code, '') = '' then
    v_message := 'You need an invite link to create an account.';
  elsif v_league_id is null then
    v_message := 'This invite link no longer works. Ask the commissioner for a new one.';
  elsif (select count(*) from league_members where league_id = v_league_id)
        >= (select players_per_league from league_limits()) then
    v_message := 'This league is full.';
  else
    return '{}'::jsonb;
  end if;
  return jsonb_build_object('error', jsonb_build_object('http_code', 403, 'message', v_message));
end;
$$;

-- Only Supabase Auth may call it: to anyone else it would be a way to test codes.
revoke all on function check_sign_up(jsonb) from public, anon, authenticated;
grant usage on schema public to supabase_auth_admin;
grant execute on function check_sign_up(jsonb) to supabase_auth_admin;

commit;
