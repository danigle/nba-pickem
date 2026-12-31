-- CI only: the parts of Supabase the migrations rely on, so they run on plain Postgres.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;  -- the Python jobs
create role supabase_auth_admin nologin;  -- Supabase Auth, which calls our sign-up check
grant usage on schema public to anon, authenticated, service_role;

-- Like Supabase: new tables and functions in public are granted to the API roles
-- by default, so a migration that forgets to lock something down fails the tests.
alter default privileges in schema public grant all on tables to anon, authenticated;
alter default privileges in schema public grant all on functions to anon, authenticated;

-- Supabase keeps pgcrypto in the "extensions" schema.
create schema extensions;
create extension pgcrypto with schema extensions;

-- A minimal auth schema: the users table and auth.uid(), which reads the
-- signed-in user's id from the request's JWT (tests set it directly).
create schema auth;
grant usage on schema auth to anon, authenticated;
create table auth.users (
  id                  uuid primary key default gen_random_uuid(),
  email               text unique,
  encrypted_password  text,
  updated_at          timestamptz
);
-- Signed-in devices. As in Supabase, deleting a session deletes its refresh tokens.
create table auth.sessions (
  id       uuid primary key default gen_random_uuid(),
  user_id  uuid not null references auth.users(id) on delete cascade
);
create table auth.refresh_tokens (
  id          bigint generated always as identity primary key,
  session_id  uuid references auth.sessions(id) on delete cascade
);
create function auth.uid() returns uuid
language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
