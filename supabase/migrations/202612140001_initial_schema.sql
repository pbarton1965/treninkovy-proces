-- Initial Supabase schema. Legacy entity IDs remain TEXT and are preserved.
create extension if not exists pgcrypto;

create table public.clubs (id text primary key, name text not null, created_at timestamptz not null default now());
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text, role text not null default 'assistant' check (role in ('admin','coach','assistant')),
  created_at timestamptz not null default now()
);
create table public.teams (
  id text primary key, club_id text not null references public.clubs(id) on delete cascade,
  name text not null, category text, source text, legacy_data jsonb not null default '{}'::jsonb
);
create table public.team_members (
  team_id text not null references public.teams(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  role text not null check (role in ('coach','assistant')), permissions jsonb not null default '{}'::jsonb,
  primary key (team_id, profile_id)
);
create table public.players (
  id text primary key, name text not null, date_of_birth date, photo_path text,
  legacy_data jsonb not null default '{}'::jsonb
);
create table public.team_players (
  id text primary key, team_id text not null references public.teams(id) on delete cascade,
  player_id text not null references public.players(id) on delete cascade,
  shirt_number integer, position text, active boolean not null default true,
  legacy_data jsonb not null default '{}'::jsonb, unique(team_id, player_id)
);
create table public.seasons (id text primary key, name text not null);
create table public.team_seasons (
  id text primary key, team_id text not null references public.teams(id) on delete cascade,
  season_id text not null references public.seasons(id) on delete cascade, competition text,
  unique(team_id, season_id)
);
create table public.matches (
  id text primary key, team_id text not null references public.teams(id) on delete cascade,
  team_season_id text references public.team_seasons(id) on delete set null,
  opponent text not null, match_date date, match_time time, competition text, place text, home text,
  status text, goals_for integer, goals_against integer, round text, source text,
  legacy_data jsonb not null default '{}'::jsonb
);
create table public.trainings (
  id text primary key, team_id text not null references public.teams(id) on delete cascade,
  team_season_id text references public.team_seasons(id) on delete set null,
  starts_at timestamptz, title text, place text, notes text, legacy_data jsonb not null default '{}'::jsonb
);
create table public.attendance (
  id text primary key, training_id text not null references public.trainings(id) on delete cascade,
  player_id text not null references public.players(id) on delete cascade,
  status text not null, note text, legacy_data jsonb not null default '{}'::jsonb,
  unique(training_id, player_id)
);
create table public.match_events (
  id text primary key, match_id text not null references public.matches(id) on delete cascade,
  player_id text references public.players(id) on delete set null,
  event_type text not null, minute integer,
  related_player_id text references public.players(id) on delete set null,
  legacy_data jsonb not null default '{}'::jsonb
);
create table public.lineups (
  id text primary key, match_id text not null references public.matches(id) on delete cascade,
  player_id text not null references public.players(id) on delete cascade,
  starter boolean not null default true, position text, shirt_number integer, minutes integer,
  formation_position jsonb, legacy_data jsonb not null default '{}'::jsonb,
  unique(match_id, player_id)
);
create table public.player_assessments (
  id text primary key, team_id text not null references public.teams(id) on delete cascade,
  player_id text not null references public.players(id) on delete cascade,
  assessed_at timestamptz, assessor_id uuid references public.profiles(id) on delete set null,
  score numeric, notes text, legacy_data jsonb not null default '{}'::jsonb
);
create table public.standings (
  id text primary key, team_season_id text not null references public.team_seasons(id) on delete cascade,
  position integer not null, name text not null, played integer, wins integer, draws integer, losses integer,
  goals_for integer, goals_against integer, points integer, legacy_data jsonb not null default '{}'::jsonb,
  unique(team_season_id, position)
);
create table public.legacy_imports (
  id uuid primary key default gen_random_uuid(), source_hash text not null unique,
  source_name text not null, payload jsonb not null, imported_at timestamptz not null default now()
);

-- Membership checks use definer functions to avoid policy recursion.
create function public.can_access_team(target_team_id text) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.teams t where t.id=target_team_id and (
   exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin')
   or exists(select 1 from public.team_members tm where tm.team_id=t.id and tm.profile_id=auth.uid() and
     (tm.role='coach' or coalesce((tm.permissions->>'read')::boolean,false)))
 ));
$$;
create function public.can_edit_team(target_team_id text) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.teams t where t.id=target_team_id and (
   exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin')
   or exists(select 1 from public.team_members tm where tm.team_id=t.id and tm.profile_id=auth.uid() and
     (tm.role='coach' or coalesce((tm.permissions->>'write')::boolean,false)))
 ));
$$;
create function public.can_access_player(target_player_id text) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.team_players tp where tp.player_id=target_player_id and public.can_access_team(tp.team_id));
$$;

