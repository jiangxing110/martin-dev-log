-- ============================================================================
-- PD-4178 历史 RS 毛利返现费率补刷默认 Scheme Fee 承担模式（NET_IC）
-- 执行时机：在 01_ddl_rs_scheme_fee_mode.sql 执行完成后执行
-- 幂等说明：按首阶梯 source_id 去重，重复执行安全，不会覆盖已配置的 GROSS_IC 记录
-- ============================================================================

WITH rs_anchors AS (
    SELECT
        af."id"::TEXT        AS source_id,
        af."accountId"::TEXT AS account_id,
        af."feeType"::TEXT   AS fee_type,
        ROW_NUMBER() OVER (
            PARTITION BY
                af."accountId",
                af."feeType",
                af."startTime",
                af."endTime",
                COALESCE(af."provider"::TEXT, ''),
                COALESCE(af."providerField"::TEXT, '')
            ORDER BY
                COALESCE(af."low", 0) ASC,
                af."id"::TEXT ASC
        ) AS rn
    FROM public."accountFee" af
    WHERE af."deleteTime" IS NULL
      AND af."feeType" IN (
          'QuantumCardQIRSProfitCashBack',
          'QuantumCardBZRSProfitCashBack'
      )
)
INSERT INTO public.account_rs_scheme_fee_mode (
    source_id,
    account_id,
    fee_type,
    scheme_fee_mode,
    remarks,
    create_time,
    update_time,
    version
)
SELECT
    a.source_id,
    a.account_id,
    a.fee_type,
    'NET_IC',
    '历史RS毛利返现补刷默认NET_IC模式',
    CURRENT_TIMESTAMP,
    CURRENT_TIMESTAMP,
    1
FROM rs_anchors a
WHERE a.rn = 1
  AND NOT EXISTS (
      SELECT 1
      FROM public.account_rs_scheme_fee_mode m
      WHERE m.source_id = a.source_id
        AND m.delete_time IS NULL
  )
ON CONFLICT (source_id) WHERE delete_time IS NULL DO NOTHING;
