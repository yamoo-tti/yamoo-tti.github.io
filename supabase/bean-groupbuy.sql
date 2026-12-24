-- 콩알금 하루 공동구매 (2026-12-24)
-- 관리자가 날짜 + 중량별 공구가(고정)를 정해 두면, 그날 하루(콩알금 판매 시간 안) '공동구매가로 구매'로 그 가격에 팔아요.
--  · 최소 인원 없음 (1명이 사도 진행 · 환불 없음)
--  · 공구가가 원가(loss_info)보다 낮아지면 그 중량은 공구 자동 중지 (loss_blocked.nodeal + 주문 트리거)
--  · 금값이 내려 일반가가 공구가보다 싸지면 할인 0 → 공구 버튼 숨김 (손님은 일반가로 사면 더 쌈)
--  · 공동구매가 잡힌 날은 기존 '오픈 이벤트 특가' 대신 공동구매가 돌아가요 (같은 deal_qty 칸 사용)

create table if not exists public.bean_gb (
  day date primary key,
  prices jsonb not null default '{}'::jsonb,               -- {"상품 id": 공구가(원)}
  qty int not null default 0 check (qty between 0 and 1000), -- 전체 수량 (0 = 제한 없음)
  per int not null default 0 check (per between 0 and 99),   -- 1인 최대 (0 = 제한 없음)
  created_at timestamptz not null default now()
);
alter table public.bean_gb enable row level security;
drop policy if exists "gb_read" on public.bean_gb;
create policy "gb_read" on public.bean_gb for select using (true);
drop policy if exists "gb_admin" on public.bean_gb;
create policy "gb_admin" on public.bean_gb for all using (public.is_admin()) with check (public.is_admin());
grant select on public.bean_gb to anon, authenticated;
grant insert, update, delete on public.bean_gb to authenticated;

-- 1개당 할인 금액: 오늘 공동구매면 (일반가 − 공구가, 0 미만이면 0 · 공구에 없는 중량은 null), 아니면 오픈 특가 할인 금액
create or replace function public.deal_off(p public.products, price numeric)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare g public.bean_gb; gp numeric;
begin
  select * into g from public.bean_gb where day = (now() at time zone 'Asia/Seoul')::date;
  if found then
    gp := nullif(g.prices ->> p.id::text, '')::numeric;
    if gp is null or price is null then return null; end if;
    return greatest(price - gp, 0);
  end if;
  return coalesce((select bean_deal_amt from public.price_settings where id = 1), 0);
end $$;
revoke all on function public.deal_off(public.products, numeric) from public;
grant execute on function public.deal_off(public.products, numeric) to anon, authenticated;

-- 특가(또는 공동구매)가 열려 있나
create or replace function public.bean_deal_open()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.bean_gb where day = (now() at time zone 'Asia/Seoul')::date)
      or coalesce((select s.bean_deal_qty > 0 and s.bean_deal_amt > 0
                      and (s.bean_deal_until is null or (now() at time zone 'Asia/Seoul')::date <= s.bean_deal_until)
                     from public.price_settings s where s.id = 1), false);
$$;

-- 홈페이지용 상태
create or replace function public.bean_deal_status()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare g public.bean_gb; s public.price_settings; sold int := public.bean_deal_sold(); buyers int;
begin
  select * into s from public.price_settings where id = 1;
  select * into g from public.bean_gb where day = (now() at time zone 'Asia/Seoul')::date;
  if found then
    select count(distinct phone)::int into buyers from public.orders
     where deal_qty > 0 and status <> 'canceled'
       and created_at >= ((now() at time zone 'Asia/Seoul')::date::timestamp at time zone 'Asia/Seoul');
    return jsonb_build_object('on', true, 'gb', true, 'day', g.day, 'prices', g.prices,
      'qty', g.qty, 'per', g.per, 'add', 0, 'strike', true, 'min', 0, 'until', null,
      'sold', sold, 'buyers', buyers,
      'left', case when g.qty > 0 then greatest(g.qty - sold, 0) else 999 end);
  end if;
  return jsonb_build_object(
    'on', public.bean_deal_open(), 'gb', false,
    'until', s.bean_deal_until,
    'qty', s.bean_deal_qty, 'per', s.bean_deal_per, 'add', s.bean_deal_amt, 'strike', s.bean_deal_strike,
    'min', s.bean_deal_min_g,
    'sold', least(sold, s.bean_deal_qty),
    'left', greatest(s.bean_deal_qty - sold, 0));
