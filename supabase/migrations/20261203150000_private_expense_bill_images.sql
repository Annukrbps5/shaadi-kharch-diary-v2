insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('vivah-expense-bills', 'vivah-expense-bills', false, 10485760, array['image/jpeg','image/png','image/webp']);

create policy "Diary owners upload bill images" on storage.objects
for insert to authenticated with check (
  bucket_id = 'vivah-expense-bills'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);
create policy "Diary owners read bill images" on storage.objects
for select to authenticated using (
  bucket_id = 'vivah-expense-bills'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);
create policy "Diary owners delete bill images" on storage.objects
for delete to authenticated using (
  bucket_id = 'vivah-expense-bills'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);
