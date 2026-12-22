--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-22
-- 功能：ADBPG ODS目标表 ods_risk_no_kyc_alert_suppression DDL
-- 源表：public.risk_no_kyc_alert_suppression
-- 说明：按源表 id 主键保存免打扰记录，不分区。
--********************************************************************--

CREATE TABLE IF NOT EXISTS "ods"."ods_risk_no_kyc_alert_suppression" (
    "id" BIGINT NOT NULL,
    "account_id" VARCHAR(64) NOT NULL,
    "list_item_id" BIGINT NOT NULL,
    "expire_at" BIGINT NOT NULL,
    "reason" VARCHAR(500),
    "operator" VARCHAR(64) NOT NULL,
    "operated_at" BIGINT NOT NULL,
    "released_by" VARCHAR(64),
    "released_at" BIGINT,
    CONSTRAINT "ods_risk_no_kyc_alert_suppression_pkey" PRIMARY KEY ("id")
);

COMMENT ON TABLE "ods"."ods_risk_no_kyc_alert_suppression" IS 'ODS层：risk_no_kyc_alert_suppression NoKYC 免打扰同步表';
COMMENT ON COLUMN "ods"."ods_risk_no_kyc_alert_suppression"."expire_at" IS '免打扰到期时间，毫秒时间戳';
COMMENT ON COLUMN "ods"."ods_risk_no_kyc_alert_suppression"."operated_at" IS '操作时间，毫秒时间戳';
COMMENT ON COLUMN "ods"."ods_risk_no_kyc_alert_suppression"."released_at" IS '提前解除时间，毫秒时间戳';
