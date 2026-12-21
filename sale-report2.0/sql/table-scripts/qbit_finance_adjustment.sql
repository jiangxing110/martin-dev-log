--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:31:00
-- Updated Time:   2026-12-20 11:01:00
-- Description:    Sprint 22 业务库财务调整台账表（Finance Adjustments）
-- Notes:
--   1. 建在业务库 public schema，不直接建在数仓；数仓通过 Flink 脚本同步至 ods.ods_qbit_finance_adjustment。
--   2. 手工新建、实时修改（Update）与 Excel 批量导入（仅维护 Excel）共用本表。
--   3. Sprint 22 去掉 Review 审批流与佣金资格字段，提交后默认 status = 'Approved' 直接生效并参与总体返佣金计算。
--   4. 客户（root_account_id）与销售（sale_id）拆分为两个独立必填字段；source_ref 必填且活跃记录全局唯一。
--   5. 仅当 product = 'qbit_card'（前端 Card）时必填 channel（IQ / BB / BZ），其余产品为空。
--   6. 调整类型包含新增枚举 CUSTOMER_REBATE（客户返利），共 9 项。
--********************************************************************--

CREATE TABLE IF NOT EXISTS "public"."qbit_finance_adjustment" (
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
  "remarks" varchar(500) COLLATE "pg_catalog"."default",
  "import_source" varchar(32) COLLATE "pg_catalog"."default" NOT NULL DEFAULT 'manual',
  "import_batch_id" varchar(64) COLLATE "pg_catalog"."default",
  "created_by" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "updated_by" varchar(64) COLLATE "pg_catalog"."default" NOT NULL,
  "version" int4 NOT NULL DEFAULT 1,
  "create_time" timestamp(6) NOT NULL DEFAULT now(),
  "update_time" timestamp(6) NOT NULL DEFAULT now(),
  "delete_time" timestamp(6),
  CONSTRAINT "qbit_finance_adjustment_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "chk_qfa_card_channel" CHECK (
    (product = 'qbit_card' AND channel IN ('IQ', 'BB', 'BZ'))
    OR (product <> 'qbit_card' AND (channel IS NULL OR channel = ''))
  ),
  CONSTRAINT "chk_qfa_adjustment_type" CHECK (
    adjustment_type IN (
      'API_INTEGRATION_FEE',
      'COMPLIANCE_FEE',
      'CARD_DESIGN_FEE',
      'PHYSICAL_CARD_SALES',
      'SSL_CERTIFICATE_FEE',
      'BILLING_WAIVER',
      'CUSTOMER_COMPENSATION',
      'CUSTOMER_REBATE',
      'MANUAL_CORRECTION'
    )
  ),
  CONSTRAINT "chk_qfa_collection_status" CHECK (
    collection_status IN ('unpaid', 'unbilled', 'collected', 'na')
  ),
  CONSTRAINT "chk_qfa_status" CHECK (
    status IN ('Approved', 'Voided')
  )
);

COMMENT ON TABLE "public"."qbit_finance_adjustment" IS 'Sprint 22 财务调整台账表（手工新建/Update实时修改/Excel导入共用，提交即Approved）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."id" IS '主键ID（雪花ID）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."adjustment_code" IS '业务展示编号，如 ADJ-1001';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."root_account_id" IS '顶层客户ID（必填，与销售拆开）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."sale_id" IS '销售ID（必填，与客户拆开）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."am_id" IS 'AM ID（可选）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."product" IS '产品编码：qbit_card/crypto/group_account/global_payouts/acquiring/treasury/open_api/other';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."channel" IS '渠道编码：仅 product=qbit_card 时必填，枚举 IQ/BB/BZ';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."business_date" IS '业务发生日期（必填）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."settlement_month" IS '归属业务/账期月（business_date 当月1日）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."adjustment_type" IS '调整类型（9项枚举，含新增 CUSTOMER_REBATE）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."revenue_delta" IS '收入变动（USD）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."rebate_delta" IS '返利/补偿变动（USD，正数扣减有效收入）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."cogs_delta" IS '销售成本变动（USD）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."collection_status" IS '回款状态：unpaid/unbilled/collected/na';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."source_ref" IS '唯一来源编号（必填，活跃记录全局唯一）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."status" IS '状态：Approved=已生效（默认），Voided=已作废';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."reason" IS '原因/凭证说明（必填）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."remarks" IS '备注（兼容 BaseV4 基类字段）';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."import_source" IS '录入来源：manual/excel';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."import_batch_id" IS 'Excel批量导入批次号';
COMMENT ON COLUMN "public"."qbit_finance_adjustment"."version" IS '版本号（每次 Update 递增）';

CREATE UNIQUE INDEX IF NOT EXISTS "uk_qfa_source_ref_active"
  ON "public"."qbit_finance_adjustment" ("source_ref")
  WHERE "delete_time" IS NULL;

CREATE INDEX IF NOT EXISTS "idx_qfa_month_account"
  ON "public"."qbit_finance_adjustment" ("settlement_month", "root_account_id", "product");

CREATE INDEX IF NOT EXISTS "idx_qfa_sale_month"
  ON "public"."qbit_finance_adjustment" ("sale_id", "settlement_month");

CREATE INDEX IF NOT EXISTS "idx_qfa_update_time"
  ON "public"."qbit_finance_adjustment" ("update_time");
