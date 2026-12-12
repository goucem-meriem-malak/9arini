-- Run once in the Supabase SQL editor. Creates the private bucket for class documents.
-- No access policies are added on purpose: only the Edge Function (service role)
-- can read or write files, after it checks the Firebase user and class membership.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'class-files', 'class-files', false, 10485760,
  array[
    'application/pdf', 'image/png', 'image/jpeg', 'text/plain',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
  ]
)
on conflict (id) do nothing;
