create table public.data (
  id bigint generated always as identity primary key,
  category text not null,
  title text not null,
  content text,
  created_at timestamptz not null default now()
);
alter table public.data enable row level security;
create policy "Allow public read" on public.data for select using (true);
