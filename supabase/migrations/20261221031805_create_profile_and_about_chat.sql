-- 자기소개 사이트: 소개 항목 + 공개 챗봇

-- 1) 소개 항목 (누구나 읽기 가능, embedding 컬럼은 API에 노출하지 않음)
create table public.profile (
  id bigint generated always as identity primary key,
  section text not null,
  title text not null,
  content text not null,
  sort_order int not null default 0,
  embedding extensions.vector(768),
  created_at timestamptz not null default now()
);
alter table public.profile enable row level security;
create policy "Anyone can read profile" on public.profile
  for select to anon, authenticated using (true);
grant select (id, section, title, content, sort_order) on public.profile to anon, authenticated;
grant select, insert, update, delete on public.profile to service_role;
create index profile_embedding_idx on public.profile using hnsw (embedding extensions.vector_cosine_ops);

-- 2) content가 바뀌면 임베딩 비우기 + embed-data 자동 호출 (data 테이블과 같은 방식)
create trigger profile_clear_embedding
  before insert or update of content on public.profile
  for each row execute function public.clear_embedding_on_content_change();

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
  if not exists (select 1 from public.data where embedding is null and content is not null)
     and not exists (select 1 from public.profile where embedding is null) then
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

create trigger profile_request_embedding
  after insert or update of content on public.profile
  for each statement execute function public.request_embedding();

-- 3) 소개 항목 검색 (Edge Function about-chat 전용)
create or replace function public.match_profile(query_embedding extensions.vector(768), match_count int default 5)
returns table (id bigint, section text, title text, content text, similarity float)
language sql stable
set search_path = ''
as $$
  select p.id, p.section, p.title, p.content,
         1 - (p.embedding operator(extensions.<=>) query_embedding) as similarity
  from public.profile p
  where p.embedding is not null
  order by p.embedding operator(extensions.<=>) query_embedding
  limit match_count;
$$;
revoke execute on function public.match_profile(extensions.vector, int) from public, anon, authenticated;
grant execute on function public.match_profile(extensions.vector, int) to service_role;

-- 4) 공개 챗봇 호출 기록 (횟수 제한용, IP는 해시로만 저장)
create table public.about_chat_log (
  id uuid primary key default gen_random_uuid(),
  ip_hash text not null,
  created_at timestamptz not null default now()
);
create index about_chat_log_ip_idx on public.about_chat_log (ip_hash, created_at);
create index about_chat_log_created_idx on public.about_chat_log (created_at);
alter table public.about_chat_log enable row level security;
revoke all on public.about_chat_log from anon, authenticated;
grant select, insert, delete on public.about_chat_log to service_role;
