-- =====================================================================
-- 신동아부동산 · 임장 브리핑 손님 공유 — 만족도 · 감상평 (Sindonga-tools / ?b=)
-- 2026-12-18 (2026-12-18 23:52 KST Supabase SQL Editor 에서 적용 완료)
-- 설계 원칙 (contract_shares 재사용)
--  1) 임장 브리핑 공유 행은 기존 contract_shares 테이블에
--       id   = 'ijb_' + 영숫자 18자 (총 22자, ?b=<id> 로 열림)
--       data = { __imjangBrief:true, v:1, tourTitle, dateLabel, intro, office,
--                contractId, cards:[...], feedback:{ overall:{...}, cards:{...} } }
--     로 저장합니다. 계약 진행 목록·부대비용 연결 목록에서는 'ijb_' 접두어로 걸러냅니다.
--  2) 손님은 공유 ID를 아는 1건의 data.feedback 만 갱신할 수 있습니다.
--  3) data->>'__imjangBrief' = 'true' 인 행만 허용 — 계약 공유 행은 건드릴 수 없습니다.
--  4) 보낸 키만 갱신(병합)합니다. 다른 매물의 기존 만족도·감상평은 그대로 남습니다.
-- =====================================================================

create or replace function public.imjang_feedback(p_id text, p_feedback jsonb)
returns jsonb language plpgsql security definer
set search_path = public, pg_temp as $$
declare d jsonb; f jsonb; k text;
begin
  if p_id is null or p_feedback is null or jsonb_typeof(p_feedback) <> 'object' or char_length(p_feedback::text) > 20000 then
    return jsonb_build_object('ok', false, 'error', 'bad_input');
  end if;
  select data into d from public.contract_shares where id = p_id for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if coalesce(d->>'__imjangBrief', '') <> 'true' then return jsonb_build_object('ok', false, 'error', 'not_brief'); end if;
  f := coalesce(d->'feedback', '{}'::jsonb);
  f := jsonb_set(f, '{overall}', coalesce(p_feedback->'overall', f->'overall', '{}'::jsonb), true);
  for k in select jsonb_object_keys(coalesce(p_feedback->'cards', '{}'::jsonb)) loop
    f := jsonb_set(f, array['cards', k], p_feedback->'cards'->k, true);
  end loop;
  update public.contract_shares set data = jsonb_set(d, '{feedback}', f, true), updated_at = now() where id = p_id;
  return jsonb_build_object('ok', true, 'feedback', f, 'updated_at', now());
end;
$$;
revoke all on function public.imjang_feedback(text, jsonb) from public;
grant execute on function public.imjang_feedback(text, jsonb) to anon, authenticated;
notify pgrst, 'reload schema';
