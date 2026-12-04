-- =====================================================================
-- 신동아부동산 · 부대비용 계산서 공유 (Sindonga-tools / ?tab=fee)
-- 2026-12-04
-- 설계 원칙 (contract_shares 와 같은 방식)
--  1) 테이블은 anon 에게 전혀 열지 않는다 (RLS + 권한 회수). 직접 SELECT 불가.
--  2) 손님은 '공유 ID를 아는 1건'만 RPC 로 읽고, 그때 viewed_at(열람 시각)이 찍힌다.
--  3) 관리자(영도 님)는 계약진행과 같은 PIN(bcrypt, contract_admin)으로만 목록/수정/삭제.
--     실패 8회 → 10분 잠금 카운터도 계약진행과 공유한다.
--  4) 관리자 미리보기는 p_preview = true 로 호출해 열람 시각을 남기지 않는다.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) 본 테이블
-- ---------------------------------------------------------------------
create table if not exists public.fee_shares (
  id          text primary key,
  data        jsonb not null,
  contract_id text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  viewed_at   timestamptz,
  view_count  int not null default 0,
  constraint fee_shares_id_len check (char_length(id) between 16 and 40)
);

comment on table public.fee_shares is '손님에게 보낸 부대비용 계산서 (공유ID = 추측 불가 토큰)';

alter table public.fee_shares enable row level security;
revoke all on public.fee_shares from anon, authenticated;

create index if not exists fee_shares_contract_idx on public.fee_shares (contract_id);
create index if not exists fee_shares_created_idx on public.fee_shares (created_at desc);

-- ---------------------------------------------------------------------
-- 2) 손님용: 1건 읽기 (+ 열람 시각 기록)
--    p_preview = true 이면 기록하지 않는다 (관리자 미리보기)
-- ---------------------------------------------------------------------
create or replace function public.fee_get(p_id text, p_preview boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_row public.fee_shares;
begin
  if p_id is null or char_length(p_id) < 16 or char_length(p_id) > 40 then
    return null;
  end if;
  select * into v_row from public.fee_shares where id = p_id;
  if not found then
    return null;
  end if;

  if not coalesce(p_preview, false) then
    update public.fee_shares
       set viewed_at = coalesce(viewed_at, now()),
           view_count = view_count + 1
     where id = p_id
     returning * into v_row;
  end if;

  return jsonb_build_object(
    'ok', true,
    'id', v_row.id,
    'data', v_row.data,
    'contract_id', v_row.contract_id,
    'created_at', v_row.created_at,
    'updated_at', v_row.updated_at,
    'viewed_at', v_row.viewed_at
  );
end;
$$;

revoke all on function public.fee_get(text, boolean) from public;
grant execute on function public.fee_get(text, boolean) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) 손님용: 계약진행(?c=)에 연결된 계산서 읽기 - 여러 건 (+ 열람 시각 기록)
--    2026-12-04: 한 계약에 계산서를 2건 이상 연결할 수 있게 items 배열로 반환.
--    (예: 임대+임차, 매도+매수) 첫 행은 기존 호환용으로 id/data 에도 담는다.
-- ---------------------------------------------------------------------
create or replace function public.fee_by_contract(p_cid text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_items jsonb;
begin
  if p_cid is null or char_length(p_cid) < 16 or char_length(p_cid) > 40 then
    return null;
  end if;

  -- 연결된 모든 계산서의 열람 시각 기록 (손님이 계약 화면을 연 시점)
  update public.fee_shares
     set viewed_at = coalesce(viewed_at, now()),
         view_count = view_count + 1
   where contract_id = p_cid;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', id,
           'data', data,
           'created_at', created_at,
           'updated_at', updated_at,
           'viewed_at', viewed_at
         ) order by created_at asc), '[]'::jsonb)
    into v_items
    from public.fee_shares
   where contract_id = p_cid;

  if jsonb_array_length(v_items) = 0 then
    return null;
  end if;

  return jsonb_build_object(
    'ok', true,
    'id', v_items->0->>'id',
    'data', v_items->0->'data',
    'items', v_items,
    'count', jsonb_array_length(v_items)
  );
