--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:33:00
-- Updated Time:   2026-12-18 10:33:00
-- Description:    业务库 public.qbit_finance_adjustment 实时同步至数仓 ods.ods_qbit_finance_adjustment
-- 作业元信息：
--   作业类型：Flink CDC 实时同步任务
--   运行方式：持续运行，将业务库财务调整表实时 upsert 至数仓 ODS 层
--   运行参数：无
-- Notes:
--   1. 先在业务库执行 table-scripts/qbit_finance_adjustment.sql，再在 ADBPG 执行 table-scripts/ods_qbit_finance_adjustment.sql。
--   2. 业务库源连接参数（BIZ_PG_*）与数仓目标连接参数（ADB_PG_*）按实际 Flink 集群密钥变量名调整。
--   3. 支持手工新建、Update 实时修改、Excel 批量导入及逻辑删除（delete_time）的实时同步。
--********************************************************************--

SET 'parallelism.default' = '1';
SET 'pipeline.operator-chaining' = 'false';
SET 'table.exec.mini-batch.enabled' = 'true';
SET 'table.exec.mini-batch.allow-latency' = '3s';
SET 'table.exec.mini-batch.size' = '1000';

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
    'connector' = 'postgres-cdc',
    'hostname' = '${secret_values.BIZ_PG_VPC_HOSTNAME}',
    'port' = '${secret_values.BIZ_PG_VPC_PORT}',
    'username' = '${secret_values.BIZ_PG_USERNAME}',
    'password' = '${secret_values.BIZ_PG_PASSWORD}',
    'database-name' = '${secret_values.BIZ_PG_DATABASE}',
    'schema-name' = 'public',
    'table-name' = 'qbit_finance_adjustment',
    'slot.name' = 'flink_ods_qbit_finance_adjustment',
    'decoding.plugin.name' = 'pgoutput'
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
    'batchSize' = '500'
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
