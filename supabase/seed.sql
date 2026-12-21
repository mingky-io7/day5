-- 시드 데이터: 테스트 사용자 3명 + 회사 규정 9개 + 자기소개 예시 11개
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

-- 3) 자기소개 예시 내용 (가상의 인물 "홍길동") — 실제 내용으로 바꿔서 사용
insert into public.profile (section, title, content, sort_order)
select v.section, v.title, v.content, v.sort_order
from (values
  ('소개', '홍길동', '안녕하세요, 사람에게 도움이 되는 서비스를 만들고 싶은 웹 개발자 지망생 홍길동입니다. 아이디어를 빠르게 만들어 보고 사용자 반응을 보며 개선하는 것을 좋아합니다.', 1),
  ('학력', '예시대학교 컴퓨터공학과', '홍길동은 예시대학교 컴퓨터공학과 3학년에 재학 중입니다. 자료구조, 데이터베이스, 웹 프로그래밍 수업을 들었고 데이터베이스 과목에서 A+를 받았습니다.', 10),
  ('기술', '프론트엔드', '프론트엔드는 HTML, CSS, JavaScript를 주로 사용하고, React로 컴포넌트 기반 화면을 만들 수 있습니다. 반응형 레이아웃과 접근성을 신경 써서 만듭니다.', 20),
  ('기술', '백엔드 · 데이터베이스', '백엔드는 Supabase(PostgreSQL)를 주로 사용합니다. 테이블 설계, RLS 권한 정책, Edge Function 작성, pgvector를 이용한 벡터 검색 경험이 있습니다. Python으로 간단한 데이터 처리 스크립트도 작성합니다.', 21),
  ('기술', 'AI · 도구', 'Gemini API로 임베딩과 RAG 챗봇을 만들어 봤습니다. Git과 GitHub로 버전 관리를 하고, Vercel로 배포합니다. AI 코딩 도구를 활용해 개발 속도를 높이는 방법에 관심이 많습니다.', 22),
  ('프로젝트', '회사규정 관리 & 챗봇', '홍길동이 만든 회사규정 관리 웹사이트입니다. 담당자가 로그인하면 자기 담당 규정만 보고 수정할 수 있고, 회사규정 챗봇에게 질문하면 등록된 규정을 근거로 답변합니다. Supabase, pgvector, Gemini, Vercel을 사용했습니다. 주소는 https://day5-s73o.vercel.app 입니다.', 30),
  ('프로젝트', '날씨 알림 앱 (예시)', '아침마다 출근 시간대 날씨와 우산 필요 여부를 알려 주는 웹 앱입니다. 공공 날씨 API를 사용했고, 친구 20명이 한 달 동안 사용해 보며 피드백을 주었습니다.', 31),
  ('활동', '교내 해커톤 · 코딩 동아리', '2025년 교내 해커톤에서 팀장으로 참가해 장려상을 받았습니다. 웹 개발 동아리에서 1년 동안 활동하며 신입 부원에게 HTML과 CSS 스터디를 진행했습니다.', 40),
  ('관심사', '관심 분야와 목표', '홍길동의 관심 분야는 AI를 활용한 웹 서비스입니다. 목표는 사용자가 실제로 매일 쓰는 서비스를 직접 기획하고 개발해서 운영해 보는 것이며, 졸업 전까지 개인 서비스 하나를 출시하는 것이 목표입니다.', 50),
  ('취미', '취미와 성격', '취미는 주말 아침 러닝과 필름 카메라로 사진 찍기, 동네 카페 탐방입니다. MBTI는 ENFP이고, 새로운 것을 배우는 것을 좋아하며 팀에서 분위기를 밝게 만드는 편이라는 이야기를 자주 듣습니다.', 60),
  ('연락처', '연락처', '홍길동의 이메일은 hong@example.com 이고, GitHub 주소는 https://github.com/example 입니다. 협업이나 프로젝트 제안은 이메일로 연락 주세요.', 70)
) as v(section, title, content, sort_order)
where not exists (select 1 from public.profile p where p.section = v.section and p.title = v.title);
