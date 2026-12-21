--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-21
-- Description:    Flink JDBC 触发统一销售相关物化视图刷新
-- 作业类型：Flink JDBC触发任务
-- 运行方式：由 Flink SQL Gateway / 外部调度触发
-- 运行参数：无
-- Notes:
--   1. 先在 ADBPG 执行同目录的 sp_refresh_all_sales_recent_views.sql，创建统一刷新函数。
--   2. PostgreSQL 函数内部依次刷新销售佣金、绩效收入、合伙人客户毛利和销售毛利视图。
--   3. blackhole sink 不写入业务表，本脚本只通过 JDBC 触发函数。
--   4. 不注册 pg_cron，也不修改外部调度周期。
--   5. 部署时在 Flink 作业“附加依赖文件”中添加 PostgreSQL JDBC driver，例如 postgresql-42.7.4.jar。
--********************************************************************--

SET 'parallelism.default' = '1';
SET 'table.dml-sync' = 'true';

CREATE TEMPORARY TABLE source_refresh_mv_sales_commission_income_partner_profit_recent (
    affected_rows BIGINT
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'table-name' = '(SELECT 1::bigint AS affected_rows FROM (SELECT dws.sp_refresh_mv_sales_commission_income_partner_profit_recent() AS refresh_call) AS refresh_call_f) AS refresh_mv_sales_commission_income_partner_profit_recent_f',
    'username' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '1'
);

CREATE TEMPORARY TABLE sink_refresh_mv_sales_commission_income_partner_profit_recent (
    affected_rows BIGINT
) WITH (
    'connector' = 'blackhole'
);

-- 单个有界 JDBC DML 调用 PostgreSQL 统一函数，串行刷新四个物化视图。
INSERT INTO sink_refresh_mv_sales_commission_income_partner_profit_recent
SELECT affected_rows
FROM source_refresh_mv_sales_commission_income_partner_profit_recent;
