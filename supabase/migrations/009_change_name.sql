-- 009_change_name.sql
-- Players change their own display name on the site. Picks and points belong to
-- the player's id, so they carry over; the new name shows on past weeks too.

-- "daniel" can't sit next to "Daniel" in the standings. The index (not just the
-- function) holds the rule, so two players saving at the same moment can't
-- both get a name.
create unique index players_name_any_case on players (lower(display_name));

-- Save the signed-in player's new name. Returns it as stored, after tidying.
create function change_name(p_name text)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_player_id int := current_player_id();
  v_name      text;
begin
  if v_player_id is null then
    raise exception 'No player for this account';
  end if;

  -- Tidy up so a name can't look like someone else's: plain forms of styled
  -- letters, no invisible characters, single spaces.
  v_name := normalize(p_name, NFKC);
  v_name := regexp_replace(v_name,
    '[\u0001-\u0008\u000E-\u001F\u007F-\u009F\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180B-\u180F'
    '\u200B-\u200F\u2028-\u202E\u2060-\u206F\u2800\uFE00-\uFE0F\uFEFF\U000E0000-\U000E0FFF]', '', 'g');
  v_name := btrim(regexp_replace(v_name, '\s+', ' ', 'g'));

  if v_name is null or char_length(v_name) not between 1 and 20 then
    raise exception 'Name must be 1 to 20 characters';
  end if;

  update players set display_name = v_name where id = v_player_id;
  return v_name;
exception when unique_violation then
  raise exception 'Another player already has that name';
end;
$$;

-- ---------- Permissions ----------
-- Take back Supabase's default grants, then let signed-in players in.
revoke all on function change_name(text) from public, anon, authenticated;
grant execute on function change_name(text) to authenticated;
