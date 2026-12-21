create table public.category (
  id bigint generated always as identity primary key,
  title text not null unique,
  created_at timestamptz not null default now()
);
alter table public.category enable row level security;
create policy "Allow public read" on public.category for select using (true);

insert into public.category (title) values ('보안규정'), ('인사규정'), ('행정규정');

alter table public.data add column category_id bigint references public.category(id);
update public.data d set category_id = c.id from public.category c where c.title = d.category;
alter table public.data alter column category_id set not null;
create index data_category_id_idx on public.data(category_id);
