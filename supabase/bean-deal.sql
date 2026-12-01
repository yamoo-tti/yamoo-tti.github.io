-- =========================================================
-- 2026-12-01 콩알금 하루 한정 특가 (사장님 결정)
--   · 콩알금 일반가 = 원가 기준 가격 + bean_add(5,000원)
--   · 하루 bean_deal_qty(3)개까지는 '특가로 구매'하면 bean_add 만큼 할인 (= 예전 가격)
--     - 콩알금 전체(0.1g~10돈) 합쳐서 하루 3개 · 1인(휴대폰 번호·회원) 하루 bean_deal_per(1)개
--     - 입금 대기 + 입금 완료 주문만 셈 → 30분 미입금 자동 취소·관리자 취소되면 수량이 다시 풀림
--     - '하루' = 한국 시간 0시 기준 (콩알금은 평일 9~18시에만 팔아서 사실상 매일 9시 오픈)
--     - 특가는 '바로 구매'로만 (장바구니는 일반가) · 쿠폰과 함께 쓸 수 없음 (적자 방지)
--   · 주문서·문자·메일·주문내역에 '오늘 한정 특가 할인' 줄로 남음
--   · 관리자 > 시세 설정 > '콩알금 한정 특가'에서 금액·수량을 바꿀 수 있음 (수량 0 = 특가 끔)
-- coupons-points.sql, bean-margin.sql 다음에 실행 · 여러 번 실행해도 안전합니다.
-- =========================================================

-- 1) 설정 (price_settings 는 홈페이지가 읽는 공개 설정)
alter table public.price_settings add column if not exists bean_add         int not null default 0 check (bean_add >= 0 and bean_add <= 100000);
alter table public.price_settings add column if not exists bean_deal_qty    int not null default 0 check (bean_deal_qty >= 0 and bean_deal_qty <= 100);
alter table public.price_settings add column if not exists bean_deal_per    int not null default 1 check (bean_deal_per between 1 and 10);
alter table public.price_settings add column if not exists bean_deal_strike boolean not null default true;
update public.price_settings set bean_add = 5000, bean_deal_qty = 3, bean_deal_per = 1, bean_deal_strike = true where id = 1;

-- 주문마다 특가로 판 개수
alter table public.orders add column if not exists deal_qty int not null default 0;
create index if not exists orders_deal_idx on public.orders (created_at) where deal_qty > 0;

-- 2) 판매가: 콩알금에 일반가 추가 금액(bean_add)을 더함 (bean-margin.sql 식 + bean_add)
create or replace function public.quote_price(p public.products)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare
  s public.price_settings;
  au numeric; ag numeric; don numeric; buy numeric; sell numeric; f numeric;
  sup numeric; pure numeric; cost numeric; silver boolean; ba numeric;
  w numeric := p.weight_g;
  k numeric := 1 + coalesce(p.premium_pct, 0) / 100;
  l numeric := coalesce(p.labor, 0);
