-- ============================================================
-- no-KYC 名单匹配数仓中间表（ADB PG / PostgreSQL 兼容）
-- 注意：本脚本会先删除并重建两张表及任务序列，重复执行会清空已有任务和命中数据。
-- 说明：
--   1. dws.dws_no_kyc_match_task：任务执行记录（数仓跑批脚本写入，xxl-job 只读）
--   2. dws.dws_no_kyc_match_hit ：原始命中证据记录（保留全部证据行，不聚合；xxl-job 同步时用聚合 SQL 查询）
-- ============================================================


CREATE SCHEMA IF NOT EXISTS dws;

DROP TABLE IF EXISTS dws.dws_no_kyc_match_hit;
DROP TABLE IF EXISTS dws.dws_no_kyc_match_task;
DROP SEQUENCE IF EXISTS dws.dws_no_kyc_match_task_seq;

CREATE SEQUENCE dws.dws_no_kyc_match_task_seq START 1;

-- ------------------------------------------------------------
-- 1. 任务执行记录表
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dws.dws_no_kyc_match_task (
    task_id       VARCHAR(64)  NOT NULL,
    trigger_scene VARCHAR(32)  NOT NULL DEFAULT 'FULL_SCAN',
    trigger_cause VARCHAR(500),
    scope         VARCHAR(255),
    status        VARCHAR(16)  NOT NULL,
    progress      INT          NOT NULL DEFAULT 0,
    matched_rows  INT          NOT NULL DEFAULT 0,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    finished_at   TIMESTAMPTZ,
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT pk_dws_no_kyc_match_task PRIMARY KEY (task_id),
    CONSTRAINT ck_dws_no_kyc_match_task_status CHECK (status IN ('RUNNING', 'DONE', 'FAILED')),
    CONSTRAINT ck_dws_no_kyc_match_task_progress CHECK (progress BETWEEN 0 AND 100)
)
DISTRIBUTED BY (task_id);

COMMENT ON TABLE  dws.dws_no_kyc_match_task                  IS 'no-KYC 名单全量匹配任务执行记录（数仓跑批任务表）';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.task_id          IS '任务唯一 ID（同步到风控库 risk_no_kyc_scan_task.external_task_id，同时作为 risk_no_kyc_alert.trigger_batch_id）';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.trigger_scene    IS '触发场景，当前固定 FULL_SCAN';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.trigger_cause    IS '触发原因（每日全量匹配 / 合规临时撞库等）';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.scope            IS '扫描范围说明（如：全量存量客户）';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.status           IS '任务状态：RUNNING / DONE / FAILED';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.progress         IS '进度 0-100';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.matched_rows     IS '本任务写入命中中间表的原始证据行数（仅数仓参考）';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.created_at       IS '任务创建/开始时间';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.finished_at      IS '任务完成时间（DONE/FAILED）';
COMMENT ON COLUMN dws.dws_no_kyc_match_task.updated_at       IS '最后更新时间';

CREATE INDEX IF NOT EXISTS idx_dws_no_kyc_match_task_created
    ON dws.dws_no_kyc_match_task (created_at DESC);

-- ------------------------------------------------------------
-- 2. 命中证据记录表
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dws.dws_no_kyc_match_hit (
    id              BIGSERIAL    PRIMARY KEY,
    task_id         VARCHAR(64)  NOT NULL,
    account_id      VARCHAR(64)  NOT NULL,
    customer_name   VARCHAR(255),
    list_item_id    BIGINT       NOT NULL,
    hit_field       VARCHAR(16)  NOT NULL,
    hit_value       VARCHAR(500) NOT NULL,
    customer_source VARCHAR(128) NOT NULL,
    customer_value  TEXT         NOT NULL,
    extra           VARCHAR(500),
    hit_at          TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT ck_dws_no_kyc_match_hit_field CHECK (hit_field IN ('DOMAIN', 'EMAIL', 'BRAND'))
);

COMMENT ON TABLE  dws.dws_no_kyc_match_hit                 IS 'no-KYC 名单匹配原始命中证据记录（按证据行保留，同步时在 DW 聚合查询）';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.task_id         IS '所属任务 ID，对应 dws.dws_no_kyc_match_task.task_id';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.account_id      IS '客户账户 ID（account.id::text）';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.customer_name   IS '客户名称快照（account.verifiedName 优先，空则 verifiedNameEn）';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.list_item_id    IS '命中的名单条目 ID（risk_name_list.id）';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.hit_field       IS '命中名单条目类型：DOMAIN / EMAIL / BRAND';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.hit_value       IS '名单条目 normalized_value';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.customer_source IS '客户侧证据来源（表名.字段名）';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.customer_value  IS '客户侧业务原始值（仅 btrim）';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.extra           IS '辅助排查信息（如 KYB businessType/key、source_type 等，不写风控库）';
COMMENT ON COLUMN dws.dws_no_kyc_match_hit.hit_at          IS '命中记录写入时间';

CREATE INDEX IF NOT EXISTS idx_dws_no_kyc_match_hit_task
    ON dws.dws_no_kyc_match_hit (task_id);
CREATE INDEX IF NOT EXISTS idx_dws_no_kyc_match_hit_task_account
    ON dws.dws_no_kyc_match_hit (task_id, account_id, list_item_id);
