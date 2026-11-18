-- Security audit 2026-11-18: avatar overwrite.
-- Live storage.objects had two legacy permissive policies ("Users can upload
-- avatars" INSERT, "Users can update avatars" UPDATE) that only checked the
-- bucket, so any signed-in user could replace anyone's avatar. The owner-bound
-- policies compared the folder to auth.uid()::text (lowercase) while the app
-- writes UUID.uuidString (UPPERCASE), so the app only worked through the
-- loose ones. Replace all four write policies with case-insensitive
-- owner-bound versions; public read is unchanged.

begin;

drop policy if exists "Users can upload avatars" on storage.objects;
drop policy if exists "Users can update avatars" on storage.objects;
drop policy if exists "Users can upload their own avatar" on storage.objects;
drop policy if exists "Users can update their own avatar" on storage.objects;

create policy "Users can upload their own avatar" on storage.objects
    for insert to authenticated
    with check (bucket_id = 'avatars'
                and lower((storage.foldername(name))[1]) = auth.uid()::text);

create policy "Users can update their own avatar" on storage.objects
    for update to authenticated
    using (bucket_id = 'avatars'
           and lower((storage.foldername(name))[1]) = auth.uid()::text)
    with check (bucket_id = 'avatars'
                and lower((storage.foldername(name))[1]) = auth.uid()::text);

commit;
