--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:31:00
-- Updated Time:   2026-12-18 10:31:00
-- Description:    数仓 ODS 层财务调整同步表（同步自业务库 public.qbit_finance_adjustment）
-- Notes:
--   1. 由 Flink 同步作业 cdc/ods_online_qbit_finance_adjustment-cdc-sql.sql 写入。
--   2. 字段结构与业务库 public.qbit_finance_adjustment 保持一致。
--   3. 供 dws.sp_refresh_sales_performance_v2_daily 每日刷新读取并参与总体收入、毛利与返佣计算。
--********************************************************************--

CREATE TABLE IF NOT EXISTS "ods"."ods_qbit_finance_adjustment" (
  "id" int8 NOT NULL,
  "adjustment_code" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "root_account_id" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "sale_id" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "am_id" varchar(64) COLLATE "pg_catalog"."default",
  "product" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "channel" varchar(32) COLLATE "pg_catalog"."default",
  "business_date" date NOT NULL,
  "settlement_month" date NOT NULL,
  "adjustment_type" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "revenue_delta" numeric(20,4) NOT NULL DEFAULT 0,
  "rebate_delta" numeric(20,4) NOT NULL DEFAULT 0,
  "cogs_delta" numeric(20,4) NOT NULL DEFAULT 0,
  "collection_status" varchar(32) COLLATE "pg_catalog"."default" NOT NULL DEFAULT 'na',
  "source_ref" varchar(128) COLLATE "pg_catalog"."default" NOT NULL,
  "status" varchar(32) COLLATE "pg_catalog"."default" NOT NULL DEFAULT 'Approved',
  "reason" varchar(2000) COLLATE "pg_catalog"."default" NOT NULL,
  "import_source" varchar(32) COLLATE "pg_catalog"."default" NOT NULL DEFAULT 'manual',
  "import_batch_id" varchar(64) COLLATE "pg_catalog"."default",
  "created_by" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "updated_by" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "version" int4 NOT NULL DEFAULT 1,
  "create_time" timestamp(6) NOT NULL DEFAULT now(),
  "update_time" timestamp(6) NOT NULL DEFAULT now(),
  "delete_time" timestamp(6),
  CONSTRAINT "ods_qbit_finance_adjustment_pkey" PRIMARY KEY ("id")
)
DISTRIBUTED BY ("id");

ALTER TABLE "ods"."ods_qbit_finance_adjustment"
  OWNER TO "flink_cdc_user";

COMMENT ON TABLE "ods"."ods_qbit_finance_adjustment" IS '数仓 ODS 财务调整表，由 Flink 脚本同步自业务库 public.qbit_finance_adjustment';

CREATE INDEX IF NOT EXISTS "idx_ods_qfa_month_account"
  ON "ods"."ods_qbit_finance_adjustment" USING btree (
    "settlement_month" "pg_catalog"."date_ops" ASC NULLS LAST,
    "root_account_id" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST,
    "product" COLLATE "pg_catalog"."default" "pg_catalog"."text_ops" ASC NULLS LAST
  );

CREATE INDEX IF NOT EXISTS "idx_ods_qfa_update_time"
  ON "ods"."ods_qbit_finance_adjustment" USING btree (
    "update_time" ASC NULLS LAST
  );
