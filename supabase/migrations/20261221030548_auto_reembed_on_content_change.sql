-- 규정 content가 바뀌면 임베딩을 비우고, Edge Function embed-data를 자동 호출해 다시 만든다.
-- 함수 URL은 Vault 비밀값 'embed_data_url'에서 읽는다 (없으면 자동 호출만 건너뜀):
--   select vault.create_secret('https://<project-ref>.supabase.co/functions/v1/embed-data', 'embed_data_url');

create extension if not exists pg_net with schema extensions;

-- 트리거 -> Edge Function 호출을 인증하는 1회용 토큰 (API로는 접근 불가, service_role만)
create table public.embed_requests (
  token uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now()
);
alter table public.embed_requests enable row level security;
revoke all on public.embed_requests from anon, authenticated;
grant select, delete on public.embed_requests to service_role;

-- 1) content가 바뀐 행은 임베딩을 비운다 (옛 내용의 임베딩이 검색에 쓰이지 않도록)
create or replace function public.clear_embedding_on_content_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or new.content is distinct from old.content then
    new.embedding := null;
  end if;
  return new;
end;
$$;

create trigger data_clear_embedding
  before insert or update of content on public.data
  for each row execute function public.clear_embedding_on_content_change();

-- 2) 임베딩이 빈 행이 생기면 embed-data를 비동기로 호출 (커밋된 뒤 전송됨)
create or replace function public.request_embedding()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  fn_url text;
  req_token uuid;
begin
  if not exists (select 1 from public.data where embedding is null and content is not null) then
    return null;
  end if;

  select decrypted_secret into fn_url from vault.decrypted_secrets where name = 'embed_data_url';
  if fn_url is null then
    return null;
  end if;

  insert into public.embed_requests default values returning token into req_token;

  perform net.http_post(
    url := fn_url,
    body := jsonb_build_object('token', req_token),
    headers := '{"Content-Type": "application/json"}'::jsonb,
    timeout_milliseconds := 30000
  );
  return null;
end;
$$;

revoke execute on function public.request_embedding() from public, anon, authenticated;
revoke execute on function public.clear_embedding_on_content_change() from public, anon, authenticated;

create trigger data_request_embedding
  after insert or update of content on public.data
  for each statement execute function public.request_embedding();
