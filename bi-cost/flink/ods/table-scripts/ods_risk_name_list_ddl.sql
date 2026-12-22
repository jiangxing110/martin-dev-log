--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-22
-- 功能：ADBPG ODS目标表 ods_risk_name_list DDL
-- 源表：public.risk_name_list
-- 说明：按源表 id 主键保存 NoKYC 风险名单原始字段，不分区。
--********************************************************************--

CREATE TABLE IF NOT EXISTS "ods"."ods_risk_name_list" (
    "id" BIGINT NOT NULL,
    "name_list_type" VARCHAR(64) NOT NULL,
    "dim" VARCHAR(32) NOT NULL,
    "value" VARCHAR(500) NOT NULL,
    "normalized_value" VARCHAR(500) NOT NULL,
    "status" VARCHAR(16) NOT NULL,
    "expire_at" BIGINT NOT NULL,
    "note" VARCHAR(500),
    "ext" TEXT NOT NULL,
    "created_by" VARCHAR(64) NOT NULL,
    "created_at" BIGINT NOT NULL,
    "updated_by" VARCHAR(64) NOT NULL,
    "updated_at" BIGINT NOT NULL,
    "source" VARCHAR(32) NOT NULL,
    CONSTRAINT "ods_risk_name_list_pkey" PRIMARY KEY ("id")
);

COMMENT ON TABLE "ods"."ods_risk_name_list" IS 'ODS层：risk_name_list NoKYC 风险名单同步表';
COMMENT ON COLUMN "ods"."ods_risk_name_list"."expire_at" IS '过期时间，毫秒时间戳';
COMMENT ON COLUMN "ods"."ods_risk_name_list"."ext" IS '源 JSONB 字段，以 JSON 文本保存';
COMMENT ON COLUMN "ods"."ods_risk_name_list"."created_at" IS '录入时间，毫秒时间戳';
COMMENT ON COLUMN "ods"."ods_risk_name_list"."updated_at" IS '最后修改时间，毫秒时间戳';
