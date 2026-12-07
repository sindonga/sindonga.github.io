-- =====================================================================
-- 신동아부동산 · 계약 진행 공유 (Sindonga-tools / ?tab=contract)
-- 2026-12-03
-- 설계 원칙
--  1) 테이블은 anon 에게 전혀 열지 않는다 (RLS + 권한 회수). 직접 SELECT 불가.
--  2) 손님은 '공유 ID를 아는 1건'만 RPC 로 읽고, 체크리스트만 토글할 수 있다.
--  3) 관리자(영도 님)는 PIN(bcrypt) 검증을 거친 단일 RPC 로만 목록/수정/삭제.
--  4) 브루트포스 방어: 연속 실패 8회 → 10분 잠금.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- 1) 본 테이블
-- ---------------------------------------------------------------------
create table if not exists public.contract_shares (
  id          text primary key,
  data        jsonb not null,
  checks      jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint contract_shares_id_len check (char_length(id) between 16 and 40)
);

comment on table public.contract_shares is '손님용 계약 진행 현황 공유 건 (공유ID = 추측 불가 토큰)';

-- 예약 ID: '__TPL:templates:v1__' · '__TPL:kakaotpl:v1__'
--   앱의 '📋 챙길 것 템플릿' 1행과 '💬 카톡 안내 문구 공용 기본값' 1행을 이 테이블의 특수 ID 로 저장합니다(앱은 contract_admin RPC 만 사용).
--   카톡 기본값 행의 data 는 { __kakao: true, v: 1, updatedAt, text } 입니다.
--   이 ID 는 ':' 를 포함해 손님 공유 주소 형식(?c= 영문·숫자·_- 16~40자)에 걸리지 않고,
--   앱 화면(목록·건수·손님 화면)에서는 '__TPL:' 로 시작하는 행을 모두 걸러 표시하지 않습니다.
--   이 테이블을 직접 조회하는 도구를 새로 만들 때도 id not like '\_\_TPL:%' 로 빼 주세요.

-- 직접 접근 차단
alter table public.contract_shares enable row level security;
revoke all on public.contract_shares from anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) 관리자 PIN 저장소 (단일 행)
-- ---------------------------------------------------------------------
create table if not exists public.contract_admin (
  id         int primary key default 1 check (id = 1),
  pin_hash   text not null,
  updated_at timestamptz not null default now()
);
alter table public.contract_admin enable row level security;
revoke all on public.contract_admin from anon, authenticated;

-- 로그인 시도 카운터 (단일 행)
create table if not exists public.contract_admin_try (
  id           int primary key default 1 check (id = 1),
  fails        int not null default 0,
  locked_until timestamptz,
  last_try     timestamptz
);
alter table public.contract_admin_try enable row level security;
revoke all on public.contract_admin_try from anon, authenticated;
insert into public.contract_admin_try (id) values (1) on conflict (id) do nothing;

-- ---------------------------------------------------------------------
-- 3) 손님용: 1건 읽기 (ID를 아는 경우에만)
-- ---------------------------------------------------------------------
create or replace function public.contract_get(p_id text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_row public.contract_shares;
begin
  if p_id is null or char_length(p_id) < 16 or char_length(p_id) > 40 then
    return null;
  end if;
  select * into v_row from public.contract_shares where id = p_id;
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'ok', true,
    'data', v_row.data,
    'checks', v_row.checks,
    'updated_at', v_row.updated_at
  );
end;
$$;

