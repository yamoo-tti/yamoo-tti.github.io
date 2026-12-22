-- 2026-12-22 시세 사이트 비교(골드나라·한국금거래소) 후 큰 골드바·은 1kg 웃돈 낮춤
--   10g 이상 골드바가 다른 판매처보다 1.5~4% 비싸서 0.5~1%p씩 내림 (100g 기준 원가 대비 이익 약 6.3% → 5.8%)
--   은 그래뉼 1kg은 다른 곳보다 약 3% 비싸서 -3% (은 기본 웃돈 ag_buy_pct 16% 에서 빼는 것)
update public.products p
   set premium_pct = v.pct
  from (values
    (10.0,   3.0),   -- 10g   4.0 → 3.0
    (11.25,  3.5),   -- 세돈  4.0 → 3.5
    (18.75,  3.0),   -- 18.75g 3.5 → 3.0
    (37.5,   2.5),   -- 37.5g 3.0 → 2.5
    (100.0,  1.5)    -- 100g  2.0 → 1.5
  ) as v(w, pct)
 where p.kind = 'bar' and abs(p.weight_g - v.w) < 0.001;

update public.products set premium_pct = -3.0
 where kind = 'silver' and abs(weight_g - 1000) < 0.001;

select name as "상품", weight_g as "중량(g)", premium_pct as "웃돈 %", public.quote_price(p) as "판매가"
  from public.products p where kind in ('bar', 'silver') and visible order by kind, weight_g;
