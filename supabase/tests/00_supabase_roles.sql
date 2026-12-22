-- CI only: the parts of Supabase the migrations rely on, so they run on plain Postgres.
create role anon nologin;
create role authenticated nologin;
grant usage on schema public to anon, authenticated;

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
create function auth.uid() returns uuid
language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
