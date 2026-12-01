-- ============================================================================
-- 合作伙伴三期（PD-3200）interlace_partner_service 数据库变更脚本（PostgreSQL）
-- 规范：无物理外键、逻辑删除 delete_time IS NULL、完整中文 COMMENT、金额 NUMERIC
-- ============================================================================

-- 1. 月度佣金主表新增返现分佣金额列
ALTER TABLE partner_monthly_commission
    ADD COLUMN IF NOT EXISTS cashback_commission NUMERIC(36, 18) NOT NULL DEFAULT 0;

COMMENT ON COLUMN partner_monthly_commission.cashback_commission IS '当月返现分佣实返总额（USD，底价加价已做 max(0, ΣD) 封底）';

-- 2. 合伙人月度返现分佣渠道汇总表（接收 Assets 推送，支撑客户端按月汇总与汇总构成页）
CREATE TABLE IF NOT EXISTS partner_monthly_cashback_summary (
    id                              BIGSERIAL       PRIMARY KEY,
    monthly_commission_id           BIGINT          NOT NULL,
    settlement_month                DATE            NOT NULL,
    source_detail_id                VARCHAR(128)    NOT NULL,
    partner_account_id              VARCHAR(64)     NOT NULL,
    commission_mode                 VARCHAR(32)     NOT NULL,
    channel                         VARCHAR(16)     NOT NULL,
    channel_display_name            VARCHAR(32)     NOT NULL,
    providers_json                  TEXT,
    cashback_type                   VARCHAR(16)     NOT NULL,
    config_id                       BIGINT,
    customer_count                  INTEGER         NOT NULL DEFAULT 0,
    total_base_amount               NUMERIC(36, 18) NOT NULL DEFAULT 0,
    threshold_amount                NUMERIC(36, 18) NOT NULL DEFAULT 0,
    is_threshold_met                BOOLEAN         NOT NULL DEFAULT FALSE,
    hit_tier_lower_bound            NUMERIC(36, 18),
    hit_tier_upper_bound            NUMERIC(36, 18),
    partner_cashback_rate           NUMERIC(18, 8)  NOT NULL DEFAULT 0,
    partner_gross_cashback_amount   NUMERIC(36, 18) NOT NULL DEFAULT 0,
    customer_cashback_total_amount  NUMERIC(36, 18) NOT NULL DEFAULT 0,
    net_diff_amount                 NUMERIC(36, 18) NOT NULL DEFAULT 0,
    actual_cashback_amount          NUMERIC(36, 18) NOT NULL DEFAULT 0,
    source_batch_no                 VARCHAR(64),
    version                         INTEGER         NOT NULL DEFAULT 1,
    create_time                     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    update_time                     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    delete_time                     TIMESTAMP
);

CREATE UNIQUE INDEX IF NOT EXISTS uk_pmcs_partner_month_mode_ch_type
    ON partner_monthly_cashback_summary (partner_account_id, settlement_month, commission_mode, channel, cashback_type)
    WHERE delete_time IS NULL;
CREATE INDEX IF NOT EXISTS idx_pmcs_monthly_commission_id
    ON partner_monthly_cashback_summary (monthly_commission_id)
    WHERE delete_time IS NULL;

