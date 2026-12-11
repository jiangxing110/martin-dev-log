--********************************************************************--
-- Author:         Codex
-- Created Time:   2026-12-11
-- Updated Time:   2026-12-11 10:57:30
-- Description:    QI Apple Pay 月度成本与季度活跃卡成本输入表
-- Notes:
--   1. 字段对齐 dws_qi_card_finance_daily_v2_p 特殊成本行所需列。
--   2. report_date 按月初标记；special_fee_type 用于区分成本项目。
--********************************************************************--

CREATE TABLE IF NOT EXISTS ods.ods_qi_apple_cost_history (
    id BIGINT NOT NULL,
    report_date DATE NOT NULL,
    account_id VARCHAR(36) NOT NULL,
    version INT DEFAULT 1,
    remarks VARCHAR(255),
    create_time TIMESTAMP(6) NOT NULL DEFAULT now(),
    update_time TIMESTAMP(6) NOT NULL DEFAULT now(),
    delete_time TIMESTAMP(6),
    sale_id VARCHAR(64),
    am_id VARCHAR(64),
    cost_fixed_fee NUMERIC(20, 4) NOT NULL DEFAULT 0,
    special_fee_type VARCHAR(64) NOT NULL,
    CONSTRAINT pk_ods_qi_apple_cost_history PRIMARY KEY (id, report_date),
    CONSTRAINT ck_ods_qi_apple_cost_history_type CHECK (special_fee_type IN (
        'APPLE_PAY_NET_CONSUMPTION_COST',
        'APPLE_ACTIVE_CARD_COST'
    ))
);

COMMENT ON TABLE ods.ods_qi_apple_cost_history IS 'QI Apple Pay 月度成本及季度活跃卡特殊费用输入表';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.id IS '特殊成本行唯一标识';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.report_date IS '成本期间标记日期，按月份首日存储';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.account_id IS '账户ID';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.version IS '版本号';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.remarks IS '数据说明';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.create_time IS '记录创建时间';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.update_time IS '记录更新时间';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.delete_time IS '逻辑删除时间';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.sale_id IS '销售ID，由 Excel BD 姓名映射 public.user.id';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.am_id IS 'AM ID，由账户销售关系映射';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.cost_fixed_fee IS '特殊成本金额，沿用 QI DWS 字段';
COMMENT ON COLUMN ods.ods_qi_apple_cost_history.special_fee_type IS '特殊成本类型';
