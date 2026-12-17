-- ============================================================================
-- PD-4178 毛利返现拆分成两套返现模式（Gross IC / Net IC）
-- 执行顺序：1. 先执行本 DDL 脚本 -> 2. 发布 qbit-assets -> 3. 发布 qbitpay_service -> 4. 发布前端
-- ============================================================================

-- 1. 新增账户 RS 毛利返现 Scheme Fee 承担模式配置表
CREATE TABLE IF NOT EXISTS account_rs_scheme_fee_mode (
    id              BIGSERIAL    PRIMARY KEY,
    source_id       VARCHAR(64)  NOT NULL,
    account_id      VARCHAR(64)  NOT NULL,
    fee_type        VARCHAR(64)  NOT NULL,
    scheme_fee_mode VARCHAR(32)  NULL,
    remarks         VARCHAR(255) NULL DEFAULT '',
    create_time     TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    update_time     TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    delete_time     TIMESTAMPTZ  NULL,
    version         INTEGER      NOT NULL DEFAULT 1
);

COMMENT ON TABLE account_rs_scheme_fee_mode IS '账户 RS 毛利返现 Scheme Fee 承担模式配置表';
COMMENT ON COLUMN account_rs_scheme_fee_mode.id IS '主键 ID';
COMMENT ON COLUMN account_rs_scheme_fee_mode.source_id IS '关联的费率组第一阶梯 accountFee.id（无物理外键）';
COMMENT ON COLUMN account_rs_scheme_fee_mode.account_id IS '冗余账户 ID，用于审计与排查';
COMMENT ON COLUMN account_rs_scheme_fee_mode.fee_type IS '冗余费率类型（QuantumCardQIRSProfitCashBack / QuantumCardBZRSProfitCashBack）';
COMMENT ON COLUMN account_rs_scheme_fee_mode.scheme_fee_mode IS 'Scheme Fee 承担模式：GROSS_IC（全额承担）/ NET_IC（按比例分摊），为空按 NET_IC 兜底';
COMMENT ON COLUMN account_rs_scheme_fee_mode.remarks IS '备注';
COMMENT ON COLUMN account_rs_scheme_fee_mode.create_time IS '创建时间';
COMMENT ON COLUMN account_rs_scheme_fee_mode.update_time IS '更新时间';
COMMENT ON COLUMN account_rs_scheme_fee_mode.delete_time IS '软删除时间';
COMMENT ON COLUMN account_rs_scheme_fee_mode.version IS '乐观锁版本号';

CREATE UNIQUE INDEX IF NOT EXISTS uk_account_rs_scheme_fee_mode_source_id
    ON account_rs_scheme_fee_mode (source_id)
    WHERE delete_time IS NULL;

CREATE INDEX IF NOT EXISTS idx_account_rs_scheme_fee_mode_account_fee
    ON account_rs_scheme_fee_mode (account_id, fee_type)
    WHERE delete_time IS NULL;

-- 2. 返现表新增 RS 模式快照字段（历史为空按 NET_IC 解释，不回写历史数据）
ALTER TABLE cash_back_bonuses
    ADD COLUMN IF NOT EXISTS scheme_fee_mode VARCHAR(32) NULL;

COMMENT ON COLUMN cash_back_bonuses.scheme_fee_mode IS 'RS 毛利返现计算时的 Scheme Fee 承担模式快照：GROSS_IC / NET_IC（历史为空按 NET_IC 解释）';
