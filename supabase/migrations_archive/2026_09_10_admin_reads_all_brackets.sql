-- 2026_09_10_admin_reads_all_brackets.sql
--
-- John 2026-09-10: "admin should be able to browse all ladders, including
-- yellow, green and orange ball."
--
-- profiles' SELECT policy goes through same_bracket_as_me(), which is the
-- 18+/U18 wall. An admin is now waved through it. Nothing else changes:
-- the wall stays for everyone else, and hidden profiles stay hidden from
-- non-admins (2026_09_10_profiles_hidden.sql).

create or replace function public.same_bracket_as_me(target uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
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
    end as is_minor,
    coalesce(is_hidden, false) as hidden
    from public.profiles where id = target
  )
  select public.app_is_admin()
      or ((select is_minor from m) = (select is_minor from t)
          and not (select hidden from t));
$$;
