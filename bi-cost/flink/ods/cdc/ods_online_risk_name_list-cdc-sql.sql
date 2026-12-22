--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-22
-- 功能：PG 表 public.risk_name_list T+1 增量同步到 ODS.ods_risk_name_list
-- 作业类型：批处理（JDBC 按 updated_at 增量读取 + ADBPG 主键 upsert）
-- 运行方式：每日调度，读取 Asia/Shanghai 前一自然日 updated_at 变更
-- 注意：只 upsert 窗口内的新增/更新记录，不处理源库物理删除。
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
CREATE TEMPORARY TABLE source_risk_name_list (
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
    `source`            STRING
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.PG_DECISION_PROD_HOST}:${secret_values.PG_DECISION_PROD_PORT}/qbitpay_prod_decision?stringtype=unspecified',
    'table-name' = '(SELECT id, name_list_type, dim, value, normalized_value, status, expire_at, note, ext::text AS ext, created_by, created_at, updated_by, updated_at, source FROM public.risk_name_list WHERE updated_at >= (EXTRACT(EPOCH FROM (((CURRENT_TIMESTAMP AT TIME ZONE ''Asia/Shanghai'')::date - 1) AT TIME ZONE ''Asia/Shanghai'')) * 1000)::BIGINT AND updated_at < (EXTRACT(EPOCH FROM (((CURRENT_TIMESTAMP AT TIME ZONE ''Asia/Shanghai'')::date) AT TIME ZONE ''Asia/Shanghai'')) * 1000)::BIGINT) AS risk_name_list_t1',
    'username' = '${secret_values.PG_DECISION_PROD_USER}',
    'password' = '${secret_values.PG_DECISION_PROD_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '1000'
);

-- ==============================================
-- 2. ADBPG ODS 目标表
-- ==============================================
CREATE TEMPORARY TABLE sink_ods_risk_name_list (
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
-- 3. 读取前一自然日更新记录并按 id upsert
-- ==============================================
INSERT INTO sink_ods_risk_name_list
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
FROM source_risk_name_list;