begin
  select * into s from public.price_settings where id = 1;
  ba := case when p.opt_group = '순금 콩알금' then coalesce(s.bean_add, 0) else 0 end;

  -- 원가 기준 이익률 상품 (콩알금)
  if p.margin_pct is not null and p.margin_pct >= 0 and p.margin_pct < 90 then
    silver := p.kind = 'silver' or p.karat = 'SV';
    pure := w * case when silver or p.kind in ('bar', 'zodiac') or p.karat = '24K' then 1
                     when p.karat = '18K' then 0.75 when p.karat = '14K' then 0.585 end;
    select don_price into sup from public.supplier_prices
     where metal = case when silver then 'silver' else 'gold' end and fetched_at > now() - interval '30 minutes';
    if sup is not null and pure is not null then
      cost := round(sup / 3.75 * pure * 1.1)
            + case when public.is_four_nine(p) then coalesce(s.cost_add_9999, 2000) else coalesce(s.cost_add_999, 1000) end;
      return ceil(round(cost / (1 - p.margin_pct / 100)) / 1000) * 1000 + ba;
    end if;
  end if;

  select krw_per_oz into au from public.live_prices where symbol = 'XAU' and fetched_at > now() - interval '10 minutes';
  select krw_per_oz into ag from public.live_prices where symbol = 'XAG' and fetched_at > now() - interval '10 minutes';
  if p.kind = 'silver' or (p.kind in ('accessory', 'gift') and p.karat = 'SV') then
    if ag is null then return null; end if;
    don := ag / 31.1034768 * 3.75;
    buy := round(don * (1 + s.ag_buy_pct / 100) * 1.1 / 10) * 10;
    if p.kind = 'silver' then
      return ceil(round(buy / 3.75 * w * k + l) / 1000) * 1000;
    end if;
    return round((buy / 3.75 * w * k + l) / 1000) * 1000;
  end if;
  if au is null then return null; end if;
  don := au / 31.1034768 * 3.75;
  buy := round(don * (1 + s.gold_buy_pct / 100) * 1.1 / 100) * 100;
  if p.kind in ('accessory', 'gift') then
    if p.karat = '24K' then
      return round((buy / 3.75 * w * k + l) / 1000) * 1000 + ba;
    end if;
    f := case p.karat when '18K' then s.k18_factor when '14K' then s.k14_factor else 1 end;
    sell := round(don * (1 + s.gold_sell_pct / 100) * f / 100) * 100;
    return round((sell / 3.75 * 1.3 * w * k + l) / 1000) * 1000 + ba;
  end if;
  return ceil(round(buy / 3.75 * w * k + l) / 1000) * 1000 + ba;
end $$;
revoke all on function public.quote_price(public.products) from public, anon, authenticated;

-- 3) 오늘(한국 시간) 특가로 팔린 개수 · 홈페이지용 상태
create or replace function public.bean_deal_sold() returns int
language sql stable security definer set search_path = public as $$
  select coalesce(sum(deal_qty), 0)::int from public.orders
   where deal_qty > 0 and status <> 'canceled'
     and created_at >= ((now() at time zone 'Asia/Seoul')::date::timestamp at time zone 'Asia/Seoul');
$$;
revoke all on function public.bean_deal_sold() from public, anon, authenticated;

create or replace function public.bean_deal_status() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'on', s.bean_deal_qty > 0 and s.bean_add > 0,
    'qty', s.bean_deal_qty, 'per', s.bean_deal_per, 'add', s.bean_add, 'strike', s.bean_deal_strike,
    'sold', least(public.bean_deal_sold(), s.bean_deal_qty),
    'left', greatest(s.bean_deal_qty - public.bean_deal_sold(), 0))
  from public.price_settings s where s.id = 1;
$$;
revoke all on function public.bean_deal_status() from public;
grant execute on function public.bean_deal_status() to anon, authenticated;

