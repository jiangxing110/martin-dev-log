--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-22
-- 功能：PG 表 public.risk_name_list 实时同步到 ADBPG ODS
-- 目标表：ods.ods_risk_name_list
-- 作业类型：流处理 CDC，全量初始化 + 增量实时同步
-- 源库变更响应：INSERT/UPDATE/DELETE 通过 postgres-cdc 同步到 ODS。
-- 注意：部署前确认 PG_TEST_* 指向实际源库，并确认 publication/复制权限。
----------------------------------------------------------------------

SET 'parallelism.default' = '1';
SET 'execution.checkpointing.interval' = '10s';
SET 'execution.checkpointing.max-concurrent-checkpoints' = '1';
SET 'pipeline.operator-chaining' = 'true';
SET 'table.exec.mini-batch.enabled' = 'true';
SET 'table.exec.mini-batch.allow-latency' = '5s';
SET 'table.exec.mini-batch.size' = '5000';
SET 'execution.checkpointing.timeout' = '30min';

-- 1. 源表：风险名单
-- ==============================================
CREATE TEMPORARY TABLE flink_source_risk_name_list (
    id                  BIGINT,
    name_list_type      STRING,
    dim                 STRING,
    `value`             STRING,
    normalized_value    STRING,
    status              STRING,
    expire_at           BIGINT,
    note                STRING,
    ext                 STRING,
    created_by          STRING,
    created_at          BIGINT,
    updated_by          STRING,
    updated_at          BIGINT,
    `source`            STRING,
    PRIMARY KEY (id) NOT ENFORCED
) WITH (
    'connector' = 'postgres-cdc',
    'hostname' = '${secret_values.PG_TEST_HOST}',
    'port' = '${secret_values.PG_TEST_PORT1}',
    'username' = '${secret_values.PG_TEST_USERNAME}',
    'password' = '${secret_values.PG_TEST_PASSWORD}',
    'database-name' = '${secret_values.PG_TEST_DATABASE}',
    'schema-name' = 'public',
    'table-name' = 'risk_name_list',
    'slot.name' = 'flink_slot_risk_name_list_ods_v1',
    'decoding.plugin.name' = 'pgoutput',
    'debezium.publication.name' = 'flink_cdc_publication',
    'debezium.connector.pgout.publication.autocreate' = 'false',
    'scan.startup.mode' = 'initial',
    'scan.incremental.snapshot.enabled' = 'true',
    'scan.snapshot.fetch.size' = '4096',
    'debezium.field.name.adjustment.mode' = 'none'
);

-- ==============================================
-- 2. ODS sink：风险名单
-- ==============================================
CREATE TEMPORARY TABLE flink_sink_ods_risk_name_list (
    id                  BIGINT,
    name_list_type      STRING,
    dim                 STRING,
    `value`             STRING,
    normalized_value    STRING,
    status              STRING,
    expire_at           BIGINT,
    note                STRING,
    ext                 STRING,
    created_by          STRING,
    created_at          BIGINT,
    updated_by          STRING,
    updated_at          BIGINT,
    `source`            STRING,
    PRIMARY KEY (id) NOT ENFORCED
) WITH (
    'connector' = 'adbpg',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'tableName' = 'ods_risk_name_list',
    'targetSchema' = 'ods',
    'userName' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'writeMode' = 'upsert',
    'batchSize' = '200'
);

-- ==============================================
-- ==============================================
-- 3. 实时同步
-- ==============================================
INSERT INTO flink_sink_ods_risk_name_list
SELECT
    id,
    name_list_type,
    dim,
    `value`,
    normalized_value,
    status,
    expire_at,
    note,
    ext,
    created_by,
    created_at,
    updated_by,
    updated_at,
    `source`
FROM flink_source_risk_name_list;
