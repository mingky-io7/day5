drop policy "Allow public read" on public.data;

create policy "Owners can read own data" on public.data
  for select to authenticated
  using ((select auth.uid()) = user_id);

create policy "Owners can update own data" on public.data
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
