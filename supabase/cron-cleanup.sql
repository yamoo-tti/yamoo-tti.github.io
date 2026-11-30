-- 자동 작업 실행 기록(cron.job_run_details) 정리
--   1분마다 도는 작업이 여러 개라 하루에 수천 줄씩 쌓여요. 3일 지난 기록은 지우고,
--   앞으로 매일 새벽 4시(한국)에 자동으로 지워요. 사이트 기능·시세·주문 데이터에는 영향 없어요.

delete from cron.job_run_details where end_time < now() - interval '3 days';

select cron.unschedule('keumbi-cron-cleanup') where exists (select 1 from cron.job where jobname = 'keumbi-cron-cleanup');
select cron.schedule('keumbi-cron-cleanup', '0 19 * * *',
  $$delete from cron.job_run_details where end_time < now() - interval '3 days'$$);

-- 결과 확인용 (지운 뒤 크기)
select pg_size_pretty(pg_total_relation_size('cron.job_run_details')) as 기록_크기;
