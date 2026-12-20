-- 2026-12-20 콩알금 주말 판매 시작: 토·일도 평일과 똑같이 오전 9시~오후 6시(한국 시간) 주문 가능
--   · 공휴일·매장 휴무일(shop_holidays)은 그대로 하루 종일 품절
--   · 주말 주문은 토요일 오전에 멈춘 삼성 시세로 받고 월요일에 매입 → 월요일 시세 변동 위험은 감수 (사용자 결정)
--   · 사이트 화면 규칙은 common.js beanOpen 과 같음
create or replace function public.bean_open() returns boolean
language sql stable security definer set search_path = public as $$
  select extract(hour from (now() at time zone 'Asia/Seoul')) >= 9
     and extract(hour from (now() at time zone 'Asia/Seoul')) < 18
     and not exists (select 1 from public.shop_holidays where day = (now() at time zone 'Asia/Seoul')::date)
$$;

select public.bean_open() as 지금_콩알금_주문_가능;