-- 4) 구매 신청 (상품 1개) — coupons-points.sql 버전 + 콩알금 특가(p_deal)
drop function if exists public.submit_order(uuid, int, text, text, text, text, text, numeric, jsonb, text, boolean, bigint, int);
drop function if exists public.submit_order(uuid, int, text, text, text, text, text, numeric, jsonb, text, boolean, bigint, int, boolean);
create function public.submit_order(
  p_product_id uuid, p_qty int, p_name text, p_phone text,
  p_receive text, p_address text, p_note text, p_quoted numeric, p_receipt jsonb default null,
  p_size text default null, p_addon boolean default false,
  p_coupon bigint default null, p_points int default 0, p_deal boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  pr public.products; sp public.products; si public.shop_info; ps public.price_settings; rc jsonb; oc record; b record;
  c text; ph text := public.clean_phone(p_phone); pname text; oid bigint; lines jsonb := null;
  unit numeric; total numeric; fee numeric := 0; dl timestamptz; kst text; disc int := 0;
  dq int := 0; ddisc int := 0; used int; sold int;
begin
  select * into pr from public.products where id = p_product_id and visible;
  if not found then raise exception '상품을 찾을 수 없습니다'; end if;
  if pr.sold_out then raise exception '품절된 상품입니다'; end if;
  if char_length(trim(coalesce(p_name, ''))) not between 1 and 40 then raise exception '이름을 확인해 주세요'; end if;
  if char_length(ph) not between 9 and 12 then raise exception '연락처를 확인해 주세요'; end if;
  if coalesce(p_qty, 0) not between 1 and 99 then raise exception '수량을 확인해 주세요'; end if;
  if p_receive not in ('visit', 'delivery') then raise exception '수령 방법을 확인해 주세요'; end if;
  if p_receive = 'delivery' and char_length(trim(coalesce(p_address, ''))) < 5 then raise exception '배송 주소를 입력해 주세요'; end if;
  rc := public.norm_receipt(coalesce(p_receipt, '{}'::jsonb), ph);
  select * into oc from public.opt_check(pr, p_size, p_addon);
  sp := public.size_scaled(pr, p_size);
  if sp.weight_g <> pr.weight_g then oc.label := oc.label || ' · ' || public.fmt_g(sp.weight_g) || 'g'; end if;
  perform public.check_spam('orders', ph);

  select * into si from public.shop_info where id = 1;
  select * into ps from public.price_settings where id = 1;
  c := public.new_code('O');
  pname := case when pr.kind = 'zodiac' then 'GBK 카드형 골드바 1g (' || pr.name || ')' else pr.name end
        || case when oc.label <> '' then ' (' || oc.label || ')' else '' end;
  unit := public.quote_price(sp) + oc.extra;

  -- 콩알금 하루 한정 특가
  if coalesce(p_deal, false) then
    if pr.opt_group is distinct from '순금 콩알금' then raise exception '특가 상품이 아니에요'; end if;
    if coalesce(ps.bean_deal_qty, 0) <= 0 or coalesce(ps.bean_add, 0) <= 0 then raise exception '지금은 특가가 없어요. 일반가로 주문해 주세요'; end if;
    if p_coupon is not null then raise exception '특가 상품에는 쿠폰을 함께 쓸 수 없어요'; end if;
    if unit is null then raise exception '시세를 확인하지 못해 지금은 특가로 주문할 수 없어요. 잠시 후 다시 시도해 주세요'; end if;
    perform pg_advisory_xact_lock(hashtext('bean-deal')); -- 동시에 들어온 특가 주문은 한 줄로 세움
    select coalesce(sum(o.deal_qty), 0)::int into used from public.orders o
     where o.deal_qty > 0 and o.status <> 'canceled'
       and o.created_at >= ((now() at time zone 'Asia/Seoul')::date::timestamp at time zone 'Asia/Seoul')
       and (o.phone = ph or (auth.uid() is not null and o.user_id = auth.uid()));
    if used >= ps.bean_deal_per then raise exception '특가는 한 분당 하루 %개까지예요. 일반가로 주문해 주세요', ps.bean_deal_per; end if;
    sold := public.bean_deal_sold();
    if sold >= ps.bean_deal_qty then raise exception '오늘 특가가 방금 마감됐어요. 일반가로 주문할 수 있어요'; end if;
    dq := least(p_qty, ps.bean_deal_per - used, ps.bean_deal_qty - sold);
    ddisc := dq * ps.bean_add;
  end if;

  select * into b from public.bnf_check(p_coupon, p_points, unit * p_qty,
    case when pr.kind in ('bar', 'silver', 'zodiac') then 0 else unit * p_qty end);
  disc := b.cdisc + b.pts;
  if p_receive = 'delivery' then fee := coalesce(si.delivery_fee, 0); end if;
  if unit is not null then
    total := unit * p_qty - ddisc - disc + fee;
    dl := now() + make_interval(mins => si.pay_minutes);
  end if;
  if disc > 0 or ddisc > 0 then
    lines := jsonb_build_array(jsonb_build_object('product_id', pr.id, 'name', pname, 'qty', p_qty, 'unit', unit, 'subtotal', unit * p_qty));
    if ddisc > 0 then
      lines := lines || jsonb_build_array(jsonb_build_object('name', '오늘 한정 특가 할인', 'qty', dq, 'unit', -ps.bean_add, 'subtotal', -ddisc, 'discount', true));
    end if;
    lines := public.bnf_lines(lines, b.cdisc, b.pts);
  end if;

  insert into public.orders (code, user_id, product_id, product_name, qty, items, quoted_price, final_price,
                             price_locked_at, pay_deadline, shipping_fee, status, name, phone, receive, address, note, receipt,
                             coupon_id, coupon_discount, points_used, deal_qty)
  values (c, auth.uid(), pr.id, pname, p_qty, lines, total, total,
          case when total is not null then now() end, dl, fee,
          case when total is not null then 'confirmed' else 'new' end,
          trim(p_name), ph, p_receive,
          left(nullif(trim(p_address), ''), 200), left(nullif(trim(p_note), ''), 500), rc,
          case when b.cdisc > 0 then p_coupon end, b.cdisc, b.pts, dq)
  returning id into oid;
  perform public.bnf_commit(oid, p_coupon, b.cdisc, b.pts);

  kst := to_char(now() at time zone 'Asia/Seoul', 'MM/DD HH24:MI');
  if total is not null then
    perform public.send_sms(ph, format(E'[금비 GOLD] 주문 확정\n접수번호 %s\n%s × %s\n확정일시 %s\n입금액 %s원%s%s%s\n계좌 %s %s (예금주 %s)\n%s까지 입금이 확인되지 않으면 자동 취소됩니다.\n문의 010-5287-8002',
      c, pname, p_qty, kst, public.fmt_won(total), case when fee > 0 then ' (택배비 ' || public.fmt_won(fee) || '원 포함)' else '' end,
      case when ddisc > 0 then E'\n오늘 한정 특가 할인 ' || public.fmt_won(ddisc) || '원 적용' else '' end,
      case when disc > 0 then E'\n쿠폰·포인트 할인 ' || public.fmt_won(disc) || '원 적용' else '' end,
      si.bank_name, si.bank_account, si.bank_holder, to_char(dl at time zone 'Asia/Seoul', 'MM/DD HH24:MI')));
  else
    perform public.send_sms(ph, format(E'[금비 GOLD] 구매 신청 접수\n접수번호 %s\n%s × %s\n확정 금액과 입금 계좌를 곧 연락드립니다.\n문의 010-5287-8002', c, pname, p_qty));
  end if;
  perform public.send_sms(si.owner_phone, format(E'[금비] 새 주문 %s\n%s %s\n%s × %s\n%s · %s%s%s',
    c, trim(p_name), ph, pname, p_qty,
    coalesce(public.fmt_won(total) || '원 입금대기', '금액 미확정'),
    case when p_receive = 'delivery' then '택배' else '방문수령' end,
    case when ddisc > 0 then ' · 특가 ' || dq || '개' else '' end,
    case when disc > 0 then ' · 할인 ' || public.fmt_won(disc) || '원' else '' end));

  return jsonb_build_object(
    'code', c, 'total', total, 'shipping_fee', fee, 'discount', disc + ddisc, 'deal', dq, 'items', lines,
    'locked_at', case when total is not null then now() end, 'deadline', dl,
    'bank_name', si.bank_name, 'bank_account', si.bank_account, 'bank_holder', si.bank_holder);
end $$;
revoke all on function public.submit_order(uuid, int, text, text, text, text, text, numeric, jsonb, text, boolean, bigint, int, boolean) from public;
grant execute on function public.submit_order(uuid, int, text, text, text, text, text, numeric, jsonb, text, boolean, bigint, int, boolean) to anon, authenticated;

-- 5) 확인: 지금 콩알금 일반가와 특가
select p.name as 상품,
       public.quote_price(p) as 일반가,
       public.quote_price(p) - (select bean_add from public.price_settings where id = 1) as 특가,
       public.bean_deal_status() ->> 'left' as 오늘_남은_특가
  from public.products p
 where p.opt_group = '순금 콩알금' and p.visible
 order by p.weight_g;