revoke all on function public.contract_get(text) from public;
grant execute on function public.contract_get(text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) 손님용: 체크리스트 항목 1개 토글
--    - data->'items' 에 실제로 있는 항목 id 만 허용
-- ---------------------------------------------------------------------
create or replace function public.contract_toggle(p_id text, p_item text, p_checked boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_data   jsonb;
  v_checks jsonb;
begin
  if p_id is null or p_item is null or char_length(p_item) > 80 then
    return jsonb_build_object('ok', false, 'error', 'bad_input');
  end if;
  if p_checked is null then p_checked := false; end if;

  select data, checks into v_data, v_checks
    from public.contract_shares where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;

  -- 존재하는 항목인지 확인 (임의 키가 쌓이지 않게)
  if not exists (
    select 1 from jsonb_array_elements(coalesce(v_data->'items', '[]'::jsonb)) it
    where it->>'id' = p_item
  ) then
    return jsonb_build_object('ok', false, 'error', 'no_item');
  end if;

  v_checks := jsonb_set(coalesce(v_checks, '{}'::jsonb), array[p_item], to_jsonb(p_checked), true);

  update public.contract_shares
     set checks = v_checks, updated_at = now()
   where id = p_id;

  return jsonb_build_object('ok', true, 'checks', v_checks, 'updated_at', now());
end;
$$;

revoke all on function public.contract_toggle(text, text, boolean) from public;
grant execute on function public.contract_toggle(text, text, boolean) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 5) 관리자용: PIN 검증 + 목록/조회/저장/삭제/PIN 변경
-- ---------------------------------------------------------------------
create or replace function public.contract_admin(
  p_pin text,
  p_action text,
  p_payload jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_hash   text;
  v_try    public.contract_admin_try;
  v_id     text;
  v_data   jsonb;
  v_rows   jsonb;
begin
  if p_action = 'has_pin' then
    return jsonb_build_object('ok', true,
      'has_pin', exists (select 1 from public.contract_admin where id = 1));
  end if;

  -- 잠금 확인
  select * into v_try from public.contract_admin_try where id = 1;
  if v_try.locked_until is not null and v_try.locked_until > now() then
    return jsonb_build_object('ok', false, 'error', 'locked',
      'until', to_char(v_try.locked_until, 'YYYY-MM-DD"T"HH24:MI:SSOF'));
  end if;

  select pin_hash into v_hash from public.contract_admin where id = 1;
  if v_hash is null then
    return jsonb_build_object('ok', false, 'error', 'no_pin');
  end if;

  if p_pin is null or crypt(p_pin, v_hash) <> v_hash then
    update public.contract_admin_try
       set fails = case when fails + 1 >= 8 then 0 else fails + 1 end,
           locked_until = case when fails + 1 >= 8 then now() + interval '10 minutes' else locked_until end,
           last_try = now()
     where id = 1;
    return jsonb_build_object('ok', false, 'error', 'bad_pin');
  end if;

  update public.contract_admin_try
     set fails = 0, locked_until = null, last_try = now()
   where id = 1;

  -- ---------------- PIN 변경 ----------------
  if p_action = 'set_pin' then
    if p_payload->>'newPin' is null or char_length(p_payload->>'newPin') < 6 then
      return jsonb_build_object('ok', false, 'error', 'weak_pin');
    end if;
    update public.contract_admin
       set pin_hash = crypt(p_payload->>'newPin', gen_salt('bf', 10)), updated_at = now()
     where id = 1;
    return jsonb_build_object('ok', true);
  end if;

  -- ---------------- 목록 ----------------
  if p_action = 'list' then
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', id,
             'name', data->>'name',
             'property', data->>'property',
             'dealType', data->>'dealType',
             'priceText', data->>'priceText',
             'stages', data->'stages',
             'itemCount', jsonb_array_length(coalesce(data->'items', '[]'::jsonb)),
             'checkedCount', (select count(*) from jsonb_each(coalesce(checks, '{}'::jsonb)) kv
                               where kv.value = 'true'::jsonb),
             'checks', checks,
             'updated_at', updated_at,
             'created_at', created_at
           ) order by updated_at desc), '[]'::jsonb)
      into v_rows
      from public.contract_shares;
    return jsonb_build_object('ok', true, 'rows', v_rows);
  end if;

  -- ---------------- 1건 조회 ----------------
  if p_action = 'get' then
    v_id := p_payload->>'id';
    select jsonb_build_object('ok', true, 'data', data, 'checks', checks,
                              'updated_at', updated_at, 'created_at', created_at)
      into v_rows
      from public.contract_shares where id = v_id;
    return coalesce(v_rows, jsonb_build_object('ok', false, 'error', 'not_found'));
  end if;

  -- ---------------- 저장(신규/수정) ----------------
  if p_action = 'save' then
    v_id := p_payload->>'id';
    v_data := p_payload->'data';
    if v_id is null or char_length(v_id) < 16 or char_length(v_id) > 40 then
      return jsonb_build_object('ok', false, 'error', 'bad_id');
    end if;
    if v_data is null or jsonb_typeof(v_data) <> 'object' then
      return jsonb_build_object('ok', false, 'error', 'bad_data');
    end if;

    insert into public.contract_shares (id, data, checks, created_at, updated_at)
    values (v_id, v_data, '{}'::jsonb, now(), now())
    on conflict (id) do update
      set data = excluded.data, updated_at = now();

    return jsonb_build_object('ok', true, 'id', v_id);
  end if;

  -- ---------------- 삭제 ----------------
  if p_action = 'delete' then
    v_id := p_payload->>'id';
    delete from public.contract_shares where id = v_id;
    return jsonb_build_object('ok', true);
  end if;

  return jsonb_build_object('ok', false, 'error', 'unknown_action');
end;
$$;

revoke all on function public.contract_admin(text, text, jsonb) from public;
grant execute on function public.contract_admin(text, text, jsonb) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 6) 초기 관리자 PIN (bcrypt) — 최초 1회만
--    비밀번호는 여기 적지 않고 실행 시점에 바꿔 넣습니다.
-- ---------------------------------------------------------------------
-- insert into public.contract_admin (id, pin_hash)
-- values (1, crypt('__PIN__', gen_salt('bf', 10)))
-- on conflict (id) do update set pin_hash = excluded.pin_hash, updated_at = now();
