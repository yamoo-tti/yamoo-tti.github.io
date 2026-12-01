-- =========================================================
-- 2026-12-01 주문마다 '어디서 들어온 손님인지'(유입 경로) 기록
--   · 홈페이지가 손님이 마지막으로 들어온 경로(7일 안 · 인스타·네이버·카톡 등)를 기억해 두었다가
--     주문 직후 이 함수로 주문에 적어 둠 (실패해도 주문은 그대로)
--   · 관리자 > 판매 분석 > '유입 경로별 주문'에서 경로별 주문 수·매출을 봄
-- 여러 번 실행해도 안전합니다.
-- =========================================================

alter table public.orders add column if not exists source text;

create or replace function public.record_order_source(p_code text, p_phone text, p_source text)
returns boolean language plpgsql security definer set search_path = public as $$
declare src text := lower(coalesce(p_source, ''));
begin
  if src not in ('naver', 'google', 'daum', 'kakao', 'threads', 'instagram', 'facebook', 'youtube', 'email', 'direct', 'other') then src := 'other'; end if;
  update public.orders set source = src
   where code = upper(trim(p_code)) and phone = public.clean_phone(p_phone)
     and created_at > now() - interval '30 minutes' and source is null;
  return found;
end $$;
revoke all on function public.record_order_source(text, text, text) from public;
grant execute on function public.record_order_source(text, text, text) to anon, authenticated;

select '주문 유입 경로 기록 설정 완료' as result;
