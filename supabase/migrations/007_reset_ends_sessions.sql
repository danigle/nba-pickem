-- 007_reset_ends_sessions.sql
-- A password reset also signs the player out everywhere, so a lost phone can't
-- stay signed in. Deleting a session deletes its refresh tokens (Supabase's own
-- foreign key cascades). An access token already issued still works until it
-- expires (1 hour by default).

create or replace function reset_password(p_email text)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_user_id uuid;
  v_temp    text := 'pick-' || encode(extensions.gen_random_bytes(5), 'hex');
begin
  update auth.users
     set encrypted_password = extensions.crypt(v_temp, extensions.gen_salt('bf', 10)),
         updated_at = now()
   where lower(email) = lower(trim(p_email))
  returning id into v_user_id;
  if v_user_id is null then
    raise exception 'No account for %. Create it first: Authentication → Users → Add user', p_email;
  end if;
  delete from auth.sessions where user_id = v_user_id;
  update players set must_change_password = true where user_id = v_user_id;
  return v_temp;
end;
$$;

-- Commissioner tool: SQL editor only, granted to no API role.
revoke all on function reset_password(text) from public, anon, authenticated;
