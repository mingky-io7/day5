alter table public.data add column user_id uuid references auth.users(id) on delete set null;
create index data_user_id_idx on public.data(user_id);

update public.data d set user_id = u.id
from public.category c, auth.users u
where c.id = d.category_id
  and u.email = case c.title
    when '보안규정' then 'security@example.com'
    when '인사규정' then 'hr@example.com'
    when '행정규정' then 'admin@example.com'
  end;
