--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-22
-- 功能：PG 表 public.risk_no_kyc_alert_suppression 实时同步到 ADBPG ODS
-- 目标表：ods.ods_risk_no_kyc_alert_suppression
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

-- 1. 源表：免打扰记录
-- ==============================================
CREATE TEMPORARY TABLE flink_source_risk_no_kyc_alert_suppression (
    id          BIGINT,
    account_id  STRING,
    list_item_id BIGINT,
    expire_at   BIGINT,
    reason      STRING,
    operator    STRING,
    operated_at BIGINT,
    released_by STRING,
    released_at BIGINT,
    PRIMARY KEY (id) NOT ENFORCED
) WITH (
    'connector' = 'postgres-cdc',
    'hostname' = '${secret_values.PG_TEST_HOST}',
    'port' = '${secret_values.PG_TEST_PORT1}',
    'username' = '${secret_values.PG_TEST_USERNAME}',
    'password' = '${secret_values.PG_TEST_PASSWORD}',
    'database-name' = '${secret_values.PG_TEST_DATABASE}',
    'schema-name' = 'public',
    'table-name' = 'risk_no_kyc_alert_suppression',
    'slot.name' = 'flink_slot_risk_no_kyc_alert_suppression_ods_v1',
    'decoding.plugin.name' = 'pgoutput',
    'debezium.publication.name' = 'flink_cdc_publication',
    'debezium.connector.pgout.publication.autocreate' = 'false',
    'scan.startup.mode' = 'initial',
    'scan.incremental.snapshot.enabled' = 'true',
    'scan.snapshot.fetch.size' = '4096',
    'debezium.field.name.adjustment.mode' = 'none'
);

-- ==============================================
-- 2. ODS sink：免打扰记录
-- ==============================================
CREATE TEMPORARY TABLE flink_sink_ods_risk_no_kyc_alert_suppression (
    id          BIGINT,
    account_id  STRING,
    list_item_id BIGINT,
    expire_at   BIGINT,
    reason      STRING,
    operator    STRING,
    operated_at BIGINT,
    released_by STRING,
    released_at BIGINT,
    PRIMARY KEY (id) NOT ENFORCED
) WITH (
    'connector' = 'adbpg',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'tableName' = 'ods_risk_no_kyc_alert_suppression',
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
INSERT INTO flink_sink_ods_risk_no_kyc_alert_suppression
SELECT
    id,
    account_id,
    list_item_id,
    expire_at,
    reason,
    operator,
    operated_at,
    released_by,
    released_at
FROM flink_source_risk_no_kyc_alert_suppression;
