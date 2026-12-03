-- =========================================================
-- 적자 방지 원가에 '금 1돈당 추가금' 더하기 (2026-12-03, cost-add.sql 다음에 실행)
--   실제로는 삼성금거래소 기준가에 금을 살 수 없어서, 금 함량 1돈(3.75g)당 추가금을 원가에 더함
--   원가 = 삼성 100% 기준가 × 함량 × 1.1 + 상품 1개당 추가(쓰리나인/포나인) + 금 함량(돈) × 1돈당 추가금
--   · 금 상품만 (은은 제외) · 14K·18K는 순금 함량만큼만 (예: 14K 1돈 = 순금 0.585돈)
--   · 기본 2,000원 · 관리자 > 시세 설정 > '적자 방지 원가 추가'에서 바꿀 수 있음
--   · 원가 검사(적자 방지)에만 쓰고, 콩알금 판매가는 바뀌지 않음
--   여러 번 실행해도 안전합니다.
-- =========================================================
alter table public.price_settings add column if not exists cost_add_gold_don numeric not null default 2000
  check (cost_add_gold_don >= 0 and cost_add_gold_don <= 1000000);

create or replace function public.loss_info(p public.products, out price numeric, out cost numeric)
language plpgsql stable security definer set search_path = public as $$
declare silver boolean; pure numeric; don numeric; s public.price_settings;
begin
  silver := p.kind = 'silver' or p.karat = 'SV';
  pure := p.weight_g * case when silver or p.kind in ('bar', 'zodiac') or p.karat = '24K' then 1
                            when p.karat = '18K' then 0.75 when p.karat = '14K' then 0.585 end;
  if pure is null then return; end if;
  select don_price into don from public.supplier_prices where metal = case when silver then 'silver' else 'gold' end;
  if don is null then return; end if;
  price := public.quote_price(p);           -- 우리 시세가 10분 넘게 안 들어왔으면 null → 검사 건너뜀
  if price is null then return; end if;
  select * into s from public.price_settings where id = 1;
  cost := round(don / 3.75 * pure * 1.1)
        + case when public.is_four_nine(p) then coalesce(s.cost_add_9999, 2000) else coalesce(s.cost_add_999, 1000) end
        + case when silver then 0 else round(pure / 3.75 * coalesce(s.cost_add_gold_don, 0)) end;
end $$;
revoke all on function public.loss_info(public.products) from public, anon, authenticated;

-- 결과: 새 원가로 남는 금액이 가장 적은 노출 상품 10개 (음수면 적자)
select p.name as 상품, li.price as 지금_판매가, li.cost as 새_원가, li.price - li.cost as 남는_금액,
       round((li.price - li.cost) / li.cost * 100, 2) as 원가대비_퍼센트
  from public.products p cross join lateral public.loss_info(p) li
 where p.visible and li.price is not null and li.cost is not null
 order by (li.price - li.cost) / li.cost limit 10;
