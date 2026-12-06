-- Part of the baseline. NEVER apply to the linked (production) project: it
-- already has these. See 20261206000000_baseline_from_production.sql.
--
-- Storage buckets and policies on production as of 2026-12-05, which
-- `supabase db dump` leaves out (storage is a managed schema). Read from
-- storage.buckets and pg_policies on the live project; structure only.
-- Two buckets exist there, "Avatars" and "avatars"; the app and every
-- policy use the lowercase one.

insert into storage.buckets (id, name, public) values
  ('Avatars', 'Avatars', true),
  ('avatars', 'avatars', true)
on conflict (id) do nothing;

create policy "Anyone can view avatars" on storage.objects
  for select to public using (bucket_id = 'avatars'::text);

create policy "Avatars are public" on storage.objects
  for select to public using (bucket_id = 'avatars'::text);

create policy "Users can upload their own avatar" on storage.objects
  for insert to authenticated
  with check ((bucket_id = 'avatars'::text) and (lower((storage.foldername(name))[1]) = (auth.uid())::text));

create policy "Users can update their own avatar" on storage.objects
  for update to authenticated
  using ((bucket_id = 'avatars'::text) and (lower((storage.foldername(name))[1]) = (auth.uid())::text))
  with check ((bucket_id = 'avatars'::text) and (lower((storage.foldername(name))[1]) = (auth.uid())::text));
