-- 2026_06_19_lock_down_profiles_locations_rls.sql
--
-- SECURITY FIX (launch-blocker). Before this migration:
--   * profiles had a `{public}` SELECT policy USING(true) → ANYONE with the
--     embedded publishable key could read EVERY row WITHOUT logging in,
--     including minors' username, display_name, date_of_birth, city,
--     parent_name. (Verified live 2026-06-19.)
--   * profiles also had `{authenticated}` SELECT USING(true) → any logged-in
--     user could read all profiles cross-bracket (adult <-> minor PII).
--   * player_locations had `{authenticated}` SELECT USING(true) → any
--     logged-in user could read every user's exact GPS, including minors.
--
-- After:
--   * anon gets ZERO rows from profiles (no public policy remains).
--   * authenticated profile reads are scoped to: self, same family
--     (parent<->kid), or same competitive bracket (adult<->adult or
--     junior<->junior). Cross-bracket reads are blocked except within a
--     family — matching the CLAUDE.md hard isolation rule.
--   * player_locations SELECT is self-only. Peer-location reads already go
--     exclusively through the SECURITY DEFINER, bracket-filtered
--     nearby_players / nearest_player RPCs (no direct client table read
--     exists), which bypass RLS and keep working.
--
-- Helpers are SECURITY DEFINER (owned by a BYPASSRLS role) so the policy's
-- sub-selects against profiles/family_members don't recurse into RLS — same
-- pattern as the existing public.is_family_member() helper.

-- ── helpers ──────────────────────────────────────────────────────────────

-- Same age bracket as the caller (the CLAUDE.md hard rule: 18+ and U18 must
-- never see each other). "Minor" is determined by DATE OF BIRTH (< 18) when
-- present — the ground truth — falling back to the junior-tier proxy only
-- when DOB is absent. Keying off ntrp/DOB (not a possibly-stray tier) means
-- an adult whose row also happens to carry a default tier is still correctly
-- classified an adult and CANNOT read minors.
create or replace function public.same_bracket_as_me(target uuid)
returns boolean
language sql
security definer
set search_path = ''
stable
as $$
  with m as (
    select case
      when date_of_birth is not null
        then (date_of_birth > (current_date - interval '18 years'))
      else (tier is not null and ntrp is null
            and coalesce(is_managing_parent, false) = false)
    end as is_minor
    from public.profiles where id = auth.uid()
  ),
  t as (
    select case
      when date_of_birth is not null
        then (date_of_birth > (current_date - interval '18 years'))
      else (tier is not null and ntrp is null
            and coalesce(is_managing_parent, false) = false)
    end as is_minor
    from public.profiles where id = target
  )
  -- true iff both minors or both adults; NULL (→ blocked) if target missing
  select (select is_minor from m) = (select is_minor from t);
$$;

create or replace function public.shares_family_with_me(target uuid)
returns boolean
language sql
security definer
set search_path = ''
stable
as $$
  select exists (
    select 1
    from public.family_members fm_me
    join public.family_members fm_t on fm_t.family_id = fm_me.family_id
    where fm_me.user_id = auth.uid()
      and fm_t.user_id = target
  );
$$;

revoke execute on function public.same_bracket_as_me(uuid)   from public, anon;
revoke execute on function public.shares_family_with_me(uuid) from public, anon;
grant  execute on function public.same_bracket_as_me(uuid)   to authenticated;
grant  execute on function public.shares_family_with_me(uuid) to authenticated;

-- ── profiles: replace broad SELECT policies with a scoped one ─────────────

drop policy if exists "Profiles are viewable by everyone" on public.profiles;
drop policy if exists "profiles read"                     on public.profiles;
drop policy if exists "profiles_select_authenticated"     on public.profiles;
drop policy if exists "profiles_select_scoped"            on public.profiles;

create policy "profiles_select_scoped" on public.profiles
  for select
  to authenticated
  using (
    id = auth.uid()
    or public.shares_family_with_me(id)
    or public.same_bracket_as_me(id)
  );

-- ── player_locations: self-only SELECT ───────────────────────────────────

drop policy if exists "locations_select_authenticated" on public.player_locations;
drop policy if exists "locations_select_self"          on public.player_locations;

create policy "locations_select_self" on public.player_locations
  for select
  to authenticated
  using (user_id = auth.uid());
