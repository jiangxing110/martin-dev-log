--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-21
-- Description:    统一刷新销售佣金、绩效收入、合伙人毛利和销售毛利物化视图
-- 作业类型：ADBPG/PostgreSQL 函数
-- 运行方式：手动调用统一刷新函数
-- Notes:
--   1. 本脚本清理旧的重复刷新函数，并重建统一刷新入口。
--   2. 不创建数据库内置定时任务。
--   3. 按依赖顺序先刷新销售佣金，再刷新合伙人客户毛利。
--********************************************************************--

-- 删除旧的单视图/旧串联函数。
-- 使用默认 RESTRICT，若仍有数据库对象依赖这些函数，DROP 会报错并停止，避免级联删除。
DROP FUNCTION IF EXISTS "dws"."sp_refresh_mv_partner_account_profit_recent_estimate"();
DROP FUNCTION IF EXISTS "dws"."sp_refresh_mv_sales_and_partner_recent_estimate"();
DROP FUNCTION IF EXISTS "dws"."sp_refresh_mv_sales_commission_performance_income_recent"();
DROP FUNCTION IF EXISTS "dws"."sp_refresh_mv_sales_commission_recent_estimate"();

-- 保留现有统一入口名称，避免已配置的调用方需要改名。
CREATE OR REPLACE FUNCTION "dws"."sp_refresh_mv_sales_commission_income_partner_profit_recent"()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_lock_key bigint := hashtext('dws.sp_refresh_all_sales_recent_views.refresh')::bigint;
BEGIN
  IF NOT pg_try_advisory_lock(v_lock_key) THEN
    RAISE NOTICE 'Unified sales view refresh is already running, skip this call.';
    RETURN;
  END IF;

  BEGIN
    REFRESH MATERIALIZED VIEW "dws"."mv_sales_commission_recent_estimate";
    REFRESH MATERIALIZED VIEW "dws"."mv_sales_commission_performance_income_recent";
    REFRESH MATERIALIZED VIEW "dws"."mv_partner_account_profit_recent_estimate";
    REFRESH MATERIALIZED VIEW "dws"."mv_sales_gross_profit_recent_estimate";
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_advisory_unlock(v_lock_key);
    RAISE;
  END;

  PERFORM pg_advisory_unlock(v_lock_key);
END;
$$;

ALTER FUNCTION "dws"."sp_refresh_mv_sales_commission_income_partner_profit_recent"()
  OWNER TO "flink_cdc_user";

COMMENT ON FUNCTION "dws"."sp_refresh_mv_sales_commission_income_partner_profit_recent"() IS
  '依次刷新销售佣金、销售绩效实际收入、合伙人客户毛利和销售毛利近期估算物化视图';

-- 手动执行四个视图的串行刷新。
SELECT "dws"."sp_refresh_mv_sales_commission_income_partner_profit_recent"();