COMMENT ON TABLE partner_monthly_cashback_summary IS '合作伙伴月度返现分佣渠道汇总表（支撑按月汇总结算、汇总构成页及Excel底部汇总区）';
COMMENT ON COLUMN partner_monthly_cashback_summary.id IS '主键ID';
COMMENT ON COLUMN partner_monthly_cashback_summary.monthly_commission_id IS '关联月度佣金主表 partner_monthly_commission.id';
COMMENT ON COLUMN partner_monthly_cashback_summary.settlement_month IS '结算月份（月初日期，如2026-11-01）';
COMMENT ON COLUMN partner_monthly_cashback_summary.source_detail_id IS 'Assets推送的来源汇总唯一ID（用于幂等去重）';
COMMENT ON COLUMN partner_monthly_cashback_summary.partner_account_id IS '合伙人账户ID';
COMMENT ON COLUMN partner_monthly_cashback_summary.commission_mode IS '佣金方式：FlexibleMarkup-弹性加价（独立返现），BasePriceMarkup-底价加价（差额返现）';
COMMENT ON COLUMN partner_monthly_cashback_summary.channel IS '根据Assets推送的底层providers映射出的渠道编码：IQ / BZ / BB';
COMMENT ON COLUMN partner_monthly_cashback_summary.channel_display_name IS '前端与Excel展示的渠道BIN名称：IQ BIN / BZ BIN / BB BIN';
COMMENT ON COLUMN partner_monthly_cashback_summary.providers_json IS 'Assets推送的底层Provider名称列表JSON（如["QbitIssuingCardRecharge49387576"]）';
COMMENT ON COLUMN partner_monthly_cashback_summary.cashback_type IS '返现类型：NR-量子卡消费返现，RS-量子卡毛利返现';
COMMENT ON COLUMN partner_monthly_cashback_summary.config_id IS '命中的合作伙伴返现配置ID';
COMMENT ON COLUMN partner_monthly_cashback_summary.customer_count IS '统计时配置了该返现的已过KYC客户去重数';
COMMENT ON COLUMN partner_monthly_cashback_summary.total_base_amount IS '名下客户汇总基数（USD）：NR为净消费合计，RS为毛利值合计';
COMMENT ON COLUMN partner_monthly_cashback_summary.threshold_amount IS '合作伙伴返现门槛金额T（USD）';
COMMENT ON COLUMN partner_monthly_cashback_summary.is_threshold_met IS '是否达标且命中返现阶梯参与返现';
COMMENT ON COLUMN partner_monthly_cashback_summary.hit_tier_lower_bound IS '命中梯度下限金额（USD）';
COMMENT ON COLUMN partner_monthly_cashback_summary.hit_tier_upper_bound IS '命中梯度上限金额（USD，空表示无上限）';
COMMENT ON COLUMN partner_monthly_cashback_summary.partner_cashback_rate IS '命中返现比例（小数）';
COMMENT ON COLUMN partner_monthly_cashback_summary.partner_gross_cashback_amount IS '合作伙伴应返金额A（USD）';
COMMENT ON COLUMN partner_monthly_cashback_summary.customer_cashback_total_amount IS '客户返现合计ΣR（USD）';
COMMENT ON COLUMN partner_monthly_cashback_summary.net_diff_amount IS '渠道净差额D（USD）：底价为A-ΣR，弹性等于A';
COMMENT ON COLUMN partner_monthly_cashback_summary.actual_cashback_amount IS '渠道实返归属金额（USD）';
COMMENT ON COLUMN partner_monthly_cashback_summary.source_batch_no IS '来源批次号';
COMMENT ON COLUMN partner_monthly_cashback_summary.version IS '乐观锁版本号';
COMMENT ON COLUMN partner_monthly_cashback_summary.create_time IS '创建时间';
COMMENT ON COLUMN partner_monthly_cashback_summary.update_time IS '更新时间';
COMMENT ON COLUMN partner_monthly_cashback_summary.delete_time IS '逻辑删除时间，NULL表示未删除';

-- 3. 合伙人月度返现分佣客户贡献明细表（支撑客户端客户返现页签与Excel返现明细Sheet）
CREATE TABLE IF NOT EXISTS partner_monthly_cashback_detail (
    id                              BIGSERIAL       PRIMARY KEY,
    monthly_commission_id           BIGINT          NOT NULL,
    cashback_summary_id             BIGINT          NOT NULL,
    settlement_month                DATE            NOT NULL,
    source_detail_id                VARCHAR(128)    NOT NULL,
    partner_account_id              VARCHAR(64)     NOT NULL,
    customer_account_id             VARCHAR(64)     NOT NULL,
    customer_name                   VARCHAR(255),
    commission_mode                 VARCHAR(32)     NOT NULL,
    channel                         VARCHAR(16)     NOT NULL,
    channel_display_name            VARCHAR(32)     NOT NULL,
    providers_json                  TEXT,
    cashback_type                   VARCHAR(16)     NOT NULL,
    purchase_amount                 NUMERIC(36, 18) NOT NULL DEFAULT 0,
    refund_amount                   NUMERIC(36, 18) NOT NULL DEFAULT 0,
    reversal_amount                 NUMERIC(36, 18) NOT NULL DEFAULT 0,
    net_consume_amount              NUMERIC(36, 18) NOT NULL DEFAULT 0,
    scheme_fee                      NUMERIC(36, 18) NOT NULL DEFAULT 0,
    gross_profit_amount             NUMERIC(36, 18) NOT NULL DEFAULT 0,
    customer_cashback_amount        NUMERIC(36, 18) NOT NULL DEFAULT 0,
    partner_allocated_cashback      NUMERIC(36, 18) NOT NULL DEFAULT 0,
    source_batch_no                 VARCHAR(64),
    version                         INTEGER         NOT NULL DEFAULT 1,
    create_time                     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    update_time                     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    delete_time                     TIMESTAMP
);

