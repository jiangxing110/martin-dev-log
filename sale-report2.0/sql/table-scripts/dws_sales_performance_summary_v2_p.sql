--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:31:00
-- Updated Time:   2026-12-18 10:31:00
-- Description:    数仓 V2 销售业绩汇总结果表（按账期月分区，每日滚动更新）
-- Notes:
--   1. 参照 1.0 dws.dws_sales_commission_snapshot_p 设计，独立新建，不干扰 1.0 发薪快照。
--   2. 粒度为 (settlement_month, sale_id, product, revenue_type)，直接由明细表聚合写入。
--   3. 不存储 department_id（销售存在部门变动，查询时通过 SystemUserDepartmentMapper 动态汇总）。
--   4. 后端一次查出 3 类 revenue_type 后，统一组装 应计总额 / 已回款部分 / 未回款部分 List 返回前端。
--********************************************************************--

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_performance_summary_v2_p" (
  "id" int8 NOT NULL,
  "settlement_month" date NOT NULL,
  "revenue_type" varchar(32) COLLATE "pg_catalog"."default" NOT NULL,
  "sale_id" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "product" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "total_gross_revenue" numeric(20,4) NOT NULL DEFAULT 0,
  "total_rebate" numeric(20,4) NOT NULL DEFAULT 0,
  "total_effective_revenue" numeric(20,4) NOT NULL DEFAULT 0,
  "total_cogs" numeric(20,4) NOT NULL DEFAULT 0,
  "total_estimated_fi_cost" numeric(20,4) NOT NULL DEFAULT 0,
  "total_physical_card_gp" numeric(20,4) NOT NULL DEFAULT 0,
  "total_gp" numeric(20,4) NOT NULL DEFAULT 0,
  "last_refresh_date" date NOT NULL DEFAULT CURRENT_DATE,
  "version" int4 NOT NULL DEFAULT 1,
  "remarks" varchar(1000) COLLATE "pg_catalog"."default",
  "create_time" timestamp(6) NOT NULL DEFAULT now(),
  "update_time" timestamp(6) NOT NULL DEFAULT now(),
  "delete_time" timestamp(6),
  CONSTRAINT "dws_sales_performance_summary_v2_pkey" PRIMARY KEY ("id", "settlement_month")
)
PARTITION BY RANGE (
  "settlement_month" "pg_catalog"."date_ops"
);

ALTER TABLE "dws"."dws_sales_performance_summary_v2_p"
  OWNER TO "flink_cdc_user";

COMMENT ON TABLE "dws"."dws_sales_performance_summary_v2_p" IS 'Sprint 22 销售业绩 V2 汇总表，按账期月分区并每日覆盖更新，粒度为 settlement_month + sale_id + product + revenue_type';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."id" IS '唯一标识，按 settlement_month + sale_id + product + revenue_type 哈希生成';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."settlement_month" IS '账期/业务月份（月初1日，分区键）';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."revenue_type" IS '事实类型：NON_API_RECEIVED/API_RECEIVABLE/API_RECEIVED';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."sale_id" IS '展示用户ID（命中明细 sale_id 或 am_id；不存 department_id）';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."product" IS '产品编码';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."total_gross_revenue" IS '收入汇总';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."total_rebate" IS '返利/补偿扣减汇总';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."total_effective_revenue" IS '有效收入汇总';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."total_cogs" IS '销售成本汇总';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."total_estimated_fi_cost" IS '预估金融机构成本汇总';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."total_physical_card_gp" IS '实体卡专项毛利汇总';
COMMENT ON COLUMN "dws"."dws_sales_performance_summary_v2_p"."total_gp" IS '毛利润汇总';

CREATE INDEX IF NOT EXISTS "idx_sales_perf_summary_v2_query"
  ON "dws"."dws_sales_performance_summary_v2_p" USING btree (
    "settlement_month" "pg_catalog"."date_ops" ASC NULLS LAST,
    "sale_id" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "product" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "revenue_type" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST
  );

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_performance_summary_v2_2026"
  PARTITION OF "dws"."dws_sales_performance_summary_v2_p"
  FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');

CREATE TABLE IF NOT EXISTS "dws"."dws_sales_performance_summary_v2_2027"
  PARTITION OF "dws"."dws_sales_performance_summary_v2_p"
  FOR VALUES FROM ('2027-01-01') TO ('2028-01-01');
