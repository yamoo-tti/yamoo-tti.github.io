-- 콩알금 이익률 조정 (2026-11-30 사장님 결정)
--   작은 상품은 더 받고, 큰 상품은 싸게. 반떼 11/26 10시 공구가보다 조금씩 낮게 맞춤.
--   0.1g 33→38 · 0.5g 11→12.5 · 1g 7→7.4 · 반돈 4.5→4.6 · 1돈·2돈 3→2.7 · 5돈·10돈 3→2.9
update public.products p
   set margin_pct = t.m, updated_at = now()
  from (values
    ('순금 콩알금 0.1g', 38::numeric),
    ('순금 콩알금 0.5g', 12.5),
    ('순금 콩알금 1g',    7.4),
    ('순금 콩알금 반돈',  4.6),
    ('순금 콩알금 1돈',   2.7),
    ('순금 콩알금 2돈',   2.7),
    ('순금 콩알금 5돈',   2.9),
    ('순금 콩알금 10돈',  2.9)
  ) as t(name, m)
 where p.name = t.name and p.opt_group = '순금 콩알금';


-- 삼성 시세가 끊겼을 때 쓰는 예전 식(시세 대비 %)도 지금 새 가격에 맞춰 둠
do $$
declare s public.price_settings; au numeric; buy_g numeric; r public.products; target numeric;
begin
  select * into s from public.price_settings where id = 1;
  select krw_per_oz into au from public.live_prices where symbol = 'XAU' and fetched_at > now() - interval '10 minutes';
  if au is null then return; end if;
  buy_g := round(au / 31.1034768 * 3.75 * (1 + s.gold_buy_pct / 100) * 1.1 / 100) * 100 / 3.75;
  for r in select * from public.products where opt_group = '순금 콩알금' and margin_pct is not null loop
    target := public.quote_price(r);
    if target is not null then
      update public.products set premium_pct = round((target / (buy_g * r.weight_g) - 1) * 100, 4) where id = r.id;
    end if;
  end loop;
end $$;

select name as 상품, margin_pct as 이익률, public.quote_price(p) as 지금_판매가, li.cost as 원가
  from public.products p cross join lateral public.loss_info(p) li
 where opt_group = '순금 콩알금' order by weight_g;
