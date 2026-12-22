--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-22
-- 功能：PG 表 public.risk_no_kyc_alert_suppression T+1 增量同步到 ODS
-- 作业类型：批处理（JDBC 按 operated_at 增量读取 + ADBPG 主键 upsert）
-- 运行方式：每日调度，读取 Asia/Shanghai 前一自然日 operated_at 记录
-- 注意：源表没有 updated_at，按 operated_at 筛选新增记录。
--       后续解除等更新不会因 released_at 被筛选到；物理删除也不处理。
----------------------------------------------------------------------

SET 'parallelism.default' = '1';
SET 'sink.parallelism' = '1';
SET 'table.dml-sync' = 'true';
SET 'pipeline.operator-chaining' = 'true';
SET 'execution.checkpointing.interval' = '5min';
SET 'execution.checkpointing.max-concurrent-checkpoints' = '1';
SET 'execution.checkpointing.timeout' = '30min';
SET 'table.exec.mini-batch.enabled' = 'false';
SET 'restart-strategy.type' = 'fixed-delay';
SET 'restart-strategy.fixed-delay.attempts' = '1';
SET 'restart-strategy.fixed-delay.delay' = '60s';

-- ==============================================
-- 1. PostgreSQL 源表（JDBC 批读）
-- ==============================================
CREATE TEMPORARY TABLE source_risk_no_kyc_alert_suppression (
    id          BIGINT,
    account_id  STRING,
    list_item_id BIGINT,
    expire_at   BIGINT,
    reason      STRING,
    operator    STRING,
    operated_at BIGINT,
    released_by STRING,
    released_at BIGINT
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.PG_DECISION_PROD_HOST}:${secret_values.PG_DECISION_PROD_PORT}/qbitpay_prod_decision?stringtype=unspecified',
    'table-name' = '(SELECT id, account_id, list_item_id, expire_at, reason, operator, operated_at, released_by, released_at FROM public.risk_no_kyc_alert_suppression WHERE operated_at >= (EXTRACT(EPOCH FROM (((CURRENT_TIMESTAMP AT TIME ZONE ''Asia/Shanghai'')::date - 1) AT TIME ZONE ''Asia/Shanghai'')) * 1000)::BIGINT AND operated_at < (EXTRACT(EPOCH FROM (((CURRENT_TIMESTAMP AT TIME ZONE ''Asia/Shanghai'')::date) AT TIME ZONE ''Asia/Shanghai'')) * 1000)::BIGINT) AS risk_no_kyc_alert_suppression_t1',
    'username' = '${secret_values.PG_DECISION_PROD_USER}',
    'password' = '${secret_values.PG_DECISION_PROD_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '1000'
);

-- ==============================================
-- 2. ADBPG ODS 目标表
-- ==============================================
CREATE TEMPORARY TABLE sink_ods_risk_no_kyc_alert_suppression (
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
-- 3. 读取前一自然日 operated_at 记录并按 id upsert
-- ==============================================
INSERT INTO sink_ods_risk_no_kyc_alert_suppression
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
FROM source_risk_no_kyc_alert_suppression;
