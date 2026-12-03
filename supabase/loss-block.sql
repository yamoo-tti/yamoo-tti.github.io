-- =========================================================
-- 적자 자동 품절 + 금값 급등 차단 완화 (2026-12-03, cost-add-don.sql 다음에 실행)
--   · 판매가가 원가(loss_info: 삼성 기준가 × 함량 × 1.1 + 추가금)보다 싸진 상품은 홈페이지에서 '품절'로 보이고 주문도 막힘
--   · 콩알금 특가: 특가 할인을 빼면 원가보다 싸지는 중량은 특가만 꺼짐 (일반가 주문은 됨)
--   · 쿠폰·포인트 할인은 계산에 넣지 않음 (마케팅 비용)
--   · 시세가 다시 오르거나 내려서 적자가 풀리면 1분 안에 자동으로 다시 열림 · 관리자 주문은 예외
--   · 금값 급등 자동 품절 기준: 1시간 안 1.5% → 3% (관리자 > 시세 설정에서 바꿀 수 있음)
--   여러 번 실행해도 안전합니다.
-- =========================================================

-- 지금 막아야 할 상품 (원가·판매가 숫자는 내보내지 않고 상품 id만)
create or replace function public.loss_blocked() returns jsonb
language sql stable security definer set search_path = public as $$
  with s as (select coalesce(bean_deal_amt, 0) as amt from public.price_settings where id = 1),
  x as (
    select p.id, p.opt_group, li.price, li.cost
      from public.products p cross join lateral public.loss_info(p) li
     where p.visible and li.price is not null and li.cost is not null)
  select jsonb_build_object(
    'ids',    coalesce((select jsonb_agg(x.id) from x where x.price < x.cost), '[]'::jsonb),
    'nodeal', coalesce((select jsonb_agg(x.id) from x, s where x.opt_group = '순금 콩알금' and x.price >= x.cost
                                                       and x.price - s.amt < x.cost), '[]'::jsonb));
$$;
revoke all on function public.loss_blocked() from public;
grant execute on function public.loss_blocked() to anon, authenticated;

-- 주문이 들어올 때 서버에서도 확인
create or replace function public.guard_order_loss()
returns trigger language plpgsql security definer set search_path = public as $$
declare ids uuid[]; nm text; r record; amt numeric;
begin
  if public.is_admin() then return new; end if;
  ids := array_remove(array[new.product_id], null)
      || coalesce((select array_agg((x ->> 'product_id')::uuid) from jsonb_array_elements(coalesce(new.items, '[]'::jsonb)) x
                    where x ? 'product_id'), '{}');
  select p.name into nm from public.products p cross join lateral public.loss_info(p) li
   where p.id = any(ids) and li.price < li.cost limit 1;
  if nm is not null then
    raise exception '품절된 상품이 있어요: %', nm;
  end if;
  if coalesce(new.deal_qty, 0) > 0 and new.product_id is not null then
    select coalesce(bean_deal_amt, 0) into amt from public.price_settings where id = 1;
    select li.price, li.cost into r from public.products p cross join lateral public.loss_info(p) li where p.id = new.product_id;
    if r.price is not null and r.cost is not null and r.price - amt < r.cost then
      raise exception '지금 이 중량은 특가를 적용할 수 없어요. 일반가로 주문해 주세요';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.guard_order_loss() from public, anon, authenticated;
drop trigger if exists orders_loss on public.orders;
create trigger orders_loss before insert on public.orders for each row execute function public.guard_order_loss();

-- 금값 급등 자동 품절 기준 완화: 1.5% → 3%
update public.shop_info set surge_pct = 3 where id = 1;

select '완료' as result,
       (select surge_pct from public.shop_info where id = 1) as 급등_기준_퍼센트,
       public.loss_blocked() as 지금_막힌_상품;