end $$;
revoke all on function public.bean_deal_status() from public;
grant execute on function public.bean_deal_status() to anon, authenticated;

-- 적자 자동 품절 · 특가 끄기 (공동구매가가 원가보다 낮으면 그 중량은 공구 중지)
create or replace function public.loss_blocked()
returns jsonb language sql stable security definer set search_path = public as $$
  with x as (
    select p.id, p.opt_group, li.price, li.cost, public.deal_off(p, li.price) as off
      from public.products p cross join lateral public.loss_info(p) li
     where p.visible and li.price is not null and li.cost is not null)
  select jsonb_build_object(
    'ids',    coalesce((select jsonb_agg(x.id) from x where x.price < x.cost), '[]'::jsonb),
    'nodeal', coalesce((select jsonb_agg(x.id) from x where x.opt_group = '순금 콩알금' and x.price >= x.cost
                                                       and x.off is not null and x.price - x.off < x.cost), '[]'::jsonb));
$$;
revoke all on function public.loss_blocked() from public;
grant execute on function public.loss_blocked() to anon, authenticated;

-- 주문 들어올 때 서버 확인
create or replace function public.guard_order_loss()
returns trigger language plpgsql security definer set search_path = public as $$
declare ids uuid[]; nm text; r record;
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
    select li.price, li.cost, public.deal_off(p, li.price) as off into r
      from public.products p cross join lateral public.loss_info(p) li where p.id = new.product_id;
    if r.price is not null and r.cost is not null and r.price - coalesce(r.off, 0) < r.cost then
      raise exception '지금 금값이 올라 이 중량은 할인가로 팔 수 없어요. 일반가로 주문해 주세요';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.guard_order_loss() from public, anon, authenticated;

