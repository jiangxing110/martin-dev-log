--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:33:00
-- Updated Time:   2026-12-22 16:15:00
-- Description:    业务库 public.qbit_finance_adjustment 定时批处理同步至数仓 ods.ods_qbit_finance_adjustment
-- 作业元信息：
--   作业类型：Flink 批处理（定时调度）
--   运行方式：每日 T+1（或按需高频定时）在 DWS 业绩刷新之前触发执行，跑完即停
--   运行参数：无
-- Notes:
--   1. 采用 JDBC 批处理读取业务库并 upsert 写入 ADBPG ODS 表，不依赖 PG 逻辑复制槽，幂等可重跑。
--   2. 财务调整表体量较小，定时任务直接全量读取 upsert 同步（含新建、Update 修改及逻辑删除 delete_time），确保不漏数。
--   3. 部署时需要添加 PostgreSQL JDBC driver 依赖，例如 postgresql-42.7.4.jar。
--********************************************************************--

SET 'parallelism.default' = '1';
SET 'table.dml-sync' = 'true';

CREATE TEMPORARY TABLE source_qbit_finance_adjustment (
    id BIGINT,
    adjustment_code STRING,
    root_account_id STRING,
    sale_id STRING,
    am_id STRING,
    product STRING,
    channel STRING,
    business_date DATE,
    settlement_month DATE,
    adjustment_type STRING,
    revenue_delta DECIMAL(20, 4),
    rebate_delta DECIMAL(20, 4),
    cogs_delta DECIMAL(20, 4),
    collection_status STRING,
    source_ref STRING,
    status STRING,
    reason STRING,
    import_source STRING,
    import_batch_id STRING,
    created_by STRING,
    updated_by STRING,
    version INT,
    create_time TIMESTAMP(6),
    update_time TIMESTAMP(6),
    delete_time TIMESTAMP(6),
    PRIMARY KEY (id) NOT ENFORCED
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.BIZ_PG_VPC_HOSTNAME}:${secret_values.BIZ_PG_VPC_PORT}/${secret_values.BIZ_PG_DATABASE}',
    'table-name' = 'public.qbit_finance_adjustment',
    'username' = '${secret_values.BIZ_PG_USERNAME}',
    'password' = '${secret_values.BIZ_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '2000',
    'scan.auto-commit' = 'false'
);

CREATE TEMPORARY TABLE sink_ods_qbit_finance_adjustment (
    id BIGINT,
    adjustment_code STRING,
    root_account_id STRING,
    sale_id STRING,
    am_id STRING,
    product STRING,
    channel STRING,
    business_date DATE,
    settlement_month DATE,
    adjustment_type STRING,
    revenue_delta DECIMAL(20, 4),
    rebate_delta DECIMAL(20, 4),
    cogs_delta DECIMAL(20, 4),
    collection_status STRING,
    source_ref STRING,
    status STRING,
    reason STRING,
    import_source STRING,
    import_batch_id STRING,
    created_by STRING,
    updated_by STRING,
    version INT,
    create_time TIMESTAMP(6),
    update_time TIMESTAMP(6),
    delete_time TIMESTAMP(6),
    PRIMARY KEY (id) NOT ENFORCED
) WITH (
    'connector' = 'adbpg',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'tableName' = 'ods_qbit_finance_adjustment',
    'targetSchema' = 'ods',
    'userName' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'writeMode' = 'upsert',
    'batchSize' = '1000'
);

INSERT INTO sink_ods_qbit_finance_adjustment
SELECT
    id,
    adjustment_code,
    root_account_id,
    sale_id,
    am_id,
    product,
    channel,
    business_date,
    settlement_month,
    adjustment_type,
    revenue_delta,
    rebate_delta,
    cogs_delta,
    collection_status,
    source_ref,
    status,
    reason,
    import_source,
    import_batch_id,
    created_by,
    updated_by,
    version,
    create_time,
    update_time,
    delete_time
FROM source_qbit_finance_adjustment;