alter table public.clubs enable row level security;
alter table public.profiles enable row level security;
alter table public.teams enable row level security;
alter table public.team_members enable row level security;
alter table public.players enable row level security;
alter table public.team_players enable row level security;
alter table public.seasons enable row level security;
alter table public.team_seasons enable row level security;
alter table public.matches enable row level security;
alter table public.trainings enable row level security;
alter table public.attendance enable row level security;
alter table public.match_events enable row level security;
alter table public.lineups enable row level security;
alter table public.player_assessments enable row level security;
alter table public.standings enable row level security;
alter table public.legacy_imports enable row level security;

create policy profiles_self_read on public.profiles for select to authenticated using (id=auth.uid());
create policy clubs_member_read on public.clubs for select to authenticated using
 (exists(select 1 from public.teams t where t.club_id=id and public.can_access_team(t.id)));
create policy teams_member_read on public.teams for select to authenticated using (public.can_access_team(id));
create policy team_members_member_read on public.team_members for select to authenticated using (public.can_access_team(team_id));
create policy players_team_read on public.players for select to authenticated using (public.can_access_player(id));
create policy team_players_read on public.team_players for select to authenticated using(public.can_access_team(team_id));
create policy team_players_write on public.team_players for all to authenticated using(public.can_edit_team(team_id)) with check(public.can_edit_team(team_id));
create policy seasons_member_read on public.seasons for select to authenticated using
 (exists(select 1 from public.team_seasons ts where ts.season_id=id and public.can_access_team(ts.team_id)));
create policy team_seasons_read on public.team_seasons for select to authenticated using(public.can_access_team(team_id));
create policy team_seasons_write on public.team_seasons for all to authenticated using(public.can_edit_team(team_id)) with check(public.can_edit_team(team_id));
create policy matches_read on public.matches for select to authenticated using(public.can_access_team(team_id));
create policy matches_write on public.matches for all to authenticated using(public.can_edit_team(team_id)) with check(public.can_edit_team(team_id));
create policy trainings_read on public.trainings for select to authenticated using(public.can_access_team(team_id));
create policy trainings_write on public.trainings for all to authenticated using(public.can_edit_team(team_id)) with check(public.can_edit_team(team_id));
create policy attendance_read on public.attendance for select to authenticated
 using(exists(select 1 from public.trainings tr where tr.id=training_id and public.can_access_team(tr.team_id)));
create policy attendance_write on public.attendance for all to authenticated
 using(exists(select 1 from public.trainings tr where tr.id=training_id and public.can_edit_team(tr.team_id)))
 with check(exists(select 1 from public.trainings tr where tr.id=training_id and public.can_edit_team(tr.team_id)));
create policy match_events_read on public.match_events for select to authenticated
 using(exists(select 1 from public.matches m where m.id=match_id and public.can_access_team(m.team_id)));
create policy match_events_write on public.match_events for all to authenticated
 using(exists(select 1 from public.matches m where m.id=match_id and public.can_edit_team(m.team_id)))
 with check(exists(select 1 from public.matches m where m.id=match_id and public.can_edit_team(m.team_id)));
create policy lineups_read on public.lineups for select to authenticated
 using(exists(select 1 from public.matches m where m.id=match_id and public.can_access_team(m.team_id)));
create policy lineups_write on public.lineups for all to authenticated
 using(exists(select 1 from public.matches m where m.id=match_id and public.can_edit_team(m.team_id)))
 with check(exists(select 1 from public.matches m where m.id=match_id and public.can_edit_team(m.team_id)));
create policy assessments_read on public.player_assessments for select to authenticated using(public.can_access_team(team_id));
create policy assessments_write on public.player_assessments for all to authenticated using(public.can_edit_team(team_id)) with check(public.can_edit_team(team_id));
create policy standings_read on public.standings for select to authenticated
 using(exists(select 1 from public.team_seasons ts where ts.id=team_season_id and public.can_access_team(ts.team_id)));
create policy standings_write on public.standings for all to authenticated
 using(exists(select 1 from public.team_seasons ts where ts.id=team_season_id and public.can_edit_team(ts.team_id)))
 with check(exists(select 1 from public.team_seasons ts where ts.id=team_season_id and public.can_edit_team(ts.team_id)));
-- legacy_imports deliberately has no client access policy; use trusted CLI/server only.
insert into storage.buckets(id, name, public) values ('player-photos','player-photos',false)
on conflict (id) do nothing;
create policy player_photos_team_read on storage.objects for select to authenticated using
 (bucket_id='player-photos' and public.can_access_team((storage.foldername(name))[1]));
create policy player_photos_team_insert on storage.objects for insert to authenticated with check
 (bucket_id='player-photos' and public.can_edit_team((storage.foldername(name))[1]));
create policy player_photos_team_update on storage.objects for update to authenticated
 using(bucket_id='player-photos' and public.can_edit_team((storage.foldername(name))[1]))
 with check(bucket_id='player-photos' and public.can_edit_team((storage.foldername(name))[1]));
create policy player_photos_team_delete on storage.objects for delete to authenticated using
 (bucket_id='player-photos' and public.can_edit_team((storage.foldername(name))[1]));
grant execute on function public.can_access_team(text) to authenticated;
grant execute on function public.can_edit_team(text) to authenticated;
grant execute on function public.can_access_player(text) to authenticated;