-- 관리자: 공구가 정할 때 쓰는 지금 가격·원가 (콩알금)
create or replace function public.gb_quote()
returns table(id uuid, name text, weight_g numeric, price numeric, cost numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception '관리자만 볼 수 있어요'; end if;
  return query
    select p.id, p.name, p.weight_g, li.price, li.cost
      from public.products p cross join lateral public.loss_info(p) li
     where p.visible and p.opt_group = '순금 콩알금'
     order by p.weight_g;
end $$;
revoke all on function public.gb_quote() from public, anon;
grant execute on function public.gb_quote() to authenticated;

-- 주문: 특가 부분만 공동구매에 맞게 바꿈 (나머지는 그대로)
create or replace function public.submit_order(p_product_id uuid, p_qty integer, p_name text, p_phone text, p_receive text, p_address text, p_note text, p_quoted numeric, p_receipt jsonb default null::jsonb, p_size text default null::text, p_addon boolean default false, p_coupon bigint default null::bigint, p_points integer default 0, p_deal boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $function$
declare
  pr public.products; sp public.products; si public.shop_info; ps public.price_settings; rc jsonb; oc record; b record;
  c text; ph text := public.clean_phone(p_phone); pname text; oid bigint; lines jsonb := null;
  unit numeric; total numeric; fee numeric := 0; dl timestamptz; kst text; disc int := 0;
  dq int := 0; ddisc int := 0; used int; sold int;
  g public.bean_gb; isgb boolean := false; off numeric; per int; cap int; dname text;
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

  -- 콩알금 특가 · 공동구매
  if coalesce(p_deal, false) then
    if pr.opt_group is distinct from '순금 콩알금' then raise exception '특가 상품이 아니에요'; end if;
    if not public.bean_deal_open() then raise exception '지금은 특가가 없어요. 일반가로 주문해 주세요'; end if;
    select * into g from public.bean_gb where day = (now() at time zone 'Asia/Seoul')::date;
    isgb := found;
    if not isgb and pr.weight_g < coalesce(ps.bean_deal_min_g, 0) then raise exception '이 중량은 오픈 이벤트 특가에서 빠져 있어요. 일반가로 주문해 주세요'; end if;
    if p_coupon is not null then raise exception '특가 상품에는 쿠폰을 함께 쓸 수 없어요'; end if;
    if unit is null then raise exception '시세를 확인하지 못해 지금은 특가로 주문할 수 없어요. 잠시 후 다시 시도해 주세요'; end if;
    off := public.deal_off(pr, unit);
    if off is null then raise exception '이 중량은 오늘 공동구매 상품이 아니에요. 일반가로 주문해 주세요'; end if;
    per := case when isgb then nullif(g.per, 0) else ps.bean_deal_per end;
    cap := case when isgb then nullif(g.qty, 0) else ps.bean_deal_qty end;
    dname := case when isgb then '공동구매 할인' else '오늘 한정 특가 할인' end;
    perform pg_advisory_xact_lock(hashtext('bean-deal')); -- 동시에 들어온 특가 주문은 한 줄로 세움
    select coalesce(sum(o.deal_qty), 0)::int into used from public.orders o
     where o.deal_qty > 0 and o.status <> 'canceled'
       and o.created_at >= ((now() at time zone 'Asia/Seoul')::date::timestamp at time zone 'Asia/Seoul')
       and (o.phone = ph or (auth.uid() is not null and o.user_id = auth.uid()));
    if per is not null and used >= per then
      raise exception '%는 한 분당 하루 %개까지예요. 일반가로 주문해 주세요', case when isgb then '공동구매' else '특가' end, per;
    end if;
    sold := public.bean_deal_sold();
    if cap is not null and sold >= cap then
      raise exception '오늘 %가 방금 마감됐어요. 일반가로 주문할 수 있어요', case when isgb then '공동구매' else '특가' end;
    end if;
    dq := least(p_qty, coalesce(per - used, p_qty), coalesce(cap - sold, p_qty));
    ddisc := dq * off;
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
      lines := lines || jsonb_build_array(jsonb_build_object('name', dname, 'qty', dq, 'unit', -off, 'subtotal', -ddisc, 'discount', true));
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
      case when ddisc > 0 then E'\n' || dname || ' ' || public.fmt_won(ddisc) || '원 적용' else '' end,
      case when disc > 0 then E'\n쿠폰·포인트 할인 ' || public.fmt_won(disc) || '원 적용' else '' end,
      si.bank_name, si.bank_account, si.bank_holder, to_char(dl at time zone 'Asia/Seoul', 'MM/DD HH24:MI')));
  else
    perform public.send_sms(ph, format(E'[금비 GOLD] 구매 신청 접수\n접수번호 %s\n%s × %s\n확정 금액과 입금 계좌를 곧 연락드립니다.\n문의 010-5287-8002', c, pname, p_qty));
  end if;
  perform public.send_sms(si.owner_phone, format(E'[금비] 새 주문 %s\n%s %s\n%s × %s\n%s · %s%s%s',
    c, trim(p_name), ph, pname, p_qty,
    coalesce(public.fmt_won(total) || '원 입금대기', '금액 미확정'),
    case when p_receive = 'delivery' then '택배' else '방문수령' end,
    case when ddisc > 0 then case when isgb then ' · 공구 ' else ' · 특가 ' end || dq || '개' else '' end,
    case when disc > 0 then ' · 할인 ' || public.fmt_won(disc) || '원' else '' end));

  return jsonb_build_object(
    'code', c, 'total', total, 'shipping_fee', fee, 'discount', disc + ddisc, 'deal', dq, 'items', lines,
    'locked_at', case when total is not null then now() end, 'deadline', dl,
    'bank_name', si.bank_name, 'bank_account', si.bank_account, 'bank_holder', si.bank_holder);
end $function$;

select '완료' as result, public.bean_deal_status() as 지금_상태, public.loss_blocked() as 막힌_상품;
