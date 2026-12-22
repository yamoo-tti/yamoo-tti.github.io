-- 2026-12-22 무게가 늘수록 1g당 가격이 내려가게 (작은 상품이 1g당 더 싸던 것 바로잡음)
--   골드바 두돈(웃돈 4.5%)이 1돈(공임 20,000원 고정)보다 1g당 약 2,400원 비쌌음
--   → 1돈 공임 20,000 → 25,000원, 두돈 웃돈 4.5 → 3.5%
--   콩알금 2돈(이익률 2.7%)이 5돈·10돈(2.9%)보다 1g당 쌌음 → 2.8% (1돈 2.7%와 5돈 2.9% 사이)
update public.products set labor = 25000 where kind = 'bar' and abs(weight_g - 3.75) < 0.001;
update public.products set premium_pct = 3.5 where kind = 'bar' and abs(weight_g - 7.5) < 0.001;
update public.products set margin_pct = 2.8 where opt_group = '순금 콩알금' and abs(weight_g - 7.5) < 0.001;

select name as "상품", weight_g as "중량(g)", labor as "공임", premium_pct as "웃돈 %", margin_pct as "이익률 %",
       public.quote_price(p) as "판매가", round(public.quote_price(p) / weight_g) as "1g당"
  from public.products p where visible and (kind = 'bar' or opt_group = '순금 콩알금') order by kind, weight_g;
