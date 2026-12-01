-- =========================================================
-- 가게 설정(shop_info)의 사장님 연락처를 외부에서 못 읽게 막기
--   막는 칸: owner_phone(사장님 휴대폰), owner_email(사장님 이메일), sms_sender(문자 발신번호)
--   나머지 칸(입금 계좌, 택배비, 쿠폰 설정 등)은 지금처럼 사이트가 읽어요.
--   문자·메일 알림 함수는 모두 관리자 권한(security definer)으로 돌아서 영향 없어요.
--   관리자 화면은 아래 admin_shop_info() 함수로 전체 설정을 읽어요.
--
-- ※ 앞으로 shop_info 에 새 칸을 추가하면, 이 파일을 다시 실행해야 사이트가 그 칸을 읽을 수 있어요.
-- =========================================================

-- 1) 표 전체 읽기 권한을 빼고, 공개해도 되는 칸만 다시 허용
revoke select on public.shop_info from anon, authenticated;

do $$
declare cols text;
begin
  select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into cols
    from information_schema.columns
   where table_schema = 'public' and table_name = 'shop_info'
     and column_name not in ('owner_phone', 'owner_email', 'sms_sender');
  execute format('grant select (%s) on public.shop_info to anon, authenticated', cols);
end $$;

-- 2) 관리자 전용: 설정 전체 읽기 (관리자가 아니면 빈 결과)
create or replace function public.admin_shop_info()
returns setof public.shop_info
language sql stable security definer set search_path = public as $$
  select * from public.shop_info where id = 1 and public.is_admin();
$$;
revoke all on function public.admin_shop_info() from public, anon;
grant execute on function public.admin_shop_info() to authenticated;

select '사장님 연락처 숨기기 완료' as result;
