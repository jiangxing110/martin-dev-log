--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:37:00
-- Updated Time:   2026-12-18 10:37:00
-- Description:    V2 销售业绩手动初始化/回刷与核对（ADBPG直连执行）
-- 作业元信息：
--   作业类型：ADBPG SQL
--   运行方式：在 ADBPG / PostgreSQL 客户端直连执行
--   运行参数：无（按需修改下方函数调用参数）
-- Notes:
--   1. 首次上线初始化 2026 年以来近 12 个月数据，执行 p_lookback_months = 12。
--   2. 紧急补刷单月（如 2026-11）可改为：SELECT "dws"."sp_refresh_sales_performance_v2_daily"(1, DATE '2026-11-01');
--   3. 刷新完成后返回按 settlement_month + revenue_type 的明细汇总，便于快速对账检查。
--********************************************************************--

-- 初始化回刷近 12 个月（从 2026 年开始）
SELECT "dws"."sp_refresh_sales_performance_v2_daily"(12, NULL);

-- 核对明细表按账期月与事实类型汇总
SELECT
  settlement_month,
  revenue_type,
  COUNT(1) AS row_count,
  SUM(gross_revenue) AS gross_revenue,
  SUM(rebate_amount) AS rebate_amount,
  SUM(effective_revenue) AS effective_revenue,
  SUM(cogs) AS cogs,
  SUM(gp) AS gp
FROM "dws"."dws_sales_performance_detail_v2_p"
WHERE delete_time IS NULL
GROUP BY settlement_month, revenue_type
ORDER BY settlement_month, revenue_type;
