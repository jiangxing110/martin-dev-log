--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:37:00
-- Updated Time:   2026-12-22 16:03:00
-- Description:    业务库 public.qbit_finance_adjustment 按时间区间批量补数至 ods.ods_qbit_finance_adjustment
-- 作业元信息：
--   作业类型：批处理
--   运行方式：首次上线初始化或 CDC 断链后按 update_time 区间手动补数
--   运行参数：startTime, endTime（支持 yyyy-MM-dd 或 yyyy-MM-dd HH:mm:ss，例如 2026-01-01 00:00:00 / 2026-12-31 23:59:59）
-- Notes:
--   1. 按 update_time 在 [startTime, endTime] 区间内 JDBC 批量读取业务库并 upsert 写入 ADBPG ODS 表，幂等可重跑。
--********************************************************************--

SET 'parallelism.default' = '1';
SET 'table.dml-sync' = 'true';

CREATE TEMPORARY TABLE source_qbit_finance_adjustment_batch (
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
    'table-name' = '(SELECT id, adjustment_code, root_account_id, sale_id, am_id, product, channel, business_date, settlement_month, adjustment_type, revenue_delta, rebate_delta, cogs_delta, collection_status, source_ref, status, reason, import_source, import_batch_id, created_by, updated_by, version, create_time, update_time, delete_time FROM public.qbit_finance_adjustment WHERE update_time >= CAST(''${startTime}'' AS timestamp) AND update_time <= CAST(''${endTime}'' AS timestamp)) AS qbit_finance_adjustment_batch_f',
    'username' = '${secret_values.BIZ_PG_USERNAME}',
    'password' = '${secret_values.BIZ_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '2000',
    'scan.auto-commit' = 'false'
);

CREATE TEMPORARY TABLE sink_ods_qbit_finance_adjustment_batch (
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

INSERT INTO sink_ods_qbit_finance_adjustment_batch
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
FROM source_qbit_finance_adjustment_batch;
