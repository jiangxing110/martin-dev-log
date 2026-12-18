--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:31:00
-- Updated Time:   2026-12-18 10:31:00
-- Description:    数仓 V2 销售业绩明细结果表（按账期月分区，每日滚动更新）
-- Notes:
--   1. 参照 1.0 dws.dws_sales_commission_snapshot_detail_p 设计，独立新建，不干扰 1.0 发薪快照。
--   2. 底层按 revenue_type 存 3 类原始事实行：
--      - NON_API_RECEIVED：非 API 实收（实时业务收入 + 已回款调账）
--      - API_RECEIVABLE：API 下的应收（10 号出账单应收 + 未回款调账）
--      - API_RECEIVED：API 账单还款（按 settlement_month 归属回对应账期的累计实收）
--   3. 不存储 department_id（销售存在部门变动，查询时通过 SystemUserDepartmentMapper 动态解析）。
--   4. 由 dws.sp_refresh_sales_performance_v2_daily 每日按 settlement_month 覆盖更新。
--********************************************************************--

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_performance_detail_v2_p" (
  "id" int8 NOT NULL,
  "settlement_month" date NOT NULL,
  "revenue_type" varchar(32) COLLATE "pg_catalog"."default" NOT NULL,
  "root_account_id" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "product" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "provider" varchar(128) COLLATE "pg_catalog"."default",
  "item" varchar(64) COLLATE "pg_catalog"."default",
  "metric_code" varchar(128) COLLATE "pg_catalog"."default",
  "sale_id" varchar(64) COLLATE "pg_catalog"."default",
  "am_id" varchar(64) COLLATE "pg_catalog"."default",
  "activity_month" date,
  "collection_month" date,
  "gross_revenue" numeric(20,4) NOT NULL DEFAULT 0,
  "rebate_amount" numeric(20,4) NOT NULL DEFAULT 0,
  "effective_revenue" numeric(20,4) NOT NULL DEFAULT 0,
  "cogs" numeric(20,4) NOT NULL DEFAULT 0,
  "estimated_fi_cost" numeric(20,4) NOT NULL DEFAULT 0,
  "physical_card_gp" numeric(20,4) NOT NULL DEFAULT 0,
  "gp" numeric(20,4) NOT NULL DEFAULT 0,
  "is_adjustment" bool NOT NULL DEFAULT false,
  "adjustment_id" int8,
  "last_refresh_date" date NOT NULL DEFAULT CURRENT_DATE,
  "version" int4 NOT NULL DEFAULT 1,
  "remarks" varchar(1000) COLLATE "pg_catalog"."default",
  "create_time" timestamp(6) NOT NULL DEFAULT now(),
  "update_time" timestamp(6) NOT NULL DEFAULT now(),
  "delete_time" timestamp(6),
  CONSTRAINT "dws_sales_performance_detail_v2_pkey" PRIMARY KEY ("id", "settlement_month")
)
PARTITION BY RANGE (
  "settlement_month" "pg_catalog"."date_ops"
);

ALTER TABLE "dws"."dws_sales_performance_detail_v2_p"
  OWNER TO "flink_cdc_user";

COMMENT ON TABLE "dws"."dws_sales_performance_detail_v2_p" IS 'Sprint 22 销售业绩 V2 明细表，按账期月分区并每日更新，底层拆分为 NON_API_RECEIVED/API_RECEIVABLE/API_RECEIVED';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."id" IS '组合键哈希主键';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."settlement_month" IS '账期/业务月份（月初1日，分区键）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."revenue_type" IS '事实类型：NON_API_RECEIVED=非API实收，API_RECEIVABLE=API下的应收，API_RECEIVED=API账单还款';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."root_account_id" IS '顶层客户ID';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."product" IS '产品编码（含拆分后的 global_payouts）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."provider" IS '渠道编码（如 IQ/BB/BZ）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."metric_code" IS '来源指标编码（保留全球账户两项拆开的实收码等）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."sale_id" IS '销售ID（不冗余 department_id，查询时动态解析）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."am_id" IS 'AM ID';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."activity_month" IS '业务活动月份';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."collection_month" IS '实际回款月份（report_date）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."gross_revenue" IS '收入（对应当前 revenue_type）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."rebate_amount" IS '返利/补偿扣减额';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."effective_revenue" IS '有效收入（gross_revenue - rebate_amount）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."cogs" IS '销售成本（未回款成本由后端按未回款收入占比动态分摊）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."estimated_fi_cost" IS '预估金融机构成本';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."physical_card_gp" IS '实体卡专项毛利';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."gp" IS '毛利润（effective_revenue - cogs + physical_card_gp）';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."is_adjustment" IS '是否来自财务调账 ods.ods_qbit_finance_adjustment';
COMMENT ON COLUMN "dws"."dws_sales_performance_detail_v2_p"."adjustment_id" IS '来源调账记录ID';

CREATE INDEX IF NOT EXISTS "idx_sales_perf_detail_v2_query"
  ON "dws"."dws_sales_performance_detail_v2_p" USING btree (
    "settlement_month" "pg_catalog"."date_ops" ASC NULLS LAST,
    "revenue_type" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "sale_id" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "am_id" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST
  );

CREATE INDEX IF NOT EXISTS "idx_sales_perf_detail_v2_account"
  ON "dws"."dws_sales_performance_detail_v2_p" USING btree (
    "settlement_month" "pg_catalog"."date_ops" ASC NULLS LAST,
    "root_account_id" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "product" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST
  );

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_performance_detail_v2_2026"
  PARTITION OF "dws"."dws_sales_performance_detail_v2_p"
  FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_performance_detail_v2_2027"
  PARTITION OF "dws"."dws_sales_performance_detail_v2_p"
  FOR VALUES FROM ('2027-01-01') TO ('2028-01-01');