end;
$$;

revoke all on function public.fee_by_contract(text) from public;
grant execute on function public.fee_by_contract(text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) 관리자용: 계약진행과 같은 PIN 검증 + 목록/조회/저장/연결/삭제
-- ---------------------------------------------------------------------
create or replace function public.fee_admin(
  p_pin text,
  p_action text,
  p_payload jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp   -- pgcrypto(crypt/gen_salt)는 extensions 스키마에 있음
as $$
declare
  v_hash text;
  v_try  public.contract_admin_try;
  v_id   text;
  v_data jsonb;
  v_cid  text;
  v_out  jsonb;
begin
  if p_action = 'has_pin' then
    return jsonb_build_object('ok', true,
      'has_pin', exists (select 1 from public.contract_admin where id = 1));
  end if;

  -- 잠금 확인 (계약진행과 같은 카운터)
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

  -- ---------------- 목록 ----------------
  if p_action = 'list' then
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', id,
             'customer', data->>'customer',
             'property', data->>'property',
             'dealType', data->>'dealType',
             'priceText', data->>'priceText',
             'total', (data->>'total')::bigint,
             'contract_id', contract_id,
             'viewed_at', viewed_at,
             'view_count', view_count,
             'created_at', created_at,
             'updated_at', updated_at
           ) order by created_at desc), '[]'::jsonb)
      into v_out
      from public.fee_shares;
    return jsonb_build_object('ok', true, 'rows', v_out);
  end if;

  -- ---------------- 1건 조회 ----------------
  if p_action = 'get' then
    v_id := p_payload->>'id';
    select jsonb_build_object('ok', true, 'id', id, 'data', data, 'contract_id', contract_id,
                              'viewed_at', viewed_at, 'created_at', created_at, 'updated_at', updated_at)
      into v_out
      from public.fee_shares where id = v_id;
    return coalesce(v_out, jsonb_build_object('ok', false, 'error', 'not_found'));
  end if;

  -- ---------------- 저장(신규/수정) ----------------
  if p_action = 'save' then
    v_id := p_payload->>'id';
    v_data := p_payload->'data';
    v_cid := nullif(p_payload->>'contract_id', '');
    if v_id is null or char_length(v_id) < 16 or char_length(v_id) > 40 then
      return jsonb_build_object('ok', false, 'error', 'bad_id');
    end if;
    if v_data is null or jsonb_typeof(v_data) <> 'object' then
      return jsonb_build_object('ok', false, 'error', 'bad_data');
    end if;
    if v_cid is not null and (char_length(v_cid) < 16 or char_length(v_cid) > 40) then
      v_cid := null;
    end if;

    insert into public.fee_shares (id, data, contract_id, created_at, updated_at)
    values (v_id, v_data, v_cid, now(), now())
    on conflict (id) do update
      set data = excluded.data,
          contract_id = coalesce(excluded.contract_id, public.fee_shares.contract_id),
          updated_at = now();

    return jsonb_build_object('ok', true, 'id', v_id);
  end if;

  -- ---------------- 계약진행 연결 / 해제 ----------------
  if p_action = 'link' then
    v_id := p_payload->>'id';
    v_cid := nullif(p_payload->>'contract_id', '');
    if v_id is null then
      return jsonb_build_object('ok', false, 'error', 'bad_id');
    end if;
    update public.fee_shares
       set contract_id = v_cid, updated_at = now()
     where id = v_id;
    return jsonb_build_object('ok', true);
  end if;

  -- ---------------- 삭제 ----------------
  if p_action = 'delete' then
    v_id := p_payload->>'id';
    delete from public.fee_shares where id = v_id;
    return jsonb_build_object('ok', true);
  end if;

  return jsonb_build_object('ok', false, 'error', 'unknown_action');
end;
$$;

revoke all on function public.fee_admin(text, text, jsonb) from public;
grant execute on function public.fee_admin(text, text, jsonb) to anon, authenticated;

-- PostgREST 스키마 캐시 새로고침
notify pgrst, 'reload schema';
