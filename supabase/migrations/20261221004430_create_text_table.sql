create table public.text (
  id bigint generated always as identity primary key,
  title text not null,
  content text,
  created_at timestamptz not null default now()
);
alter table public.text enable row level security;
create policy "Allow public read" on public.text for select using (true);
