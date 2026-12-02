-- =========================================================
-- 콩알금 오픈 이벤트 특가 끝나는 날 (bean-deal.sql 다음에 실행)
--   · price_settings.bean_deal_until 날짜까지(한국 시간, 그날 포함)만 특가가 열림
--   · 그 다음 날부터 홈페이지에서 특가 안내가 자동으로 사라지고 '특가로 구매' 주문도 막힘
--   · 일반가(+추가 금액)는 그대로 유지 · 관리자 > 시세 설정 > '콩알금 한정 특가'에서 날짜 변경 (비우면 끝나는 날 없음)
--   여러 번 실행해도 안전합니다.
-- =========================================================
alter table public.price_settings add column if not exists bean_deal_until date;
update public.price_settings set bean_deal_until = date '2026-12-31' where id = 1;

-- 지금 특가가 열려 있는지 (한국 날짜 기준)
create or replace function public.bean_deal_open() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select s.bean_deal_qty > 0 and s.bean_add > 0
                      and (s.bean_deal_until is null or (now() at time zone 'Asia/Seoul')::date <= s.bean_deal_until)
                     from public.price_settings s where s.id = 1), false);
$$;
revoke all on function public.bean_deal_open() from public;
grant execute on function public.bean_deal_open() to anon, authenticated;

create or replace function public.bean_deal_status() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'on', public.bean_deal_open(),
    'until', s.bean_deal_until,
    'qty', s.bean_deal_qty, 'per', s.bean_deal_per, 'add', s.bean_add, 'strike', s.bean_deal_strike,
    'sold', least(public.bean_deal_sold(), s.bean_deal_qty),
    'left', greatest(s.bean_deal_qty - public.bean_deal_sold(), 0))
  from public.price_settings s where s.id = 1;
$$;
revoke all on function public.bean_deal_status() from public;
grant execute on function public.bean_deal_status() to anon, authenticated;

-- 끝난 뒤에 특가 주문이 들어오면 막음
create or replace function public.orders_deal_until() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(new.deal_qty, 0) > 0 and not public.bean_deal_open() then
    raise exception '오픈 이벤트 특가가 끝났어요. 일반가로 주문해 주세요';
  end if;
  return new;
end $$;
revoke all on function public.orders_deal_until() from public, anon, authenticated;
drop trigger if exists orders_deal_until on public.orders;
create trigger orders_deal_until before insert on public.orders
  for each row execute function public.orders_deal_until();

select '특가 끝나는 날 설정 완료' as result,
       (select bean_deal_until from public.price_settings where id = 1) as 끝나는_날,
       public.bean_deal_status() ->> 'on' as 지금_특가;
