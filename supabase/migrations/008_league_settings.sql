-- 008_league_settings.sql
-- League settings the commissioner edits on the site: name and games per week.
-- One league for now, but settings are per league (with an id and a
-- commissioner) so multiple leagues can build on this table.

create table leagues (
  id               serial primary key,
  name             text not null check (name = btrim(name) and char_length(name) between 1 and 40),
  slate_size       int  not null default 7 check (slate_size between 1 and 10),
  commissioner_id  int references players(id) on delete set null,
  updated_at       timestamptz not null default now()
);
alter table leagues enable row level security;

-- The current league. In a brand-new database there are no players yet: set
-- commissioner_id after adding them (README → Setup).
insert into leagues (name, commissioner_id)
values ('NBA Pick''em', (select id from players where display_name = 'Daniel'));

-- The signed-in player's league. No rows if the account isn't a player.
create function get_league()
returns table (league_id int, name text, slate_size int, is_commissioner boolean)
language sql stable security definer set search_path = public
as $$
  select id, name, slate_size, coalesce(commissioner_id = current_player_id(), false)
  from leagues
  where current_player_id() is not null
  order by id
  limit 1;
$$;

-- Save settings. Only that league's commissioner can; the rule lives here, not
-- in the UI. A new slate_size applies to the next slate generated.
create function update_league(p_league_id int, p_name text, p_slate_size int)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_name text := btrim(p_name);
begin
  if not exists (select 1 from leagues
                 where id = p_league_id and commissioner_id = current_player_id()) then
    raise exception 'Only the commissioner can change league settings';
  end if;
  if v_name is null or char_length(v_name) not between 1 and 40 then
    raise exception 'League name must be 1 to 40 characters';
  end if;
  if p_slate_size is null or p_slate_size not between 1 and 10 then
    raise exception 'Games per week must be 1 to 10';
  end if;
  update leagues
     set name = v_name, slate_size = p_slate_size, updated_at = now()
   where id = p_league_id;
end;
$$;

-- ---------- Permissions ----------
-- Take back Supabase's default grants, then grant exactly what each role needs.
-- The table itself is closed to the site: members go through the functions.
revoke all on leagues from public, anon, authenticated;
revoke all on function get_league()                 from public, anon, authenticated;
revoke all on function update_league(int, text, int) from public, anon, authenticated;
grant execute on function get_league()                 to authenticated;
grant execute on function update_league(int, text, int) to authenticated;

-- The Python jobs (slate, backup, restore). Said outright instead of relying on
-- Supabase's default grants for new tables.
grant select, insert, update on leagues to service_role;
