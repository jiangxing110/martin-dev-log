--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:33:00
-- Updated Time:   2026-12-18 10:33:00
-- Description:    V2 销售业绩每日刷新 Flink JDBC 触发任务（参考 1.0 写法）
-- 作业元信息：
--   作业类型：Flink JDBC触发任务
--   运行方式：由 Flink SQL Gateway / 外部调度每日 T+1 执行
--   运行参数：无
-- Notes:
--   1. 先在 ADBPG 客户端执行 cdc/sp_refresh_sales_performance_v2_daily.sql 创建刷新函数。
--   2. 本脚本不注册数据库内置定时任务。
--   3. 部署时需要添加 PostgreSQL JDBC driver 依赖，例如 postgresql-42.7.4.jar。
--   4. Flink 通过 JDBC 子查询调用 void 函数，并用固定 affected_rows 触发有界 INSERT。
--********************************************************************--

SET 'parallelism.default' = '1';
SET 'table.dml-sync' = 'true';

CREATE TEMPORARY TABLE source_refresh_sales_performance_v2_daily (
    affected_rows BIGINT
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'table-name' = '(SELECT 1::bigint AS affected_rows FROM (SELECT dws.sp_refresh_sales_performance_v2_daily(6, NULL) AS refresh_call) AS refresh_call_f) AS refresh_sales_performance_v2_daily_f',
    'username' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '1'
);

CREATE TEMPORARY TABLE sink_refresh_sales_performance_v2_daily (
    affected_rows BIGINT
) WITH (
    'connector' = 'blackhole'
);

INSERT INTO sink_refresh_sales_performance_v2_daily
SELECT affected_rows
FROM source_refresh_sales_performance_v2_daily;
