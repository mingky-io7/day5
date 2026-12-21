-- 시드 데이터: 테스트 사용자 3명 + 회사 규정 9개
-- 분류 3개(보안규정/인사규정/행정규정)는 마이그레이션
-- 20261221011112_create_category_table_and_link_data.sql 에서 이미 만들어진다.
--
-- 여러 번 실행해도 중복으로 들어가지 않는다.
-- 임베딩(data.embedding)은 넣지 않는다. Vault에 'embed_data_url'이 등록돼 있으면 트리거가
-- embed-data를 자동 호출해 채우고, 없으면 시드 후 embed-data를 직접 호출하면 된다.

-- 1) 테스트 사용자 (비밀번호: Test1234!)
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, recovery_token, email_change_token_new, email_change
)
select '00000000-0000-0000-0000-000000000000', u.id, 'authenticated', 'authenticated',
       u.email, extensions.crypt('Test1234!', extensions.gen_salt('bf')), now(),
       '{"provider":"email","providers":["email"]}'::jsonb,
       jsonb_build_object('name', u.name, 'email_verified', true),
       now(), now(), '', '', '', ''
from (values
  ('11111111-1111-1111-1111-111111111111'::uuid, 'security@example.com', '보안담당자'),
  ('22222222-2222-2222-2222-222222222222'::uuid, 'hr@example.com',       '인사담당자'),
  ('33333333-3333-3333-3333-333333333333'::uuid, 'admin@example.com',    '행정담당자')
) as u(id, email, name)
where not exists (select 1 from auth.users a where a.email = u.email);

insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
select gen_random_uuid(), a.id, a.id::text,
       jsonb_build_object('sub', a.id::text, 'email', a.email, 'email_verified', true),
       'email', now(), now(), now()
from auth.users a
where a.email in ('security@example.com', 'hr@example.com', 'admin@example.com')
  and not exists (select 1 from auth.identities i where i.user_id = a.id and i.provider = 'email');

-- 2) 회사 규정 9개 (분류명·담당자 이메일로 연결)
insert into public.data (category, category_id, title, content, user_id)
select r.category, c.id, r.title, r.content, a.id
from (values
  ('인사규정', '근무시간 규정',
   '정규 근무시간은 오전 9시부터 오후 6시까지이며, 점심시간은 12시부터 1시까지 1시간으로 한다. 유연근무제 적용 시 부서장의 승인을 받아야 한다.',
   'hr@example.com'),
  ('인사규정', '연차휴가 규정',
   '1년 이상 근속한 직원에게는 연 15일의 유급휴가를 부여하며, 3년 이상 근속 시 2년마다 1일씩 가산한다. 휴가 사용 3일 전까지 신청해야 한다.',
   'hr@example.com'),
  ('인사규정', '인사평가 규정',
   '인사평가는 매년 상·하반기 2회 실시하며, 업무성과(70%)와 역량평가(30%)를 기준으로 한다. 평가 결과는 승진 및 보상에 반영한다.',
   'hr@example.com'),
  ('보안규정', '비밀번호 관리 규정',
   '업무용 계정의 비밀번호는 영문 대소문자, 숫자, 특수문자를 조합하여 10자 이상으로 설정하고, 90일마다 변경해야 한다. 타인과 비밀번호를 공유해서는 안 된다.',
   'security@example.com'),
  ('보안규정', '정보자산 반출 규정',
   '회사의 문서, 저장매체, 노트북 등 정보자산을 외부로 반출할 경우 정보보안 담당자의 사전 승인을 받아야 하며, 반출 내역을 기록·관리한다.',
   'security@example.com'),
  ('보안규정', '출입통제 규정',
   '모든 임직원은 사원증을 패용하고 출입해야 하며, 외부 방문객은 안내데스크에서 방문증을 발급받고 담당 직원과 동행해야 한다.',
   'security@example.com'),
  ('행정규정', '문서관리 규정',
   '모든 공식 문서는 전자결재 시스템을 통해 작성·결재하며, 문서번호를 부여하여 보존기간에 따라 관리한다. 보존기간이 지난 문서는 절차에 따라 폐기한다.',
   'admin@example.com'),
  ('행정규정', '출장 규정',
   '출장은 출발 3일 전까지 출장신청서를 제출하여 승인을 받아야 하며, 복귀 후 5일 이내에 출장보고서와 경비 정산서를 제출해야 한다.',
   'admin@example.com'),
  ('행정규정', '비품관리 규정',
   '회사 비품은 총무팀에서 일괄 구매·관리하며, 부서별 비품 신청은 매월 첫째 주에 접수한다. 비품 파손 또는 분실 시 즉시 총무팀에 보고해야 한다.',
   'admin@example.com')
) as r(category, title, content, email)
join public.category c on c.title = r.category
left join auth.users a on a.email = r.email
where not exists (select 1 from public.data d where d.title = r.title);
