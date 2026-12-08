-- ============================================================================
-- 合作伙伴三期（PD-3200）返现分佣 PostgreSQL 建表脚本（含初始化数据）
-- 规范：无物理外键、逻辑删除 delete_time IS NULL、完整中文 COMMENT、对齐 BaseV4
-- ============================================================================

-- 1. 合作伙伴及客户返现分佣生效配置主表（多版本，阶梯详情存于 partner_cashback_config_detail）
DROP TABLE IF EXISTS partner_cashback_config;
CREATE TABLE partner_cashback_config (
    id                  BIGINT         PRIMARY KEY,
    config_scope        VARCHAR(16)    NOT NULL,
    partner_id          VARCHAR(64)    NOT NULL,
    account_id          VARCHAR(64),
    commission_mode     VARCHAR(32)    NOT NULL,
    channel             VARCHAR(16)    NOT NULL,
    cashback_type       VARCHAR(16)    NOT NULL,
    has_threshold       BOOLEAN        NOT NULL DEFAULT FALSE,
    threshold_amount    NUMERIC(20, 4) NOT NULL DEFAULT 0,
    effective_month     VARCHAR(7)     NOT NULL,
    expire_month        VARCHAR(7),
    effective_time      TIMESTAMP      NOT NULL,
    expiration_time     TIMESTAMP      NOT NULL,
    status              VARCHAR(16)    NOT NULL DEFAULT 'ACTIVE',
    approval_id         BIGINT,
    remarks             VARCHAR(500),
    version             INTEGER        NOT NULL DEFAULT 1,
    create_time         TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    update_time         TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    delete_time         TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_pcc_partner_scope_mode
    ON partner_cashback_config (partner_id, config_scope, commission_mode)
    WHERE delete_time IS NULL;
CREATE INDEX IF NOT EXISTS idx_pcc_account_channel
    ON partner_cashback_config (account_id, channel, cashback_type)
    WHERE delete_time IS NULL AND account_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_pcc_effective_month
    ON partner_cashback_config (partner_id, channel, cashback_type, effective_month)
    WHERE delete_time IS NULL;

COMMENT ON TABLE partner_cashback_config IS '合作伙伴及客户返现分佣生效配置主表（多版本，审核通过后写入，阶梯区间存于 partner_cashback_config_detail）';
COMMENT ON COLUMN partner_cashback_config.id IS '主键ID，采用雪花算法生成';
COMMENT ON COLUMN partner_cashback_config.config_scope IS '配置维度：PARTNER-合作伙伴自身返现配置（不写accountFee），CUSTOMER-合作伙伴名下客户合同返点配置（终审通过同步写入accountFee）';
COMMENT ON COLUMN partner_cashback_config.partner_id IS '合作伙伴账户ID，对应 account.id';
COMMENT ON COLUMN partner_cashback_config.account_id IS '客户账户ID，对应 account.id；config_scope=PARTNER 时必须为 NULL，config_scope=CUSTOMER 时必填且该客户必须已通过KYC';
COMMENT ON COLUMN partner_cashback_config.commission_mode IS '所属佣金方式：FlexibleMarkup-弹性加价（适用Referral Partner/Sales Agent，独立返现），BasePriceMarkup-底价加价（适用White Label，差额返现）';
COMMENT ON COLUMN partner_cashback_config.channel IS '量子卡渠道编码：IQ（对应底层QI）、BZ（对应底层I2C）、BB（对应底层BB，仅支持NR）';
COMMENT ON COLUMN partner_cashback_config.cashback_type IS '返现类型：NR-量子卡消费返现（按净消费计算），RS-量子卡毛利返现（按净交换费毛利计算，BB渠道禁止配置）';
COMMENT ON COLUMN partner_cashback_config.has_threshold IS '是否启用返现门槛：true-有门槛（当月基数达到threshold_amount才返，按超额部分计算），false-无门槛（threshold_amount固定为0）';
COMMENT ON COLUMN partner_cashback_config.threshold_amount IS '返现门槛金额，单位USD，精度4位小数；无门槛时固定为0，有门槛时必须大于0';
COMMENT ON COLUMN partner_cashback_config.effective_month IS '本版本生效起始账单月（格式YYYY-MM，闭区间包含），由审批通过后的次账单月决定，用于防止历史已出账月份被新费率误重算';
COMMENT ON COLUMN partner_cashback_config.expire_month IS '本版本被新版本替换后的截止账单月（格式YYYY-MM，闭区间包含）；为NULL表示尚未被新版本替换（当前最新生效版本）';
COMMENT ON COLUMN partner_cashback_config.effective_time IS '业务合同有效期开始时间，客户维度同步至 accountFee.startTime';
COMMENT ON COLUMN partner_cashback_config.expiration_time IS '业务合同有效期结束时间（默认自生效起1年，可编辑），客户维度同步至 accountFee.endTime';
COMMENT ON COLUMN partner_cashback_config.status IS '版本生命周期状态：PENDING-待审批版本（不生效、不参与算佣），ACTIVE-当前生效版本，REPLACED-已被新版本替代（仍保留供历史账单月查询）';
COMMENT ON COLUMN partner_cashback_config.approval_id IS '触发本次生效的统一佣金审核单ID，用于审批追溯与审计对账';
COMMENT ON COLUMN partner_cashback_config.remarks IS '配置备注信息';
COMMENT ON COLUMN partner_cashback_config.version IS '配置递增版本号/乐观锁版本号，从1开始';
COMMENT ON COLUMN partner_cashback_config.create_time IS '记录创建时间';
COMMENT ON COLUMN partner_cashback_config.update_time IS '记录最后更新时间';
COMMENT ON COLUMN partner_cashback_config.delete_time IS '逻辑删除时间，NULL表示未删除';

-- 1.1 合作伙伴及客户返现配置阶梯详情子表（对齐 partner_gross_margin_config_detail 模式）
DROP TABLE IF EXISTS partner_cashback_config_detail;
CREATE TABLE partner_cashback_config_detail (
    id                  BIGINT         PRIMARY KEY,
    config_id           BIGINT         NOT NULL,
    ladder_min_amount   NUMERIC(20, 4) NOT NULL,
    ladder_max_amount   NUMERIC(20, 4),
    rate_value          NUMERIC(10, 6) NOT NULL,
    remarks             VARCHAR(500),
    version             INTEGER        NOT NULL DEFAULT 1,
    create_time         TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    update_time         TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    delete_time         TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_pccd_config_id
    ON partner_cashback_config_detail (config_id, ladder_min_amount)
    WHERE delete_time IS NULL;

COMMENT ON TABLE partner_cashback_config_detail IS '合作伙伴及客户返现配置阶梯详情表（关联 partner_cashback_config，按左闭右开区间配置梯度）';
COMMENT ON COLUMN partner_cashback_config_detail.id IS '主键ID，采用雪花算法生成';
COMMENT ON COLUMN partner_cashback_config_detail.config_id IS '关联返现配置主表 partner_cashback_config.id';
COMMENT ON COLUMN partner_cashback_config_detail.ladder_min_amount IS '阶梯最小金额（USD，闭区间包含）';
COMMENT ON COLUMN partner_cashback_config_detail.ladder_max_amount IS '阶梯最大金额（USD，开区间不包含；NULL表示无上限）';
COMMENT ON COLUMN partner_cashback_config_detail.rate_value IS '该阶梯对应的返现比例（小数，如0.002表示0.2%、0.70表示70%）';
COMMENT ON COLUMN partner_cashback_config_detail.remarks IS '备注信息';
COMMENT ON COLUMN partner_cashback_config_detail.version IS '乐观锁版本号';
COMMENT ON COLUMN partner_cashback_config_detail.create_time IS '记录创建时间';
COMMENT ON COLUMN partner_cashback_config_detail.update_time IS '记录最后更新时间';
COMMENT ON COLUMN partner_cashback_config_detail.delete_time IS '逻辑删除时间，NULL表示未删除';

-- 2. 合伙人月度返现分佣渠道汇总快照表
DROP TABLE IF EXISTS partner_cashback_commission_summary;
CREATE TABLE partner_cashback_commission_summary (
    id                              BIGINT         PRIMARY KEY,
    settlement_month                DATE           NOT NULL,
    partner_id                      VARCHAR(64)    NOT NULL,
    commission_mode                 VARCHAR(32)    NOT NULL,
    channel                         VARCHAR(16)    NOT NULL,
    cashback_type                   VARCHAR(16)    NOT NULL,
    config_id                       BIGINT,
    customer_count                  INTEGER        NOT NULL DEFAULT 0,
    total_base_amount               NUMERIC(24, 6) NOT NULL DEFAULT 0,
    threshold_amount                NUMERIC(20, 4) NOT NULL DEFAULT 0,
    is_threshold_met                BOOLEAN        NOT NULL DEFAULT FALSE,
    hit_tier_lower_bound            NUMERIC(20, 4),
    hit_tier_upper_bound            NUMERIC(20, 4),
    partner_cashback_rate           NUMERIC(12, 6) NOT NULL DEFAULT 0,
    partner_gross_cashback_amount   NUMERIC(24, 6) NOT NULL DEFAULT 0,
    customer_cashback_total_amount  NUMERIC(24, 6) NOT NULL DEFAULT 0,
    net_diff_amount                 NUMERIC(24, 6) NOT NULL DEFAULT 0,
    actual_cashback_amount          NUMERIC(24, 6) NOT NULL DEFAULT 0,
    source_batch_no                 VARCHAR(64),
    remarks                         VARCHAR(500),
    version                         INTEGER        NOT NULL DEFAULT 1,
    create_time                     TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    update_time                     TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    delete_time                     TIMESTAMP
);

CREATE UNIQUE INDEX IF NOT EXISTS uk_pccs_partner_month_mode_ch_type
    ON partner_cashback_commission_summary (partner_id, settlement_month, commission_mode, channel, cashback_type)
    WHERE delete_time IS NULL;

COMMENT ON TABLE partner_cashback_commission_summary IS '合伙人月度返现分佣渠道汇总快照表（按合伙人×佣金方式×渠道×返现类型汇总，同月单份有效数据）';
COMMENT ON COLUMN partner_cashback_commission_summary.id IS '主键ID，采用雪花算法生成';
COMMENT ON COLUMN partner_cashback_commission_summary.settlement_month IS '结算月份，固定存该月第一天日期（如2026-11-01），与毛利分佣/月度佣金主表对齐';
COMMENT ON COLUMN partner_cashback_commission_summary.partner_id IS '合作伙伴账户ID，对应 account.id（推送时由 account 表批量补齐名称、类型、展示ID，本表不冗余）';
COMMENT ON COLUMN partner_cashback_commission_summary.commission_mode IS '佣金方式：FlexibleMarkup-弹性加价（独立返现），BasePriceMarkup-底价加价（差额返现）';
COMMENT ON COLUMN partner_cashback_commission_summary.channel IS '量子卡渠道编码：IQ（前端展示 IQ BIN）、BZ（前端展示 BZ BIN）、BB（前端展示 BB BIN）';
COMMENT ON COLUMN partner_cashback_commission_summary.cashback_type IS '返现类型：NR-量子卡消费返现，RS-量子卡毛利返现';
COMMENT ON COLUMN partner_cashback_commission_summary.config_id IS '本次计算命中的合作伙伴配置ID，关联 partner_cashback_config.id（未命中或配置过期时为NULL）';
COMMENT ON COLUMN partner_cashback_commission_summary.customer_count IS '统计时该合作伙伴名下已过KYC且配置了该渠道×返现类型返现的客户去重数量（含当月无交易但已配置该返现的客户），供客户端按月汇总页展示';
COMMENT ON COLUMN partner_cashback_commission_summary.total_base_amount IS '名下参与汇总客户的当月基数合计（USD）：NR时为净消费合计ΣC，RS时为毛利值合计ΣM';
COMMENT ON COLUMN partner_cashback_commission_summary.threshold_amount IS '本次计算采用的合作伙伴返现门槛金额T（USD），无门槛时为0';
COMMENT ON COLUMN partner_cashback_commission_summary.is_threshold_met IS '是否达标并命中返现阶梯参与返现：true-已达门槛且命中有效阶梯参与返现计算，false-未达标或未命中阶梯不参与返现';
COMMENT ON COLUMN partner_cashback_commission_summary.hit_tier_lower_bound IS '命中的合作伙伴梯度下限金额（USD，含），未达标或未命中梯度时为NULL';
COMMENT ON COLUMN partner_cashback_commission_summary.hit_tier_upper_bound IS '命中的合作伙伴梯度上限金额（USD，不含），最高档无上限或未达标时为NULL';
COMMENT ON COLUMN partner_cashback_commission_summary.partner_cashback_rate IS '命中的合作伙伴返现比例（小数，如0.003表示0.3%），未达标时为0';
COMMENT ON COLUMN partner_cashback_commission_summary.partner_gross_cashback_amount IS '合作伙伴当月该渠道应返金额A = (total_base_amount - threshold_amount) * partner_cashback_rate（USD），未达标为0';
COMMENT ON COLUMN partner_cashback_commission_summary.customer_cashback_total_amount IS '名下客户当月该渠道实际返现合计ΣR（USD），读取自cash_back_bonuses；仅底价加价用于差额扣减，弹性加价可留作对账参考';
COMMENT ON COLUMN partner_cashback_commission_summary.net_diff_amount IS '渠道净差额D（USD）：底价加价模式为 A - ΣR（允许为负，参与跨渠道汇总抵扣）；弹性加价模式等于 A';
COMMENT ON COLUMN partner_cashback_commission_summary.actual_cashback_amount IS '该渠道实返金额（USD）：弹性加价模式等于A；底价加价模式在月度总实返=max(0, ΣD)口径下用于渠道级核对展示';
COMMENT ON COLUMN partner_cashback_commission_summary.source_batch_no IS '关联的月度佣金推送批次号，与 PartnerMonthlyCommissionCalculationJob 保持一致';
COMMENT ON COLUMN partner_cashback_commission_summary.remarks IS '备注信息';
COMMENT ON COLUMN partner_cashback_commission_summary.version IS '计算重算版本号/乐观锁版本号，同月重算时递增';
COMMENT ON COLUMN partner_cashback_commission_summary.create_time IS '记录创建时间';
COMMENT ON COLUMN partner_cashback_commission_summary.update_time IS '记录最后更新时间';
COMMENT ON COLUMN partner_cashback_commission_summary.delete_time IS '逻辑删除时间，NULL表示未删除';

-- 3. 合伙人月度返现分佣客户贡献明细快照表
DROP TABLE IF EXISTS partner_cashback_commission_detail;
CREATE TABLE partner_cashback_commission_detail (
    id                              BIGINT         PRIMARY KEY,
    summary_id                      BIGINT         NOT NULL,
    settlement_month                DATE           NOT NULL,
    partner_id                      VARCHAR(64)    NOT NULL,
    account_id                      VARCHAR(64)    NOT NULL,
    commission_mode                 VARCHAR(32)    NOT NULL,
    channel                         VARCHAR(16)    NOT NULL,
    cashback_type                   VARCHAR(16)    NOT NULL,
    purchase_amount                 NUMERIC(24, 6) NOT NULL DEFAULT 0,
    purchase_fail_amount            NUMERIC(24, 6) NOT NULL DEFAULT 0,
    refund_amount                   NUMERIC(24, 6) NOT NULL DEFAULT 0,
    reversal_amount                 NUMERIC(24, 6) NOT NULL DEFAULT 0,
    net_consume_amount              NUMERIC(24, 6) NOT NULL DEFAULT 0,
    channel_rate                    NUMERIC(12, 6) NOT NULL DEFAULT 1,
    scheme_fee                      NUMERIC(24, 6) NOT NULL DEFAULT 0,
    gross_profit_amount             NUMERIC(24, 6) NOT NULL DEFAULT 0,
    customer_cashback_bonus_id      BIGINT,
    customer_cashback_amount        NUMERIC(24, 6) NOT NULL DEFAULT 0,
    partner_allocated_cashback      NUMERIC(24, 6) NOT NULL DEFAULT 0,
    source_batch_no                 VARCHAR(64),
    remarks                         VARCHAR(500),
    version                         INTEGER        NOT NULL DEFAULT 1,
    create_time                     TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    update_time                     TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    delete_time                     TIMESTAMP
);

CREATE UNIQUE INDEX IF NOT EXISTS uk_pccd_partner_month_mode_ch_type_acc
    ON partner_cashback_commission_detail (partner_id, settlement_month, commission_mode, channel, cashback_type, account_id)
    WHERE delete_time IS NULL;
CREATE INDEX IF NOT EXISTS idx_pccd_summary_id
    ON partner_cashback_commission_detail (summary_id)
    WHERE delete_time IS NULL;

COMMENT ON TABLE partner_cashback_commission_detail IS '合伙人月度返现分佣客户贡献明细快照表（按汇总行×客户维度记录原始交易构成与客户返现R_i，同月单份有效数据）';
COMMENT ON COLUMN partner_cashback_commission_detail.id IS '主键ID，采用雪花算法生成';
COMMENT ON COLUMN partner_cashback_commission_detail.summary_id IS '关联渠道汇总表 partner_cashback_commission_summary.id';
COMMENT ON COLUMN partner_cashback_commission_detail.settlement_month IS '结算月份，固定存该月第一天日期（如2026-11-01）';
COMMENT ON COLUMN partner_cashback_commission_detail.partner_id IS '合作伙伴账户ID，对应 account.id';
COMMENT ON COLUMN partner_cashback_commission_detail.account_id IS '推荐客户账户ID，对应 account.id（推送时由 account 表批量补齐客户名称，本表不冗余）';
COMMENT ON COLUMN partner_cashback_commission_detail.commission_mode IS '佣金方式：FlexibleMarkup-弹性加价，BasePriceMarkup-底价加价';
COMMENT ON COLUMN partner_cashback_commission_detail.channel IS '量子卡渠道编码：IQ / BZ / BB';
COMMENT ON COLUMN partner_cashback_commission_detail.cashback_type IS '返现类型：NR-消费返现，RS-毛利返现';
COMMENT ON COLUMN partner_cashback_commission_detail.purchase_amount IS '该客户当月在该渠道的消费总金额（USD），直接读取自 cash_back_bonuses.purchase_amount（未命中客户返现门槛的无记录客户不计入合作伙伴汇总）';
COMMENT ON COLUMN partner_cashback_commission_detail.purchase_fail_amount IS '该客户当月在该渠道的消费失败冲减金额（USD），读取自 cash_back_bonuses.purchase_fail_amount';
COMMENT ON COLUMN partner_cashback_commission_detail.refund_amount IS '该客户当月在该渠道的退款总金额（USD），读取自 cash_back_bonuses.refund_amount';
COMMENT ON COLUMN partner_cashback_commission_detail.reversal_amount IS '该客户当月在该渠道的撤销总金额（USD），读取自 cash_back_bonuses.reversal_amount';
COMMENT ON COLUMN partner_cashback_commission_detail.net_consume_amount IS '该客户当月未扣减任何门槛的真实净消费C_i（USD），由 cash_back_bonuses 原始字段还原（purchase_amount - purchase_fail_amount - refund_amount - reversal_amount）';
COMMENT ON COLUMN partner_cashback_commission_detail.channel_rate IS 'RS渠道返现比例快照（小数，读取自 cash_back_bonuses.channel_rate，如IQ为0.02/0.03、BZ为0.016）；NR模式下固定为1';
COMMENT ON COLUMN partner_cashback_commission_detail.scheme_fee IS '该客户当月RS交易对应的Scheme Fee成本合计（USD），读取自 cash_back_bonuses.scheme_fee；NR模式下为0';
COMMENT ON COLUMN partner_cashback_commission_detail.gross_profit_amount IS '该客户当月RS毛利值M_i（USD）= round(net_consume_amount * channel_rate, 2) - scheme_fee；NR模式下为0';
COMMENT ON COLUMN partner_cashback_commission_detail.customer_cashback_bonus_id IS '关联返现系统 cash_back_bonuses.id（对应渠道细分项目子单ID）';
COMMENT ON COLUMN partner_cashback_commission_detail.customer_cashback_amount IS '该客户当月最终确认的客户返现金额R_i（USD），读取自 cash_back_bonuses.cash_back_amount';
COMMENT ON COLUMN partner_cashback_commission_detail.partner_allocated_cashback IS '客户维度展示或分摊的合作伙伴返现金额（USD）；底价/弹性汇总口径下固定为0';
COMMENT ON COLUMN partner_cashback_commission_detail.source_batch_no IS '关联的月度佣金推送批次号';
COMMENT ON COLUMN partner_cashback_commission_detail.remarks IS '备注信息';
COMMENT ON COLUMN partner_cashback_commission_detail.version IS '计算重算版本号/乐观锁版本号，从1开始，同月重算更新时递增，与主表 partner_cashback_commission_summary.version 保持一致';
COMMENT ON COLUMN partner_cashback_commission_detail.create_time IS '记录创建时间';
COMMENT ON COLUMN partner_cashback_commission_detail.update_time IS '记录最后更新时间';
COMMENT ON COLUMN partner_cashback_commission_detail.delete_time IS '逻辑删除时间，NULL表示未删除';

-- 4. 初始化 L1 渠道默认梯度至既有系统配置表 "systemConfig"（IQ / BZ / BB，BB 无 RS，先删后插）
DELETE FROM "systemConfig"
WHERE "key" = 'partner_cashback_default_config';

INSERT INTO "systemConfig" ("key", "value", "type", "status", "visibleToUser", "version", "createTime", "updateTime")
VALUES (
    'partner_cashback_default_config',
    '[{"channel":"IQ","cashbackType":"NR","hasThreshold":true,"thresholdAmount":300000,"tiers":[{"minAmount":300000,"maxAmount":2000000,"rateValue":0.002},{"minAmount":2000000,"maxAmount":5000000,"rateValue":0.003},{"minAmount":5000000,"maxAmount":null,"rateValue":0.005}],"remarks":"IQ渠道默认NR消费返现梯度"},{"channel":"BZ","cashbackType":"NR","hasThreshold":true,"thresholdAmount":300000,"tiers":[{"minAmount":300000,"maxAmount":2000000,"rateValue":0.002},{"minAmount":2000000,"maxAmount":5000000,"rateValue":0.003},{"minAmount":5000000,"maxAmount":null,"rateValue":0.005}],"remarks":"BZ渠道默认NR消费返现梯度"},{"channel":"BB","cashbackType":"NR","hasThreshold":true,"thresholdAmount":300000,"tiers":[{"minAmount":300000,"maxAmount":2000000,"rateValue":0.001},{"minAmount":2000000,"maxAmount":5000000,"rateValue":0.003},{"minAmount":5000000,"maxAmount":10000000,"rateValue":0.005},{"minAmount":10000000,"maxAmount":null,"rateValue":0.01}],"remarks":"BB渠道默认NR消费返现梯度"},{"channel":"IQ","cashbackType":"RS","hasThreshold":false,"thresholdAmount":0,"tiers":[{"minAmount":0,"maxAmount":2000000,"rateValue":0.70},{"minAmount":2000000,"maxAmount":5000000,"rateValue":0.75},{"minAmount":5000000,"maxAmount":25000000,"rateValue":0.80},{"minAmount":25000000,"maxAmount":null,"rateValue":0.85}],"remarks":"IQ渠道默认RS毛利返现梯度"},{"channel":"BZ","cashbackType":"RS","hasThreshold":false,"thresholdAmount":0,"tiers":[{"minAmount":0,"maxAmount":10000000,"rateValue":0.60},{"minAmount":10000000,"maxAmount":25000000,"rateValue":0.70},{"minAmount":25000000,"maxAmount":50000000,"rateValue":0.80},{"minAmount":50000000,"maxAmount":null,"rateValue":0.90}],"remarks":"BZ渠道默认RS毛利返现梯度"}]',
    'array',
    'Active',
    false,
    1,
    now(),
    now()
);
