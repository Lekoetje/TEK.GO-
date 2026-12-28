create policy "Platform owners can list case files for firm deletion"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'case-files'
  and private.is_platform_owner()
  and storage.allow_only_operation('storage.object.list')
);

create policy "Platform owners can delete case files during firm deletion"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'case-files'
  and private.is_platform_owner()
  and storage.allow_only_operation('storage.object.delete_many')
);
