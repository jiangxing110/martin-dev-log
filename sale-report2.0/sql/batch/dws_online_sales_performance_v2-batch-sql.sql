--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:37:00
-- Updated Time:   2026-12-18 10:37:00
-- Description:    V2 销售业绩指定月份批量回刷/紧急人工同步任务（Flink JDBC）
-- 作业元信息：
--   作业类型：批处理
--   运行方式：手动回刷历史月份，或财务紧急调账后人工触发指定月份同步
--   运行参数：settlement_month（格式 yyyy-MM，例如 2026-11）
-- Notes:
--   1. 先在 ADBPG 执行 cdc/sp_refresh_sales_performance_v2_daily.sql 创建刷新函数。
--   2. settlement_month 参数使用 yyyy-MM 格式，脚本内部转成 yyyy-MM-01 传入刷新函数。
--   3. 同步覆盖写入 dws_sales_performance_detail_v2_p 与 dws_sales_performance_summary_v2_p。
--********************************************************************--

SET 'parallelism.default' = '1';
SET 'table.dml-sync' = 'true';

CREATE TEMPORARY TABLE source_refresh_sales_performance_v2_batch (
    affected_rows BIGINT
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'table-name' = '(SELECT 1::bigint AS affected_rows FROM (SELECT dws.sp_refresh_sales_performance_v2_daily(1, CAST(CONCAT(''${settlement_month}'', ''-01'') AS date)) AS refresh_call) AS refresh_call_f) AS refresh_sales_performance_v2_batch_f',
    'username' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '1'
);

CREATE TEMPORARY TABLE sink_refresh_sales_performance_v2_batch (
    affected_rows BIGINT
) WITH (
    'connector' = 'blackhole'
);

INSERT INTO sink_refresh_sales_performance_v2_batch
SELECT affected_rows
FROM source_refresh_sales_performance_v2_batch;
