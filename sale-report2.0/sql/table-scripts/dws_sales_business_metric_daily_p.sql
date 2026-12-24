--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-24 20:56:00
-- Updated Time:   2026-12-24 20:56:00
-- Description:    Sprint 22 阶段 5 业务经营指标（TPV）日粒度分区结果表 DDL
-- Notes:
--   1. 单表承接 5 大业务经营指标：量子卡净消费额、加密货币兑换额、全球账户入金、全球账户出金、实体卡发行量（含已订购）。
--   2. 时间维度精确到天（report_date），客户维度统一收口至顶层 root_account_id。
--   3. sale_id / am_id 严格按交易创建时刻（create_time）匹配 dim.dim_sale_account_relation_p（子账户直连优先 -> 根账户回退）。
--   4. 保留 (root_account_id, sale_id, am_id) 明细归属组合，不展开双份行，支持公司/团队/个人无重复统计。
--********************************************************************--

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_business_metric_daily_p" (
  "id"                bigint NOT NULL,
  "report_date"       date NOT NULL,
  "metric_code"       varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "sub_type"          varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "root_account_id"   varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "sale_id"           varchar(64) COLLATE "pg_catalog"."default",
  "am_id"             varchar(64) COLLATE "pg_catalog"."default",
  "metric_amount"     numeric(20,4) NOT NULL DEFAULT 0,
  "metric_fee"        numeric(20,4) NOT NULL DEFAULT 0,
  "metric_count"      bigint NOT NULL DEFAULT 0,
  "last_refresh_date" date NOT NULL DEFAULT CURRENT_DATE,
  "version"           int4 NOT NULL DEFAULT 1,
  "remarks"           varchar(255) COLLATE "pg_catalog"."default",
  "create_time"       timestamp(6) NOT NULL DEFAULT now(),
  "update_time"       timestamp(6) NOT NULL DEFAULT now(),
  "delete_time"       timestamp(6),
  CONSTRAINT "dws_sales_business_metric_daily_p_pkey" PRIMARY KEY ("id", "report_date")
)
PARTITION BY RANGE ("report_date");

COMMENT ON TABLE "dws"."dws_sales_business_metric_daily_p" IS 'Sprint 22 销售业绩看板 V2 业务经营指标（TPV）日粒度结果表';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."id" IS '联合业务维度稳定哈希主键';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."report_date" IS '业务发生日期（精确到天，分区键）';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."metric_code" IS '指标编码：card_net_spend / crypto_exchange_volume / account_payin / account_payout / physical_card_issuance';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."sub_type" IS '子类型：NET_SPEND / OnRamp / OffRamp / PAYIN / FIAT_PAYMENT / CRYPTO_WIRE / card_style / ORDERED';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."root_account_id" IS '顶层客户根账户ID（COALESCE(ods_api_account_relation.root_id, account_id)）';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."sale_id" IS '交易创建时刻归属销售ID（按 create_time 匹配 dim_sale_account_relation_p）';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."am_id" IS '交易创建时刻归属AM ID（按 create_time 匹配 dim_sale_account_relation_p）';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."metric_amount" IS '业务量金额（USD；实体卡发行量填 0）';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."metric_fee" IS '关联手续费（USD，入金/出金留存备查，其余填 0）';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."metric_count" IS '业务件数/张数（实体卡发行量与已订购张数，其余存有效交易笔数）';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."last_refresh_date" IS '最近刷新日期';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."version" IS '版本号';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."remarks" IS '来源作业标记';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."create_time" IS '记录创建时间';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."update_time" IS '记录更新时间';
COMMENT ON COLUMN "dws"."dws_sales_business_metric_daily_p"."delete_time" IS '逻辑删除时间';

CREATE INDEX IF NOT EXISTS "idx_dws_biz_metric_date_sale"
  ON "dws"."dws_sales_business_metric_daily_p" USING btree (
    "report_date" "pg_catalog"."date_ops" ASC NULLS LAST,
    "metric_code" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "sale_id" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "am_id" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST
  );

CREATE INDEX IF NOT EXISTS "idx_dws_biz_metric_root_acct"
  ON "dws"."dws_sales_business_metric_daily_p" USING btree (
    "report_date" "pg_catalog"."date_ops" ASC NULLS LAST,
    "root_account_id" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "metric_code" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST
  );

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_business_metric_daily_2026"
  PARTITION OF "dws"."dws_sales_business_metric_daily_p"
  FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_business_metric_daily_2027"
  PARTITION OF "dws"."dws_sales_business_metric_daily_p"
  FOR VALUES FROM ('2027-01-01') TO ('2028-01-01');
