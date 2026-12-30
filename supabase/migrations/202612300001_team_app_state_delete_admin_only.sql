-- Restrict deleting a team's cloud data (team_app_state) to admins only.
--
-- Previously the delete policy used public.can_edit_team(team_id), so a
-- team coach or an assistant with write permission could delete the whole
-- team snapshot through the API, bypassing the in-app confirmation that
-- requires typing the team name. Reading, inserting and updating keep
-- using can_access_team / can_edit_team, so everyday saving by coaches
-- and assistants is unaffected. The teams table itself is already
-- admin-only for writes (teams_admin_write).
--
-- Safe to run repeatedly: the policy is dropped and recreated.
-- To revert, recreate the policy with public.can_edit_team(team_id).
drop policy if exists team_app_state_delete on public.team_app_state;
create policy team_app_state_delete on public.team_app_state
  for delete to authenticated
  using (exists(
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin'
  ));
