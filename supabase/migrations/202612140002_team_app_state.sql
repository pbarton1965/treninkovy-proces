-- Transitional, team-scoped JSON snapshot for the existing browser app.
-- It preserves every legacy field and ID while the UI is moved to Supabase.
create table if not exists public.team_app_state (
  team_id text primary key references public.teams(id) on delete cascade,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
alter table public.team_app_state enable row level security;
grant select on public.profiles to authenticated;
grant select, insert, update, delete on public.teams to authenticated;
drop policy if exists teams_admin_write on public.teams;
create policy teams_admin_write on public.teams for all to authenticated
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin'))
  with check (exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin'));
drop policy if exists team_app_state_read on public.team_app_state;
create policy team_app_state_read on public.team_app_state
  for select to authenticated using (public.can_access_team(team_id));
drop policy if exists team_app_state_insert on public.team_app_state;
create policy team_app_state_insert on public.team_app_state
  for insert to authenticated with check (public.can_edit_team(team_id));
drop policy if exists team_app_state_update on public.team_app_state;
create policy team_app_state_update on public.team_app_state
  for update to authenticated using (public.can_edit_team(team_id))
  with check (public.can_edit_team(team_id));
drop policy if exists team_app_state_delete on public.team_app_state;
create policy team_app_state_delete on public.team_app_state
  for delete to authenticated using (public.can_edit_team(team_id));
grant select, insert, update, delete on public.team_app_state to authenticated;

-- Seed the compatibility snapshot from the exact archived JSON. Conflicting
-- rows are left untouched so reapplying this migration cannot overwrite edits.
insert into public.team_app_state(team_id, data)
select
  t.id,
  jsonb_build_object(
    'teams', jsonb_build_array(t.legacy_data),
    'players', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(li.payload->'players','[]'::jsonb)) x where x->>'teamId'=t.id), '[]'::jsonb),
    'matches', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(li.payload->'matches','[]'::jsonb)) x where x->>'teamId'=t.id), '[]'::jsonb),
    'trainings', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(li.payload->'trainings','[]'::jsonb)) x where x->>'teamId'=t.id), '[]'::jsonb),
    'standings', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(li.payload->'standings','[]'::jsonb)) x where x->>'teamId'=t.id), '[]'::jsonb),
    'attendance', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(li.payload->'attendance','[]'::jsonb)) x where exists (
      select 1 from jsonb_array_elements(coalesce(li.payload->'trainings','[]'::jsonb)) tr
      where tr->>'id'=x->>'trainingId' and tr->>'teamId'=t.id
    )), '[]'::jsonb),
    'ratings', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(li.payload->'ratings','[]'::jsonb)) x where x->>'teamId'=t.id), '[]'::jsonb),
    'selectedTeam', to_jsonb(t.id),
    'importInfo', coalesce(li.payload->'importInfo','{}'::jsonb)
  )
from public.teams t
cross join lateral (
  select payload from public.legacy_imports
  order by imported_at desc
  limit 1
) li
where exists (
  select 1 from jsonb_array_elements(coalesce(li.payload->'teams','[]'::jsonb)) x
  where x->>'id'=t.id
)
on conflict (team_id) do nothing;