CREATE UNIQUE INDEX IF NOT EXISTS uk_pmcd_partner_month_mode_ch_type_acc
    ON partner_monthly_cashback_detail (partner_account_id, settlement_month, commission_mode, channel, cashback_type, customer_account_id)
    WHERE delete_time IS NULL;
CREATE INDEX IF NOT EXISTS idx_pmcd_monthly_commission_id
    ON partner_monthly_cashback_detail (monthly_commission_id)
    WHERE delete_time IS NULL;
CREATE INDEX IF NOT EXISTS idx_pmcd_summary_id
    ON partner_monthly_cashback_detail (cashback_summary_id)
    WHERE delete_time IS NULL;

COMMENT ON TABLE partner_monthly_cashback_detail IS '合作伙伴月度返现分佣客户贡献明细表（支撑客户维度贡献展示及Excel返现明细Sheet）';
COMMENT ON COLUMN partner_monthly_cashback_detail.id IS '主键ID';
COMMENT ON COLUMN partner_monthly_cashback_detail.monthly_commission_id IS '关联月度佣金主表 partner_monthly_commission.id';
COMMENT ON COLUMN partner_monthly_cashback_detail.cashback_summary_id IS '关联渠道汇总表 partner_monthly_cashback_summary.id';
COMMENT ON COLUMN partner_monthly_cashback_detail.settlement_month IS '结算月份（月初日期，如2026-11-01）';
COMMENT ON COLUMN partner_monthly_cashback_detail.source_detail_id IS 'Assets推送的来源客户明细唯一ID';
COMMENT ON COLUMN partner_monthly_cashback_detail.partner_account_id IS '合伙人账户ID';
COMMENT ON COLUMN partner_monthly_cashback_detail.customer_account_id IS '推荐客户账户ID';
COMMENT ON COLUMN partner_monthly_cashback_detail.customer_name IS '客户名称快照（由Assets推送带入，跨库展示用）';
COMMENT ON COLUMN partner_monthly_cashback_detail.commission_mode IS '佣金方式：FlexibleMarkup / BasePriceMarkup';
COMMENT ON COLUMN partner_monthly_cashback_detail.channel IS '根据底层providers映射出的渠道编码：IQ / BZ / BB';
COMMENT ON COLUMN partner_monthly_cashback_detail.channel_display_name IS '渠道BIN展示名：IQ BIN / BZ BIN / BB BIN';
COMMENT ON COLUMN partner_monthly_cashback_detail.providers_json IS 'Assets推送的底层Provider名称列表JSON';
COMMENT ON COLUMN partner_monthly_cashback_detail.cashback_type IS '返现类型：NR / RS';
COMMENT ON COLUMN partner_monthly_cashback_detail.purchase_amount IS '客户当月消费总金额（USD）';
COMMENT ON COLUMN partner_monthly_cashback_detail.refund_amount IS '客户当月退款总金额（USD）';
COMMENT ON COLUMN partner_monthly_cashback_detail.reversal_amount IS '客户当月撤销总金额（USD）';
COMMENT ON COLUMN partner_monthly_cashback_detail.net_consume_amount IS '客户当月未扣门槛真实净消费C_i（USD）';
COMMENT ON COLUMN partner_monthly_cashback_detail.scheme_fee IS '客户当月RS Scheme Fee（USD）';
COMMENT ON COLUMN partner_monthly_cashback_detail.gross_profit_amount IS '客户当月RS毛利值M_i（USD）';
COMMENT ON COLUMN partner_monthly_cashback_detail.customer_cashback_amount IS '客户当月最终返现金额R_i（USD）';
COMMENT ON COLUMN partner_monthly_cashback_detail.partner_allocated_cashback IS '客户分摊返现金额（USD，汇总口径下为0）';
COMMENT ON COLUMN partner_monthly_cashback_detail.source_batch_no IS '来源批次号';
COMMENT ON COLUMN partner_monthly_cashback_detail.version IS '乐观锁版本号';
COMMENT ON COLUMN partner_monthly_cashback_detail.create_time IS '创建时间';
COMMENT ON COLUMN partner_monthly_cashback_detail.update_time IS '更新时间';
COMMENT ON COLUMN partner_monthly_cashback_detail.delete_time IS '逻辑删除时间，NULL表示未删除';
