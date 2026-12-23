-- Profile photos: stop listing the bucket.
--
-- The bucket is public, so a photo loads by its address without any policy.
-- The two SELECT policies only let a caller list every file name in it, which
-- nothing in the app does. Uploading over your own photo needs to read your
-- own folder, so that stays.

begin;

drop policy if exists "Anyone can view avatars" on storage.objects;
drop policy if exists "Avatars are public" on storage.objects;
drop policy if exists "Users can read their own avatar" on storage.objects;
create policy "Users can read their own avatar" on storage.objects
  for select to authenticated
  using ((bucket_id = 'avatars'::text) and (lower((storage.foldername(name))[1]) = (auth.uid())::text));

commit;
