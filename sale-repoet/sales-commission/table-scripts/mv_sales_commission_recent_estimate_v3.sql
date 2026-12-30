--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-08-20
-- Updated Time:   2026-12-29 07:04:06
-- Description:    销售佣金8号前预估物化视图 v3
-- Notes:
--   1. 基于 v1，新增结汇成本、线下退款、收入调整、返现调整、线下实体卡制卡费的支持；
--      线下 API 收入由月度指标 bi_month_tag/offline_api_income_amount 读取并归属 OpenAPI 一次性手续费。
--   2. 结汇成本 SETTLEMENT_COST 从 dwm_finance_channel_cost_p 读取，按 usdAmount 金额均摊。
--   3. bi_month_tag 中含 account_id 的指标（收入/调整/退款）直接读取，不需经过分摊 pipeline。
--   4. 全球账户 offline fee_cost 从 ods_payment_transaction_record 直接查询（数据量小）。
--   5. 收入类指标通过 UNION ALL 模拟为 revenue_base 行；成本类归入 v_cost_by_account_product。
--   6. 调整项 sale_id 通过 dim_sale_account_relation_p 关联。
--   7. 本物化视图承载8号前页面查询结果。
--   8. 每次刷新保留近半年展示结算月数据；API实收按report_date归属展示结算月。
--   9. 每月8号快照任务从本物化视图读取目标 settlement_month 并固化到快照表。
--   10. 成本按 settlement_month + root_account_id + product + provider 汇总；量子卡渠道成本优先完整挂到对应渠道明细，避免成本丢失。
--   11. 量子卡渠道返现金作为收入加回；海外销售二部允许客户间毛利抵扣，其余部门单客户/渠道负毛利按 0 计佣。
--   12. 读取 dws.dws_metrics_sales_revenue_monthly，收入仅使用 income_value。
--   13. v2 新增：SETTLEMENT_COST、OFFLINE_REFUND、OFFLINE_PHYSICAL_CARD_FEE、
--       CASHBACK_ADJUSTMENT、INCOME_ADJUSTMENT、payment_transaction_record fee_cost。
--   14. GP 直接按明细 effective_revenue - cogs 计算，避免渠道毛利池重复扣减收入调整项。
--   15. 量子卡 physical_card_gp 为预计算实体卡毛利，仅在最终量子卡 GP 层补充，不参与收入、成本、返现分摊。
--   16. 渠道返现直接读取 BB/QI/BZ 日表已计算结果，计入对应 qbit_card/provider 明细；同一客户/渠道仅挂到一条明细，避免重复。
--   17. API 月结手续费继承同账户/渠道/销售维度中收入最高 real_time 产品的活跃天数与返佣阶梯。
--   18. 实体卡毛利、费率和佣金单独输出；实体卡佣金计入 estimated_commission 总额。
--   19. 实体卡毛利按 provider 渠道维度读取并挂载；各渠道沿用相同的部门费率规则。
--   20. API 月度实收按产品新指标拆分；旧 open_api/month_revenue 仅扣除同维度新码金额，保留未拆分余额。
--   21. Global Payouts 收入读取 dws_metrics_sales_revenue_monthly 的 global_payouts/main，佣金规则和活跃天数沿用 group_account。
--       Payment/Wire fee_cost、BZ PAYOUT_FEE 和 SETTLEMENT_COST 归 global_payouts；CL 及非 PAYOUT_FEE 的 BZ 成本留在 group_account。
--********************************************************************--

DROP MATERIALIZED VIEW IF EXISTS "dws"."mv_sales_commission_recent_estimate";

CREATE MATERIALIZED VIEW "dws"."mv_sales_commission_recent_estimate" AS
WITH account_root_relation AS (
  SELECT
    account_id::varchar AS account_id,
    root_id::varchar AS root_id
  FROM public.api_account_relation
  WHERE delete_time IS NULL
),
rule_departments AS (
  SELECT DISTINCT department_id
  FROM "dim"."dim_sales_commission_rule"
  WHERE enabled = true
    AND delete_time IS NULL
),
crypto_rule_departments AS (
  SELECT DISTINCT department_id
  FROM "dim"."dim_sales_commission_rule"
  WHERE enabled = true
    AND delete_time IS NULL
    AND (product = 'crypto' OR product IS NULL)
),
sale_department_mapping AS (
  SELECT
    sale_id,
    department_id
  FROM (
    SELECT
      sud.user_id::text AS sale_id,
      sud.department_id::text AS department_id,
      ROW_NUMBER() OVER (
        PARTITION BY sud.user_id::text
        ORDER BY
          CASE WHEN rd.department_id IS NOT NULL THEN 0 ELSE 1 END,
          sud.update_time DESC,
          sud.id DESC
      ) AS rn
    FROM "public"."system_user_department" sud
    LEFT JOIN rule_departments rd
      ON rd.department_id = sud.department_id::text
    WHERE sud.delete_time IS NULL
  ) ranked
  WHERE rn = 1
),
crypto_sale_department_mapping AS (
  SELECT sale_id, department_id
  FROM (
    SELECT
      sud.user_id::text AS sale_id,
      sud.department_id::text AS department_id,
      ROW_NUMBER() OVER (
        PARTITION BY sud.user_id::text
        ORDER BY sud.update_time DESC, sud.id DESC
      ) AS rn
    FROM "public"."system_user_department" sud
    JOIN crypto_rule_departments crd
      ON crd.department_id = sud.department_id::text
    WHERE sud.delete_time IS NULL
  ) ranked
  WHERE rn = 1
),
-- 新渠道实收用于从仍在并行期的旧 open_api 总码中扣除已拆分部分。
api_received_reclassification AS (
  SELECT
    r.root_account_id, r.report_date, r.settlement_month, r.provider, r.sale_id, r.am_id,
    SUM(COALESCE(r.income_value, 0))::numeric(20,4) AS split_income
  FROM "dws"."dws_metrics_sales_revenue_monthly" r
  WHERE r.delete_time IS NULL
    AND r.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND ((r.product = 'crypto_connect' AND r.metric_code = 'api_client_bill_monthly_fee_received_crypto')
      OR (r.product = 'global_account' AND r.metric_code = 'api_client_bill_monthly_fee_received_global_account')
      OR (r.product = 'global_account' AND r.metric_code = 'api_client_bill_monthly_api_fee_received_global_account'))
  GROUP BY r.root_account_id, r.report_date, r.settlement_month, r.provider, r.sale_id, r.am_id
),
-- 先保留各收入/调账来源的原始明细；同一计算维度的调账需在分摊前合并。
revenue_base_raw AS (
  SELECT
    CURRENT_DATE AS report_date,
    CASE
      WHEN r.product = 'open_api' AND r.metric_code = 'month_revenue'
        THEN date_trunc('month', r.report_date)::date
      WHEN r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account', 'api_client_bill_monthly_api_fee_received_global_account')
        THEN date_trunc('month', r.report_date)::date
      ELSE r.settlement_month
    END AS settlement_month,
    r.root_account_id,
    CASE
      WHEN r.product = 'bi_month_tag' AND r.metric_code = 'offline_api_income_amount' THEN 'open_api'
      WHEN r.product = 'crypto_connect' THEN 'crypto'
      WHEN r.product = 'global_account' THEN 'group_account'
      ELSE r.product
    END AS product,
    r.provider,
    CASE
      -- 线下 API 收入在月度指标表中以 bi_month_tag 存储，业务上属于 OpenAPI 一次性手续费。
      WHEN r.product = 'bi_month_tag' AND r.metric_code = 'offline_api_income_amount'
        THEN 'api_one_time_fee'
      -- 新拆分码沿用原实收费用项规则；有 provider 时作为渠道月结手续费。
      WHEN r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account')
       AND NULLIF(TRIM(r.provider), '') IS NOT NULL THEN 'api_monthly_settlement_fee'
      WHEN r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account', 'api_client_bill_monthly_api_fee_received_global_account') THEN 'api_monthly_fee'
      -- 有渠道的 API 月结实收进入 real_time + API 月结手续费的共享毛利池。
      WHEN r.product = 'open_api'
       AND r.metric_code = 'month_revenue'
       AND NULLIF(TRIM(r.provider), '') IS NOT NULL
        THEN 'api_monthly_settlement_fee'
      -- 无渠道的月费/一次性费用当前源表未给出进一步类型，仍按原直算月费逻辑处理。
      WHEN r.product = 'open_api' AND r.metric_code IN ('month_revenue', 'month_receivable')
        THEN 'api_monthly_fee'
      ELSE NULL
    END AS item,
    CASE
      WHEN r.product = 'bi_month_tag' AND r.metric_code = 'offline_api_income_amount'
        THEN 'offline_api_income'
      WHEN r.product = 'open_api' AND r.metric_code = 'month_receivable' THEN 'api_monthly_billing'
      WHEN r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account', 'api_client_bill_monthly_api_fee_received_global_account')
       AND r.settlement_month = date_trunc('month', r.report_date - interval '1 month')::date THEN 'billing_decline_fee'
      WHEN r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account', 'api_client_bill_monthly_api_fee_received_global_account') THEN 'past_due_invoice'
      WHEN r.product = 'open_api' AND r.metric_code = 'month_revenue'
       AND r.settlement_month = date_trunc('month', r.report_date - interval '1 month')::date THEN 'billing_decline_fee'
      WHEN r.product = 'open_api' AND r.metric_code = 'month_revenue' THEN 'past_due_invoice'
      WHEN r.metric_code = 'past_due_invoice' THEN 'past_due_invoice'
      WHEN r.metric_code = 'billing_decline_fee' THEN 'billing_decline_fee'
      ELSE 'real_time_processing_fee'
    END AS source_type,
    CASE
      WHEN r.product = 'open_api' AND r.metric_code = 'month_receivable' THEN 'future_payout'
      ELSE 'current_payout'
    END AS commission_stage,
    r.sale_id,
    CASE WHEN r.product = 'crypto_connect' THEN csdm.department_id ELSE sdm.department_id END AS department_id,
    r.am_id,
    r.settlement_month AS activity_month,
    CASE
      WHEN r.product = 'open_api' AND r.metric_code = 'month_revenue'
        THEN date_trunc('month', r.report_date)::date
      WHEN r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account', 'api_client_bill_monthly_api_fee_received_global_account') THEN date_trunc('month', r.report_date)::date
      ELSE r.settlement_month
    END AS collection_month,
    CASE
      WHEN r.product = 'open_api' AND r.metric_code = 'month_revenue'
        THEN date_trunc('month', r.report_date + interval '1 month')::date
      WHEN r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account', 'api_client_bill_monthly_api_fee_received_global_account') THEN date_trunc('month', r.report_date + interval '1 month')::date
      WHEN r.product = 'open_api' AND r.metric_code = 'month_receivable'
        THEN date_trunc('month', r.settlement_month + interval '1 month')::date
      ELSE r.settlement_month
    END AS payable_settlement_month,
    (SUM(COALESCE(r.income_value, 0)) - CASE
      WHEN r.product = 'open_api' AND r.metric_code = 'month_revenue' THEN COALESCE(MAX(arr.split_income), 0)
      ELSE 0
    END)::numeric(20,4) AS effective_revenue
  FROM "dws"."dws_metrics_sales_revenue_monthly" r
  LEFT JOIN sale_department_mapping sdm
    ON sdm.sale_id = COALESCE(r.sale_id, r.am_id)
  LEFT JOIN crypto_sale_department_mapping csdm
    ON csdm.sale_id = COALESCE(r.sale_id, r.am_id)
  LEFT JOIN api_received_reclassification arr
    ON arr.root_account_id = r.root_account_id
   AND arr.report_date = r.report_date
   AND arr.settlement_month = r.settlement_month
   AND arr.provider IS NOT DISTINCT FROM r.provider
   AND arr.sale_id IS NOT DISTINCT FROM r.sale_id
   AND arr.am_id IS NOT DISTINCT FROM r.am_id
  WHERE r.delete_time IS NULL
    AND (
      (r.product = 'open_api' AND r.metric_code = 'month_revenue'
       AND r.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date)
      OR (r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account', 'api_client_bill_monthly_api_fee_received_global_account')
          AND r.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date)
      OR (r.product = 'open_api' AND r.metric_code = 'month_receivable'
          AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date)
      OR (r.product = 'crypto_connect' AND r.metric_code = 'main'
          AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date)
      OR (r.product = 'global_account' AND r.metric_code = 'main'
          AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date)
      OR (r.product = 'global_payouts' AND r.metric_code = 'main'
          AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date)
      OR (r.product = 'qbit_card' AND r.metric_code = 'main'
          AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date)
      OR (r.product = 'bi_month_tag' AND r.metric_code = 'offline_api_income_amount'
          AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date)
    )
  GROUP BY
    CASE
      WHEN r.product = 'open_api' AND r.metric_code = 'month_revenue' THEN date_trunc('month', r.report_date)::date
      WHEN r.product IN ('crypto_connect', 'global_account') AND r.metric_code IN ('api_client_bill_monthly_fee_received_crypto', 'api_client_bill_monthly_fee_received_global_account', 'api_client_bill_monthly_api_fee_received_global_account') THEN date_trunc('month', r.report_date)::date
      ELSE r.settlement_month
    END,
    r.settlement_month,
    r.report_date,
    date_trunc('month', r.report_date)::date,
    date_trunc('month', r.report_date - interval '1 month')::date,
    date_trunc('month', r.report_date + interval '1 month')::date,
    r.root_account_id,
    r.product,
    CASE
      WHEN r.product = 'bi_month_tag' AND r.metric_code = 'offline_api_income_amount' THEN 'open_api'
      WHEN r.product = 'crypto_connect' THEN 'crypto'
      WHEN r.product = 'global_account' THEN 'group_account'
      ELSE r.product
    END,
    r.provider,
    r.metric_code,
    r.sale_id,
    CASE WHEN r.product = 'crypto_connect' THEN csdm.department_id ELSE sdm.department_id END,
    r.am_id

  -- v2: 实体卡制卡费 / 收入调整增加；线下 API 收入改由月度指标 bi_month_tag/offline_api_income_amount 读取。
  UNION ALL
  SELECT
    CURRENT_DATE AS report_date,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS settlement_month,
    COALESCE(aar.root_id, t.account_id) AS root_account_id,
    CASE t.product_line
      WHEN 'GLOBAL_ACCOUNT' THEN 'group_account'
      WHEN 'QUANTUM_CARD' THEN 'qbit_card'
      WHEN 'CRYPTO_ASSET' THEN 'crypto'
    END AS product,
    CAST(t.provider AS VARCHAR) AS provider,
    NULL AS item,
    'real_time_processing_fee' AS source_type,
    'current_payout' AS commission_stage,
    sr.sale_id,
    sr.department_id,
    sr.am_id,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS activity_month,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS collection_month,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS payable_settlement_month,
    SUM(COALESCE(t.amount, 0))::numeric(20,4) AS effective_revenue
  FROM ods.ods_bi_month_tag t
  LEFT JOIN account_root_relation aar ON aar.account_id = t.account_id
  LEFT JOIN LATERAL (
    SELECT
      sr_inner.sale_id,
      sdm_inner.department_id,
      sr_inner.am_id
    FROM dim.dim_sale_account_relation_p sr_inner
    LEFT JOIN sale_department_mapping sdm_inner ON sdm_inner.sale_id = sr_inner.sale_id
    WHERE sr_inner.relation_account_id = COALESCE(aar.root_id, t.account_id)
      AND sr_inner.delete_time IS NULL
      AND sr_inner.relation_start_time <= t.statistics_time
    ORDER BY
      CASE
        WHEN sr_inner.relation_end_time IS NULL
          OR t.statistics_time < sr_inner.relation_end_time THEN 0
        ELSE 1
      END,
      sr_inner.relation_start_time DESC,
      sr_inner.id DESC
    LIMIT 1
  ) sr ON true
  WHERE t.delete_time IS NULL
    AND t.account_id IS NOT NULL
    AND t.tag IN ('OFFLINE_PHYSICAL_CARD_FEE', 'INCOME_ADJUSTMENT_INCREASE')
    AND date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date,
    COALESCE(aar.root_id, t.account_id),
    t.product_line,
    t.tag,
    t.provider,
    sr.sale_id,
    sr.department_id,
    sr.am_id

  -- v2: 收入调整减少 / API客户低消调整减少（负数冲减收入）
  UNION ALL
  SELECT
    CURRENT_DATE AS report_date,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS settlement_month,
    COALESCE(aar.root_id, t.account_id) AS root_account_id,
    CASE t.product_line
      WHEN 'GLOBAL_ACCOUNT' THEN 'group_account'
      WHEN 'QUANTUM_CARD' THEN 'qbit_card'
      WHEN 'CRYPTO_ASSET' THEN 'crypto'
    END AS product,
    CAST(t.provider AS VARCHAR) AS provider,
    NULL AS item,
    'real_time_processing_fee' AS source_type,
    'current_payout' AS commission_stage,
    sr.sale_id,
    sr.department_id,
    sr.am_id,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS activity_month,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS collection_month,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS payable_settlement_month,
    (-SUM(COALESCE(t.amount, 0)))::numeric(20,4) AS effective_revenue
  FROM ods.ods_bi_month_tag t
  LEFT JOIN account_root_relation aar ON aar.account_id = t.account_id
  LEFT JOIN LATERAL (
    SELECT
      sr_inner.sale_id,
      sdm_inner.department_id,
      sr_inner.am_id
    FROM dim.dim_sale_account_relation_p sr_inner
    LEFT JOIN sale_department_mapping sdm_inner ON sdm_inner.sale_id = sr_inner.sale_id
    WHERE sr_inner.relation_account_id = COALESCE(aar.root_id, t.account_id)
      AND sr_inner.delete_time IS NULL
      AND sr_inner.relation_start_time <= t.statistics_time
    ORDER BY
      CASE
        WHEN sr_inner.relation_end_time IS NULL
          OR t.statistics_time < sr_inner.relation_end_time THEN 0
        ELSE 1
      END,
      sr_inner.relation_start_time DESC,
      sr_inner.id DESC
    LIMIT 1
  ) sr ON true
  WHERE t.delete_time IS NULL
    AND t.account_id IS NOT NULL
    AND t.tag IN (
      'INCOME_ADJUSTMENT_DECREASE',
      'API_MINIMUM_CONSUMPTION_ADJUSTMENT_DECREASE'
    )
    AND date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date,
    COALESCE(aar.root_id, t.account_id),
    t.product_line,
    t.tag,
    t.provider,
    sr.sale_id,
    sr.department_id,
    sr.am_id

  -- v2: 返现调整增加（按业务口径扣减有效收入）
  UNION ALL
  SELECT
    CURRENT_DATE AS report_date,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS settlement_month,
    COALESCE(aar.root_id, t.account_id) AS root_account_id,
    CASE t.product_line
      WHEN 'GLOBAL_ACCOUNT' THEN 'group_account'
      WHEN 'QUANTUM_CARD' THEN 'qbit_card'
      WHEN 'CRYPTO_ASSET' THEN 'crypto'
    END AS product,
    CAST(t.provider AS VARCHAR) AS provider,
    NULL AS item,
    'real_time_processing_fee' AS source_type,
    'current_payout' AS commission_stage,
    sr.sale_id,
    sr.department_id,
    sr.am_id,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS activity_month,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS collection_month,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS payable_settlement_month,
    (-SUM(COALESCE(t.amount, 0)))::numeric(20,4) AS effective_revenue
  FROM ods.ods_bi_month_tag t
  LEFT JOIN account_root_relation aar ON aar.account_id = t.account_id
  LEFT JOIN LATERAL (
    SELECT
      sr_inner.sale_id,
      sdm_inner.department_id,
      sr_inner.am_id
    FROM dim.dim_sale_account_relation_p sr_inner
    LEFT JOIN sale_department_mapping sdm_inner ON sdm_inner.sale_id = sr_inner.sale_id
    WHERE sr_inner.relation_account_id = COALESCE(aar.root_id, t.account_id)
      AND sr_inner.delete_time IS NULL
      AND sr_inner.relation_start_time <= t.statistics_time
    ORDER BY
      CASE
        WHEN sr_inner.relation_end_time IS NULL
          OR t.statistics_time < sr_inner.relation_end_time THEN 0
        ELSE 1
      END,
      sr_inner.relation_start_time DESC,
      sr_inner.id DESC
    LIMIT 1
  ) sr ON true
  WHERE t.delete_time IS NULL
    AND t.account_id IS NOT NULL
    AND t.tag = 'CASHBACK_ADJUSTMENT_INCREASE'
    AND date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date,
    COALESCE(aar.root_id, t.account_id),
    t.product_line,
    t.tag,
    t.provider,
    sr.sale_id,
    sr.department_id,
    sr.am_id

  -- v2: 返现调整减少（按业务口径增加有效收入）
  UNION ALL
  SELECT
    CURRENT_DATE AS report_date,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS settlement_month,
    COALESCE(aar.root_id, t.account_id) AS root_account_id,
    CASE t.product_line
      WHEN 'GLOBAL_ACCOUNT' THEN 'group_account'
      WHEN 'QUANTUM_CARD' THEN 'qbit_card'
      WHEN 'CRYPTO_ASSET' THEN 'crypto'
    END AS product,
    CAST(t.provider AS VARCHAR) AS provider,
    NULL AS item,
    'real_time_processing_fee' AS source_type,
    'current_payout' AS commission_stage,
    sr.sale_id,
    sr.department_id,
    sr.am_id,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS activity_month,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS collection_month,
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS payable_settlement_month,
    SUM(COALESCE(t.amount, 0))::numeric(20,4) AS effective_revenue
  FROM ods.ods_bi_month_tag t
  LEFT JOIN account_root_relation aar ON aar.account_id = t.account_id
  LEFT JOIN LATERAL (
    SELECT
      sr_inner.sale_id,
      sdm_inner.department_id,
      sr_inner.am_id
    FROM dim.dim_sale_account_relation_p sr_inner
    LEFT JOIN sale_department_mapping sdm_inner ON sdm_inner.sale_id = sr_inner.sale_id
    WHERE sr_inner.relation_account_id = COALESCE(aar.root_id, t.account_id)
      AND sr_inner.delete_time IS NULL
      AND sr_inner.relation_start_time <= t.statistics_time
    ORDER BY
      CASE
        WHEN sr_inner.relation_end_time IS NULL
          OR t.statistics_time < sr_inner.relation_end_time THEN 0
        ELSE 1
      END,
      sr_inner.relation_start_time DESC,
      sr_inner.id DESC
    LIMIT 1
  ) sr ON true
  WHERE t.delete_time IS NULL
    AND t.account_id IS NOT NULL
    AND t.tag = 'CASHBACK_ADJUSTMENT_DECREASE'
    AND date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date,
    COALESCE(aar.root_id, t.account_id),
    t.product_line,
    t.tag,
    t.provider,
    sr.sale_id,
    sr.department_id,
    sr.am_id
),
-- 先合并同一计算维度的收入，避免分摊和最终规则去重丢失金额；API逾期实收跨账单月汇总。
-- 例如：main 97,100.85 与 CASHBACK_ADJUSTMENT_INCREASE -9,149 必须先合并为 87,951.85。
revenue_base AS (
  SELECT
    report_date,
    settlement_month,
    root_account_id,
    product,
    provider,
    item,
    source_type,
    commission_stage,
    sale_id,
    department_id,
    am_id,
    CASE WHEN product = 'open_api' AND source_type = 'past_due_invoice' THEN NULL::date ELSE activity_month END AS activity_month,
    collection_month,
    payable_settlement_month,
    SUM(effective_revenue)::numeric(20,4) AS effective_revenue
  FROM revenue_base_raw
  GROUP BY
    report_date,
    settlement_month,
    root_account_id,
    product,
    provider,
    item,
    source_type,
    commission_stage,
    sale_id,
    department_id,
    am_id,
    CASE WHEN product = 'open_api' AND source_type = 'past_due_invoice' THEN NULL::date ELSE activity_month END,
    collection_month,
    payable_settlement_month
),
-- 全球账户收入不带 provider；CL 及非 PAYOUT_FEE 的 BZ 成本归 group_account，BZ PAYOUT_FEE、结汇成本和 payment_transaction_record fee_cost 归 global_payouts。
global_account_channel_cost AS (
  SELECT
    source_month AS settlement_month,
    COALESCE(aar.root_id, c.account_id) AS root_account_id,
    'group_account' AS product,
    NULL::varchar AS provider,
    SUM(COALESCE(c.cost_amount, 0))::numeric(20,4) AS cogs
  FROM "dwm"."dwm_finance_channel_cost_p" c
  LEFT JOIN account_root_relation aar
    ON aar.account_id = c.account_id
  WHERE c.delete_time IS NULL
    AND c.source_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND c.product_line = 'GLOBAL_ACCOUNT'
    AND (c.provider = 'CL' OR (c.provider = 'BZ' AND c.cost_type <> 'PAYOUT_FEE'))
  GROUP BY c.source_month, COALESCE(aar.root_id, c.account_id)
),
-- BZ 出金手续费归到 Global Payouts，底表 product_line 仍保持 GLOBAL_ACCOUNT。
global_payouts_channel_cost AS (
  SELECT
    source_month AS settlement_month,
    COALESCE(aar.root_id, c.account_id) AS root_account_id,
    'global_payouts' AS product,
    NULL::varchar AS provider,
    SUM(COALESCE(c.cost_amount, 0))::numeric(20,4) AS cogs
  FROM "dwm"."dwm_finance_channel_cost_p" c
  LEFT JOIN account_root_relation aar ON aar.account_id = c.account_id
  WHERE c.delete_time IS NULL
    AND c.source_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND c.product_line = 'GLOBAL_ACCOUNT'
    AND c.provider = 'BZ'
    AND c.cost_type = 'PAYOUT_FEE'
  GROUP BY c.source_month, COALESCE(aar.root_id, c.account_id)
),
-- CNY 结汇服务于 Payment 出金，归入 Global Payouts。
global_payouts_settlement_cost AS (
  SELECT
    source_month AS settlement_month,
    COALESCE(aar.root_id, c.account_id) AS root_account_id,
    'global_payouts' AS product,
    NULL::varchar AS provider,
    SUM(COALESCE(c.cost_amount, 0))::numeric(20,4) AS cogs
  FROM "dwm"."dwm_finance_channel_cost_p" c
  LEFT JOIN account_root_relation aar
    ON aar.account_id = c.account_id
  WHERE c.delete_time IS NULL
    AND c.source_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND c.product_line = 'GLOBAL_ACCOUNT'
    AND c.cost_type = 'SETTLEMENT_COST'
  GROUP BY c.source_month, COALESCE(aar.root_id, c.account_id)
),
qbit_card_bb_month_net_amount AS (
  SELECT
    date_trunc('month', report_date)::date AS settlement_month,
    SUM(COALESCE(total_net_amount, 0))::numeric(20,4) AS month_total_net_amount
  FROM "dws"."dws_bb_card_finance_daily_v2_p"
  WHERE delete_time IS NULL
    AND report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY date_trunc('month', report_date)::date
),
qbit_card_bb_cost AS (
  SELECT
    date_trunc('month', b.report_date)::date AS settlement_month,
    COALESCE(aar.root_id, b.account_id) AS root_account_id,
    'qbit_card' AS product,
    'BB' AS provider,
    SUM(
        COALESCE(b.m_dom_auth_count, 0) * 0.1090
      + COALESCE(b.m_int_auth_count, 0) * 0.4845
      + COALESCE(b.v_dom_auth_count, 0) * 0.0725
      + COALESCE(b.v_int_auth_count, 0) * 0.4770
      + COALESCE(b.av_m_dom_count, 0) * 0.1090
      + COALESCE(b.av_m_int_count, 0) * 0.4845
      + COALESCE(b.av_v_dom_count, 0) * 0.0725
      + COALESCE(b.av_v_int_count, 0) * 0.4770
      + COALESCE(b.m_dom_clearing_vol, 0) * 0.0021
      + COALESCE(b.m_int_clearing_vol, 0) * 0.0111
      + COALESCE(b.v_dom_clearing_vol, 0) * 0.0016
      + COALESCE(b.v_int_clearing_vol, 0) * 0.0116
      + COALESCE(b.m_int_reversal_count, 0) * 0.7190
      + COALESCE(b.v_int_reversal_count, 0) * 0.7140
      + COALESCE(b.dom_reversal_count, 0) * 0.1780
      + COALESCE(b.m_int_refund_count, 0) * 0.4845
      + COALESCE(b.v_int_refund_count, 0) * 0.4770
      + COALESCE(b.dom_refund_count, 0) * 0.1090
      + COALESCE(b.m_int_decline_count, 0) * CASE WHEN b.report_date >= DATE '2026-11-01' THEN 0.3 ELSE 0.3595 END
      + COALESCE(b.v_int_decline_count, 0) * 0.3570
      + COALESCE(b.dom_decline_count, 0) * 0.0890
      + COALESCE(b.ac_m_int_decline_count, 0) * CASE WHEN b.report_date >= DATE '2026-11-01' THEN 0.3 ELSE 0.3595 END
      + COALESCE(b.ac_v_int_decline_count, 0) * 0.3570
      + COALESCE(b.ac_dom_decline_count, 0) * 0.0890
      + COALESCE(b.active_card_count, 0) * 0.1000
      + CASE
          WHEN COALESCE(mn.month_total_net_amount, 0) = 0 THEN 0
          WHEN mn.month_total_net_amount <= 5000000
            THEN COALESCE(b.total_net_amount, 0) * 0.0055
          WHEN mn.month_total_net_amount <= 10000000
            THEN COALESCE(b.total_net_amount, 0) / mn.month_total_net_amount
               * (5000000 * 0.0055 + (mn.month_total_net_amount - 5000000) * 0.0045)
          ELSE COALESCE(b.total_net_amount, 0) / mn.month_total_net_amount
               * (5000000 * 0.0055 + 5000000 * 0.0045 + (mn.month_total_net_amount - 10000000) * 0.0040)
        END
      + COALESCE(b.cost_fixed_fee, 0)
    )::numeric(20,4) AS cogs
  FROM "dws"."dws_bb_card_finance_daily_v2_p" b
  LEFT JOIN account_root_relation aar
    ON aar.account_id = b.account_id
  LEFT JOIN qbit_card_bb_month_net_amount mn
    ON mn.settlement_month = date_trunc('month', b.report_date)::date
  WHERE b.delete_time IS NULL
    AND b.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY date_trunc('month', b.report_date)::date, COALESCE(aar.root_id, b.account_id)
),
qbit_card_qi_cost AS (
  SELECT
    date_trunc('month', q.report_date)::date AS settlement_month,
    COALESCE(aar.root_id::varchar, q.account_id::varchar) AS root_account_id,
    'qbit_card' AS product,
    'IQ' AS provider,
    SUM(
        COALESCE(q.cost_reimbursement_base_amt, 0) * COALESCE(q.cost_reimbursement_rate, 1)
      + COALESCE(q.cost_service_base_amt, 0) * COALESCE(q.cost_service_rate, 1)
      + COALESCE(q.cost_acs_regular_base_amt, 0) * COALESCE(q.cost_acs_regular_rate, 1)
      + COALESCE(q.cost_acs_vip_base_amt, 0) * COALESCE(q.cost_acs_vip_rate, 1)
      + COALESCE(q.cost_vrm_base_amt, 0) * COALESCE(q.cost_vrm_rate, 1)
      + COALESCE(q.cost_hk_regular_base_amt, 0) * COALESCE(q.cost_hk_regular_rate, 1)
      + COALESCE(q.cost_hk_vip_base_amt, 0) * COALESCE(q.cost_hk_vip_rate, 1)
      + COALESCE(q.cost_dcsf_base_amt, 0) * COALESCE(q.cost_dcsf_rate, 1)
      + COALESCE(q.cost_fixed_fee, 0)
    )::numeric(20,4) AS cogs
  FROM "dws"."dws_qi_card_finance_daily_v2_p" q
  LEFT JOIN account_root_relation aar
    ON aar.account_id = q.account_id::varchar
  WHERE q.delete_time IS NULL
    AND q.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY date_trunc('month', q.report_date)::date, COALESCE(aar.root_id::varchar, q.account_id::varchar)
),
qbit_card_sl_cost AS (
  SELECT
    date_trunc('month', s.report_date)::date AS settlement_month,
    COALESCE(aar.root_id, s.account_id) AS root_account_id,
    'qbit_card' AS product,
    'SL' AS provider,
    SUM(COALESCE(s.cost_fixed_fee, 0))::numeric(20,4) AS cogs
  FROM "dws"."dws_sl_card_finance_daily_p" s
  LEFT JOIN account_root_relation aar
    ON aar.account_id = s.account_id
  WHERE s.delete_time IS NULL
    AND s.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY date_trunc('month', s.report_date)::date, COALESCE(aar.root_id, s.account_id)
),
qbit_card_bpc_cost AS (
  SELECT
    source_month AS settlement_month,
    COALESCE(aar.root_id, c.account_id) AS root_account_id,
    'qbit_card' AS product,
    'QI' AS provider,
    SUM(COALESCE(c.cost_amount, 0))::numeric(20,4) AS cogs
  FROM "dwm"."dwm_finance_channel_cost_p" c
  LEFT JOIN account_root_relation aar
    ON aar.account_id = c.account_id
  WHERE c.delete_time IS NULL
    AND c.source_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND c.product_line = 'QUANTUM_CARD'
    AND c.provider = 'BPC'
  GROUP BY c.source_month, COALESCE(aar.root_id, c.account_id)
),
qbit_card_bz_cost AS (
  SELECT
    date_trunc('month', z.report_date)::date AS settlement_month,
    COALESCE(aar.root_id, z.account_id) AS root_account_id,
    'qbit_card' AS product,
    'BZ' AS provider,
    SUM(
        COALESCE(z.refund_base_amt, 0) * COALESCE(z.reimbursement_rate, 0)
      + COALESCE(z.visa_charges_base_amt, 0) * COALESCE(z.visa_charges_rate, 0)
      + COALESCE(z.card_create_count, 0) * COALESCE(z.card_setup_rate, 0)
      + COALESCE(z.card_create_count, 0) * COALESCE(z.account_activation_rate, 0)
      + COALESCE(z.card_active_count, 0) * COALESCE(z.account_on_file_rate, 0)
      + COALESCE(z.settlement_volume, 0) * COALESCE(z.service_fee_rate, 0)
      + COALESCE(z.verify_count, 0) * COALESCE(z.verify_fee_rate, 0)
      + COALESCE(z.auth_count, 0) * COALESCE(z.auth_fee_rate, 0)
      + COALESCE(z.clearing_count, 0) * COALESCE(z.clearing_fee_rate, 0)
      + COALESCE(z.refund_count, 0) * COALESCE(z.refund_fee_rate, 0)
      + COALESCE(z.reversal_count, 0) * COALESCE(z.reversal_fee_rate, 0)
      + COALESCE(z.cost_fixed_fee, 0)
    )::numeric(20,4) AS cogs
  FROM "dws"."dws_bz_card_finance_daily_v2_p" z
  LEFT JOIN account_root_relation aar
    ON aar.account_id = z.account_id
  WHERE z.delete_time IS NULL
    AND z.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY date_trunc('month', z.report_date)::date, COALESCE(aar.root_id, z.account_id)
),
-- 实体卡毛利已由上游按渠道计算完成：不作为成本扣减，也不参与量子卡渠道返现、客户返现及成本分摊。
qbit_card_physical_gp AS (
  SELECT
    r.settlement_month,
    r.root_account_id,
    r.provider,
    SUM(COALESCE(r.income_value, 0))::numeric(20,4) AS physical_card_gp
  FROM "dws"."dws_metrics_sales_revenue_monthly" r
  WHERE r.delete_time IS NULL
    AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND r.product = 'qbit_card'
    AND r.metric_code = 'physical_card_gp'
  GROUP BY r.settlement_month, r.root_account_id, r.provider
),
-- v2: 全球账户离线 fee_cost（从 payment_transaction_record 直接查询）
global_payouts_offline_fee_cost AS (
  SELECT
    date_trunc('month', ptr.submit_time)::date AS settlement_month,
    COALESCE(aar.root_id, ptr.account_id) AS root_account_id,
    'global_payouts' AS product,
    NULL::varchar AS provider,
    SUM(
      COALESCE(
        NULLIF(
          (regexp_match(
            ptr.extra,
            '"fee_cost"[[:space:]]*:[[:space:]]*"?([-+]?[0-9]+([.][0-9]+)?)"?'
          ))[1],
          ''
        )::numeric,
        0
      )
    )::numeric(20,4) AS cogs
  FROM ods.ods_payment_transaction_record ptr
  LEFT JOIN account_root_relation aar ON aar.account_id = ptr.account_id
  WHERE ptr.delete_time IS NULL
    AND ptr.dt >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND ptr.status = 'Closed'
    AND COALESCE(
      NULLIF(
        (regexp_match(
          ptr.extra,
          '"fee_cost"[[:space:]]*:[[:space:]]*"?([-+]?[0-9]+([.][0-9]+)?)"?'
        ))[1],
        ''
      )::numeric,
      0
    ) > 0
    AND date_trunc('month', ptr.submit_time)::date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY date_trunc('month', ptr.submit_time)::date, COALESCE(aar.root_id, ptr.account_id)
),
-- v2: bi_month_tag 中的线下退款（含 account_id，按 product_line 区分归属）
offline_refund_cost AS (
  SELECT
    date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS settlement_month,
    COALESCE(aar.root_id, t.account_id) AS root_account_id,
    CASE t.product_line
      WHEN 'GLOBAL_ACCOUNT' THEN 'group_account'
      WHEN 'QUANTUM_CARD' THEN 'qbit_card'
      WHEN 'CRYPTO_ASSET' THEN 'crypto'
    END AS product,
    CASE
      WHEN t.product_line = 'GLOBAL_ACCOUNT' THEN NULL::varchar
      ELSE 'OFFLINE_REFUND'
    END AS provider,
    SUM(COALESCE(t.amount, 0))::numeric(20,4) AS cogs
  FROM ods.ods_bi_month_tag t
  LEFT JOIN account_root_relation aar ON aar.account_id = t.account_id
  WHERE t.delete_time IS NULL
    AND t.account_id IS NOT NULL
    AND t.tag = 'OFFLINE_REFUND'
    AND date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
  GROUP BY date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date, COALESCE(aar.root_id, t.account_id), t.product_line
),
-- 量子卡专项扣减指标：不进入 cogs，直接从有效收入中扣减。
-- crypto_connect_income 与 crypto_connect/main 是同一笔加密收入的重复指标，不能再次扣减。
commission_metric_deduction AS (
  SELECT
    r.settlement_month,
    r.root_account_id,
    CASE r.metric_code
      WHEN 'qbit_card_collection_fee' THEN 'qbit_card'
    END AS product,
    NULLIF(TRIM(r.provider), '') AS provider,
    SUM(COALESCE(r.income_value, 0))::numeric(20,4) AS deduction_amount
  FROM "dws"."dws_metrics_sales_revenue_monthly" r
  WHERE r.delete_time IS NULL
    AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND (
      (r.product = 'qbit_card' AND r.metric_code = 'qbit_card_collection_fee')
    )
  GROUP BY r.settlement_month, r.root_account_id, r.metric_code, NULLIF(TRIM(r.provider), '')
),
crypto_acceptance_cost AS (
  SELECT
    r.settlement_month,
    r.root_account_id,
    'crypto' AS product,
    r.provider,
    SUM(
      CASE
        WHEN csdm.department_id = '1851130772357509121'
         AND r.metric_code IN ('assets_acceptance_fee_gt_zero', 'assets_acceptance_fee_eq_zero')
          THEN COALESCE(r.income_value, 0) * 0.0009
        WHEN COALESCE(csdm.department_id, '') <> '1851130772357509121'
         AND r.metric_code = 'assets_acceptance_fee_gt_zero'
          THEN COALESCE(r.income_value, 0) * 0.0009
        ELSE 0
      END
    )::numeric(20,4) AS cogs
  FROM "dws"."dws_metrics_sales_revenue_monthly" r
  LEFT JOIN sale_department_mapping sdm
    ON sdm.sale_id = COALESCE(r.sale_id, r.am_id)
  LEFT JOIN crypto_sale_department_mapping csdm
    ON csdm.sale_id = COALESCE(r.sale_id, r.am_id)
  WHERE r.delete_time IS NULL
    AND r.settlement_month >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    AND r.product = 'crypto_connect'
    AND r.metric_code IN ('assets_acceptance_fee_gt_zero', 'assets_acceptance_fee_eq_zero')
  GROUP BY r.settlement_month, r.root_account_id, r.provider
),
qbit_card_channel_rebate AS (
  SELECT
    settlement_month,
    root_account_id,
    product,
    provider,
    SUM(channel_rebate)::numeric(20,4) AS channel_rebate
  FROM (
    SELECT
      date_trunc('month', b.report_date)::date AS settlement_month,
      COALESCE(aar.root_id, b.account_id) AS root_account_id,
      'qbit_card' AS product,
      'BB' AS provider,
      SUM(COALESCE(b.cashback_income, 0))::numeric(20,4) AS channel_rebate
    FROM "dws"."dws_bb_card_finance_daily_v2_p" b
    LEFT JOIN account_root_relation aar
      ON aar.account_id = b.account_id
    WHERE b.delete_time IS NULL
      AND b.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    GROUP BY date_trunc('month', b.report_date)::date, COALESCE(aar.root_id, b.account_id)
    UNION ALL
    SELECT
      date_trunc('month', q.report_date)::date AS settlement_month,
      COALESCE(aar.root_id, q.account_id) AS root_account_id,
      'qbit_card' AS product,
      'IQ' AS provider,
      ABS(SUM(
          COALESCE(q.rebate_interchange_base_amt, 0) * 1
          + COALESCE(q.rebate_incentive_base_amt, 0) * q.rebate_incentive_rate
      ))::numeric(20,4) AS channel_rebate
    FROM "dws"."dws_qi_card_finance_daily_v2_p" q
    LEFT JOIN account_root_relation aar
      ON aar.account_id = q.account_id
    WHERE q.delete_time IS NULL
      AND q.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    GROUP BY date_trunc('month', q.report_date)::date, COALESCE(aar.root_id, q.account_id)
    UNION ALL
    SELECT
      date_trunc('month', z.report_date)::date AS settlement_month,
      COALESCE(aar.root_id, z.account_id) AS root_account_id,
      'qbit_card' AS product,
      'BZ' AS provider,
      ABS(SUM(
        COALESCE(z.clearing_base_amt, 0) * COALESCE(z.reimbursement_rate, 0)
      ))::numeric(20,4) AS channel_rebate
    FROM "dws"."dws_bz_card_finance_daily_v2_p" z
    LEFT JOIN account_root_relation aar
      ON aar.account_id = z.account_id
    WHERE z.delete_time IS NULL
      AND z.report_date >= date_trunc('month', CURRENT_DATE - interval '6 months')::date
    GROUP BY date_trunc('month', z.report_date)::date, COALESCE(aar.root_id, z.account_id)
  ) rebate_union
  GROUP BY settlement_month, root_account_id, product, provider
),
v_cost_by_account_product AS (
  SELECT
    settlement_month,
    root_account_id,
    product,
    provider,
    SUM(cogs)::numeric(20,4) AS cogs
  FROM (
    SELECT settlement_month, root_account_id, product, provider, cogs FROM global_account_channel_cost
    UNION ALL
    -- v2: 结汇成本
    SELECT settlement_month, root_account_id, product, provider, cogs FROM global_payouts_channel_cost
    UNION ALL
    SELECT settlement_month, root_account_id, product, provider, cogs FROM global_payouts_settlement_cost
    UNION ALL
    SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_bb_cost
    UNION ALL
    SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_qi_cost
    UNION ALL
    SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_sl_cost
    UNION ALL
    SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_bpc_cost
    UNION ALL
    SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_bz_cost
    UNION ALL
    SELECT settlement_month, root_account_id, product, provider, cogs FROM crypto_acceptance_cost
    UNION ALL
    -- v2: 全球账户离线 fee_cost
    SELECT settlement_month, root_account_id, product, provider, cogs FROM global_payouts_offline_fee_cost
    UNION ALL
    -- v2: 线下退款（所有 product_line）
    SELECT settlement_month, root_account_id, product, provider, cogs FROM offline_refund_cost
  ) cost_union
  GROUP BY settlement_month, root_account_id, product, provider
),
revenue_cost_allocated AS (
  SELECT
    x.*,
    CASE
      -- Qbit 行级保留正负收入，负数需参与客户/渠道净额；其他产品维持原逐行截零口径。
      WHEN x.product = 'qbit_card' THEN (
        x.effective_revenue
        + CASE
            WHEN x.cost_allocation_rn = 1 THEN x.total_channel_rebate
            ELSE 0
          END
        - CASE
            WHEN x.product_effective_revenue <> 0
              THEN x.provider_metric_deduction * x.effective_revenue / x.product_effective_revenue
            ELSE 0
          END
        - CASE
            WHEN x.all_product_effective_revenue <> 0
              THEN x.unscoped_metric_deduction * x.effective_revenue / x.all_product_effective_revenue
            ELSE 0
          END
      )::numeric(20,4)
      ELSE GREATEST((
        x.effective_revenue
        - CASE
            WHEN x.product_effective_revenue <> 0
              THEN x.provider_metric_deduction * x.effective_revenue / x.product_effective_revenue
            ELSE 0
          END
        - CASE
            WHEN x.all_product_effective_revenue <> 0
              THEN x.unscoped_metric_deduction * x.effective_revenue / x.all_product_effective_revenue
            ELSE 0
          END
      ), 0)::numeric(20,4)
    END AS allocated_effective_revenue,
    (
      CASE
        WHEN x.product_effective_revenue <> 0
          THEN x.provider_cogs * x.effective_revenue / x.product_effective_revenue
        WHEN x.cost_allocation_rn = 1
          THEN x.provider_cogs
        ELSE 0
      END
      + CASE
        WHEN x.all_product_effective_revenue <> 0 THEN x.unscoped_cogs * x.effective_revenue / x.all_product_effective_revenue
        WHEN x.all_cost_allocation_rn = 1 THEN x.unscoped_cogs
        ELSE 0
      END
    )::numeric(20,4) AS allocated_cogs
  FROM (
    SELECT
      b.*,
      COALESCE(c.provider_cogs, 0)::numeric(20,4) AS provider_cogs,
      COALESCE(c.unscoped_cogs, 0)::numeric(20,4) AS unscoped_cogs,
      COALESCE(md.provider_metric_deduction, 0)::numeric(20,4) AS provider_metric_deduction,
      COALESCE(md.unscoped_metric_deduction, 0)::numeric(20,4) AS unscoped_metric_deduction,
      COALESCE(r.channel_rebate, 0)::numeric(20,4) AS total_channel_rebate,
      SUM(b.effective_revenue) OVER (
        PARTITION BY b.settlement_month, b.root_account_id, b.product, COALESCE(b.provider, '')
      )::numeric(20,4) AS product_effective_revenue,
      SUM(b.effective_revenue) OVER (
        PARTITION BY b.settlement_month, b.root_account_id, b.product
      )::numeric(20,4) AS all_product_effective_revenue,
      ROW_NUMBER() OVER (
        PARTITION BY b.settlement_month, b.root_account_id, b.product, COALESCE(b.provider, '')
        ORDER BY
          CASE WHEN b.effective_revenue <> 0 THEN 0 ELSE 1 END,
          b.effective_revenue DESC,
          b.sale_id NULLS LAST,
          b.department_id NULLS LAST,
          b.am_id NULLS LAST,
          b.provider NULLS LAST,
          b.source_type NULLS LAST,
          b.item NULLS LAST,
          b.commission_stage NULLS LAST,
          b.activity_month NULLS LAST,
          b.collection_month NULLS LAST,
          b.payable_settlement_month NULLS LAST,
          b.report_date NULLS LAST
      ) AS cost_allocation_rn,
      ROW_NUMBER() OVER (
        PARTITION BY b.settlement_month, b.root_account_id, b.product
        ORDER BY
          CASE WHEN b.effective_revenue <> 0 THEN 0 ELSE 1 END,
          b.effective_revenue DESC,
          b.sale_id NULLS LAST,
          b.department_id NULLS LAST,
          b.am_id NULLS LAST,
          b.provider NULLS LAST,
          b.source_type NULLS LAST,
          b.item NULLS LAST,
          b.commission_stage NULLS LAST,
          b.activity_month NULLS LAST,
          b.collection_month NULLS LAST,
          b.payable_settlement_month NULLS LAST,
          b.report_date NULLS LAST
      ) AS all_cost_allocation_rn
    FROM revenue_base b
    LEFT JOIN LATERAL (
      SELECT
        SUM(CASE
          WHEN NULLIF(TRIM(c.provider), '') IS NULL THEN c.cogs
          ELSE 0
        END) AS unscoped_cogs,
        SUM(CASE
          WHEN NULLIF(TRIM(c.provider), '') IS NOT NULL
           AND NULLIF(TRIM(c.provider), '') = NULLIF(TRIM(b.provider), '')
            THEN c.cogs
          ELSE 0
        END) AS provider_cogs
      FROM v_cost_by_account_product c
      WHERE c.settlement_month = b.settlement_month
        AND c.root_account_id = b.root_account_id
        AND c.product = b.product
    ) c ON true
    LEFT JOIN LATERAL (
      SELECT
        SUM(CASE
          WHEN NULLIF(TRIM(md.provider), '') IS NULL THEN md.deduction_amount
          ELSE 0
        END) AS unscoped_metric_deduction,
        SUM(CASE
          WHEN NULLIF(TRIM(md.provider), '') IS NOT NULL
           AND NULLIF(TRIM(md.provider), '') = NULLIF(TRIM(b.provider), '')
            THEN md.deduction_amount
          ELSE 0
        END) AS provider_metric_deduction
      FROM commission_metric_deduction md
      WHERE md.settlement_month = b.settlement_month
        AND md.root_account_id = b.root_account_id
        AND md.product = b.product
    ) md ON true
    LEFT JOIN qbit_card_channel_rebate r
      ON r.settlement_month = b.settlement_month
     AND r.root_account_id = b.root_account_id
     AND r.product = b.product
     AND COALESCE(r.provider, '') = COALESCE(b.provider, '')
  ) x
),
-- 渠道毛利池：量子卡与同渠道 API 月结实收共用收入、成本、返现后的毛利。
-- 非海外销售二部的池毛利 <= 0 时归 0；海外销售二部保留负毛利。
-- 池毛利按量子卡/API 月结实收在渠道总收入中的占比分摊。
channel_gp_pool AS (
  SELECT
    b.settlement_month,
    b.root_account_id,
    b.provider,
    SUM(CASE
      WHEN b.source_type = 'real_time_processing_fee'
       AND b.product = 'qbit_card'
        THEN b.allocated_effective_revenue
      ELSE 0
    END)::numeric(20,4) AS real_time_effective_revenue,
    SUM(CASE
      WHEN b.product = 'open_api'
       AND b.item = 'api_monthly_settlement_fee'
        THEN b.allocated_effective_revenue
      ELSE 0
    END)::numeric(20,4) AS api_monthly_settlement_effective_revenue,
    SUM(b.allocated_effective_revenue)::numeric(20,4) AS pool_effective_revenue,
    SUM(b.allocated_cogs)::numeric(20,4) AS pool_cogs
  FROM revenue_cost_allocated b
  WHERE b.commission_stage = 'current_payout'
    AND NULLIF(TRIM(b.provider), '') IS NOT NULL
    AND (
      (b.source_type = 'real_time_processing_fee' AND b.product = 'qbit_card')
      OR (b.product = 'open_api' AND b.item = 'api_monthly_settlement_fee')
    )
  GROUP BY
    b.settlement_month,
    b.root_account_id,
    b.provider
),
-- API 月结手续费不按 api_active_time 单独取档，而是继承同一渠道 real_time 收入最高产品的活跃天数。
channel_gp_rate_anchor AS (
  SELECT
    settlement_month,
    root_account_id,
    provider,
    sale_id,
    department_id,
    product AS rate_product
  FROM (
    SELECT
      b.settlement_month,
      b.root_account_id,
      b.provider,
      b.sale_id,
      b.department_id,
      b.product,
      ROW_NUMBER() OVER (
        PARTITION BY b.settlement_month, b.root_account_id, b.provider, b.sale_id, b.department_id
        ORDER BY b.allocated_effective_revenue DESC, b.product
      ) AS rn
    FROM revenue_cost_allocated b
    WHERE b.commission_stage = 'current_payout'
      AND NULLIF(TRIM(b.provider), '') IS NOT NULL
      AND b.source_type = 'real_time_processing_fee'
      AND b.product = 'qbit_card'
  ) ranked
  WHERE rn = 1
),
channel_gp_pool_allocated AS (
  SELECT
    b.*,
    CASE
      WHEN b.source_type = 'real_time_processing_fee'
       AND b.product = 'qbit_card'
       AND b.channel_pool_effective_revenue > 0
        THEN (
          CASE
            WHEN b.department_id = '1851130772357509121'
              THEN b.channel_pool_effective_revenue - b.channel_pool_cogs
            ELSE GREATEST(b.channel_pool_effective_revenue - b.channel_pool_cogs, 0)
          END
          * b.allocated_effective_revenue / b.channel_pool_effective_revenue
        )::numeric(20,4)
      WHEN b.product = 'open_api'
       AND b.item = 'api_monthly_settlement_fee'
       AND b.channel_pool_effective_revenue > 0
        THEN (
          CASE
            WHEN b.department_id = '1851130772357509121'
              THEN b.channel_pool_effective_revenue - b.channel_pool_cogs
            ELSE GREATEST(b.channel_pool_effective_revenue - b.channel_pool_cogs, 0)
          END
          * b.allocated_effective_revenue / b.channel_pool_effective_revenue
        )::numeric(20,4)
      ELSE NULL
    END AS pooled_gp
  FROM (
    SELECT
      b.*,
      SUM(
        CASE
          WHEN b.commission_stage = 'current_payout'
           AND NULLIF(TRIM(b.provider), '') IS NOT NULL
           AND (
             (b.source_type = 'real_time_processing_fee' AND b.product = 'qbit_card')
             OR (b.product = 'open_api' AND b.item = 'api_monthly_settlement_fee')
           )
            THEN b.allocated_effective_revenue
          ELSE 0
        END
      ) OVER (
        PARTITION BY b.settlement_month, b.root_account_id, b.provider
      )::numeric(20,4) AS channel_pool_effective_revenue,
      SUM(
        CASE
          WHEN b.commission_stage = 'current_payout'
           AND NULLIF(TRIM(b.provider), '') IS NOT NULL
           AND (
             (b.source_type = 'real_time_processing_fee' AND b.product = 'qbit_card')
             OR (b.product = 'open_api' AND b.item = 'api_monthly_settlement_fee')
           )
            THEN b.allocated_cogs
          ELSE 0
        END
      ) OVER (
        PARTITION BY b.settlement_month, b.root_account_id, b.provider
      )::numeric(20,4) AS channel_pool_cogs
    FROM revenue_cost_allocated b
  ) b
),
estimate_base_pre_physical_gp AS (
  SELECT
    b.report_date,
    b.settlement_month,
    b.root_account_id,
    b.product,
    b.provider,
    b.item,
    b.source_type,
    b.commission_stage,
    b.sale_id,
    b.department_id,
    b.am_id,
    b.activity_month,
    b.collection_month,
    b.payable_settlement_month,
    b.allocated_effective_revenue AS effective_revenue,
    b.allocated_cogs AS cogs,
    CASE
      -- 量子卡与 API 月结属于渠道池，池 GP 为空时按 0 处理，不能退回逐行 GP。
      WHEN (
        b.source_type = 'real_time_processing_fee'
        AND b.product = 'qbit_card'
      ) OR (
        b.product = 'open_api'
        AND b.item = 'api_monthly_settlement_fee'
      )
        THEN COALESCE(b.pooled_gp, 0)::numeric(20,4)
      WHEN b.department_id = '1851130772357509121'
        THEN (b.allocated_effective_revenue - b.allocated_cogs)::numeric(20,4)
      ELSE GREATEST(b.allocated_effective_revenue - b.allocated_cogs, 0)::numeric(20,4)
    END AS gp,
    CASE
      WHEN b.product = 'open_api'
       AND b.item = 'api_monthly_settlement_fee'
       AND anchor.rate_product = 'qbit_card'
       AND (a.card_active_time IS NULL OR a.card_active_time::date > (b.settlement_month + interval '1 month')::date)
        THEN 0
      WHEN b.product = 'open_api'
       AND b.item = 'api_monthly_settlement_fee'
       AND anchor.rate_product = 'qbit_card'
        THEN ((b.settlement_month + interval '1 month')::date - a.card_active_time::date)
      WHEN b.product = 'open_api'
       AND b.item = 'api_monthly_settlement_fee'
       AND anchor.rate_product = 'crypto'
       AND (a.crypto_active_time IS NULL OR a.crypto_active_time::date > (b.settlement_month + interval '1 month')::date)
        THEN 0
      WHEN b.product = 'open_api'
       AND b.item = 'api_monthly_settlement_fee'
       AND anchor.rate_product = 'crypto'
        THEN ((b.settlement_month + interval '1 month')::date - a.crypto_active_time::date)
      WHEN b.product = 'open_api'
       AND b.item = 'api_monthly_settlement_fee'
       AND anchor.rate_product = 'group_account'
       AND (a.global_active_time IS NULL OR a.global_active_time::date > (b.settlement_month + interval '1 month')::date)
        THEN 0
      WHEN b.product = 'open_api'
       AND b.item = 'api_monthly_settlement_fee'
       AND anchor.rate_product = 'group_account'
        THEN ((b.settlement_month + interval '1 month')::date - a.global_active_time::date)
      WHEN b.product = 'qbit_card'
       AND (a.card_active_time IS NULL OR a.card_active_time::date > (b.settlement_month + interval '1 month')::date)
        THEN 0
      WHEN b.product = 'qbit_card'
        THEN ((b.settlement_month + interval '1 month')::date - a.card_active_time::date)
      WHEN b.product IN ('group_account', 'global_payouts')
       AND (a.global_active_time IS NULL OR a.global_active_time::date > (b.settlement_month + interval '1 month')::date)
        THEN 0
      WHEN b.product IN ('group_account', 'global_payouts')
        THEN ((b.settlement_month + interval '1 month')::date - a.global_active_time::date)
      WHEN b.product = 'crypto'
       AND (a.crypto_active_time IS NULL OR a.crypto_active_time::date > (b.settlement_month + interval '1 month')::date)
        THEN 0
      WHEN b.product = 'crypto'
        THEN ((b.settlement_month + interval '1 month')::date - a.crypto_active_time::date)
      WHEN b.product = 'open_api'
       AND (a.api_active_time IS NULL OR a.api_active_time::date > (b.settlement_month + interval '1 month')::date)
        THEN 0
      WHEN b.product = 'open_api'
        THEN ((b.settlement_month + interval '1 month')::date - a.api_active_time::date)
      WHEN b.product = 'treasury'
       AND (a.treasury_active_time IS NULL OR a.treasury_active_time::date > (b.settlement_month + interval '1 month')::date)
        THEN 0
      WHEN b.product = 'treasury'
        THEN ((b.settlement_month + interval '1 month')::date - a.treasury_active_time::date)
      ELSE NULL
    END AS active_days,
    CASE
      WHEN a.referral_user_id IS NOT NULL AND a.referral_user_id = b.sale_id THEN 'direct'
    ELSE 'non_direct'
    END AS invite_type
  FROM channel_gp_pool_allocated b
  LEFT JOIN "dim"."dim_account_analysis" a
    ON a.account_id = b.root_account_id
   AND a.delete_time IS NULL
  LEFT JOIN channel_gp_rate_anchor anchor
    ON anchor.settlement_month = b.settlement_month
   AND anchor.root_account_id = b.root_account_id
   AND anchor.provider = b.provider
   AND anchor.sale_id IS NOT DISTINCT FROM b.sale_id
   AND anchor.department_id IS NOT DISTINCT FROM b.department_id
),
-- 实体卡毛利在最终输出阶段加到对应渠道的量子卡 GP，不跨渠道分摊。
estimate_base AS (
  SELECT
    b.*
  FROM estimate_base_pre_physical_gp b
),
-- 最终展示前按同一客户/月份/渠道复核毛利：成本始终保留真实分摊结果，非海外销售二部负毛利时仅将 GP 归零。
channel_gp_finalized AS (
  SELECT
    b.report_date,
    b.settlement_month,
    b.root_account_id,
    b.product,
    b.provider,
    b.item,
    b.source_type,
    b.commission_stage,
    b.sale_id,
    b.department_id,
    b.am_id,
    b.activity_month,
    b.collection_month,
    b.payable_settlement_month,
    b.effective_revenue,
    b.cogs AS cogs,
    CASE
      WHEN b.is_channel_pool_row
       AND b.department_id <> '1851130772357509121'
       AND b.final_channel_gp <= 0
        THEN 0::numeric(20,4)
      ELSE b.gp
    END AS gp,
    b.active_days,
    b.invite_type
  FROM (
    SELECT
      e.*,
      (
        (e.source_type = 'real_time_processing_fee' AND e.product = 'qbit_card')
        OR (e.product = 'open_api' AND e.item = 'api_monthly_settlement_fee')
      ) AS is_channel_pool_row,
      SUM(
        CASE
          WHEN (e.source_type = 'real_time_processing_fee' AND e.product = 'qbit_card')
            OR (e.product = 'open_api' AND e.item = 'api_monthly_settlement_fee')
            THEN e.effective_revenue
          ELSE 0
        END
      ) OVER (
        PARTITION BY e.settlement_month, e.root_account_id, e.provider
      )
      - SUM(
        CASE
          WHEN (e.source_type = 'real_time_processing_fee' AND e.product = 'qbit_card')
            OR (e.product = 'open_api' AND e.item = 'api_monthly_settlement_fee')
            THEN e.cogs
          ELSE 0
        END
      ) OVER (
        PARTITION BY e.settlement_month, e.root_account_id, e.provider
      ) AS final_channel_gp
    FROM estimate_base e
  ) b
),
rule_candidates AS (
  SELECT
    b.*,
    COALESCE(r.rule_code, 'NO_MATCHED_RULE') AS rule_code,
    r.commission_base_type,
    COALESCE(r.commission_rate, 0)::numeric(20,6) AS commission_rate,
    ROW_NUMBER() OVER (
      PARTITION BY b.settlement_month, b.root_account_id, b.product, COALESCE(b.provider, ''), COALESCE(b.item, ''), COALESCE(b.sale_id, ''), COALESCE(b.am_id, ''), b.source_type, b.commission_stage
      ORDER BY r.priority ASC, r.id ASC
    ) AS rn
  FROM channel_gp_finalized b
  LEFT JOIN "dim"."dim_sales_commission_rule" r
    ON r.department_id = b.department_id
   AND (r.product IS NULL OR r.product = CASE WHEN b.product = 'global_payouts' THEN 'group_account' ELSE b.product END)
   AND (r.provider IS NULL OR r.provider = b.provider)
   AND (r.item IS NULL OR r.item = b.item)
   AND (r.invite_type = 'all' OR r.invite_type = b.invite_type)
   AND (r.active_days_min IS NULL OR b.active_days >= r.active_days_min)
   AND (r.active_days_max IS NULL OR b.active_days <= r.active_days_max)
   AND b.settlement_month::timestamp >= r.start_time
   AND b.settlement_month::timestamp < r.end_time
   AND r.enabled = true
    AND r.delete_time IS NULL
),
output_rows AS (
  SELECT *
  FROM rule_candidates
  WHERE rn = 1
),
output_final AS (
  SELECT
    o.*,
    p.physical_card_gp,
    ROW_NUMBER() OVER (
      PARTITION BY o.settlement_month, o.root_account_id, o.product, COALESCE(o.provider, '')
      ORDER BY o.effective_revenue DESC, o.source_type, o.item NULLS FIRST
    ) AS physical_gp_target_rn,
    SUM(
      CASE
        WHEN (o.source_type = 'real_time_processing_fee' AND o.product = 'qbit_card')
          OR (o.product = 'open_api' AND o.item = 'api_monthly_settlement_fee')
          THEN o.effective_revenue
        ELSE 0
      END
    ) OVER (
      PARTITION BY o.settlement_month, o.root_account_id, o.provider
    ) AS final_output_revenue,
    SUM(
      CASE
        WHEN (o.source_type = 'real_time_processing_fee' AND o.product = 'qbit_card')
          OR (o.product = 'open_api' AND o.item = 'api_monthly_settlement_fee')
          THEN o.cogs
        ELSE 0
      END
    ) OVER (
      PARTITION BY o.settlement_month, o.root_account_id, o.provider
    ) AS final_output_cogs
  FROM output_rows o
  LEFT JOIN qbit_card_physical_gp p
    ON p.settlement_month = o.settlement_month
   AND p.root_account_id = o.root_account_id
   AND COALESCE(p.provider, '') = COALESCE(o.provider, '')
   AND o.product = 'qbit_card'
),
output_with_physical_card_commission AS (
  SELECT
    o.*,
    CASE
      WHEN o.product = 'qbit_card'
       AND o.physical_gp_target_rn = 1
        THEN COALESCE(o.physical_card_gp, 0)
      ELSE 0
    END::numeric(20,4) AS physical_card_commission_gp,
    CASE
      WHEN o.product = 'qbit_card'
       AND o.physical_gp_target_rn = 1
        THEN CASE
          WHEN o.department_id IN (
            '1740319822094311426',
            '1740319905791647746',
            '2097614575010123778',
            '2097614680696270850',
            '2097614776689037313',
            '2097614875836264450',
            '1740319923059597313',
            '2097615094967676929',
            '2097615188473221122',
            '2097615280722743297',
            '2066369412858433538',
            '2077248232127864834',
            '2028709205416460290',
            '1762301052057112578'
          ) THEN 1::numeric
          ELSE 0::numeric
        END
      ELSE 0::numeric
    END::numeric(10,6) AS physical_card_commission_rate
  FROM output_final o
)
SELECT
  abs(hashtext(concat_ws(':',
    to_char(report_date, 'YYYYMMDD'),
    to_char(settlement_month, 'YYYYMM'),
    root_account_id,
    product,
    COALESCE(provider, ''),
    COALESCE(item, ''),
    COALESCE(sale_id, ''),
    COALESCE(am_id, ''),
    source_type,
    commission_stage
  )))::bigint AS id,
  report_date,
  settlement_month,
  root_account_id,
  product,
  provider,
  item,
  source_type,
  commission_stage,
  sale_id,
  am_id,
  department_id,
  invite_type,
  activity_month,
  collection_month,
  payable_settlement_month,
  effective_revenue,
  -- 成本保留真实分摊结果；负毛利只影响 GP，不清除 cogs。
  cogs,
  (
  CASE
    WHEN (
      (source_type = 'real_time_processing_fee' AND product = 'qbit_card')
      OR (product = 'open_api' AND item = 'api_monthly_settlement_fee')
    )
     AND final_output_revenue > 0
      THEN (
        CASE
          WHEN department_id = '1851130772357509121'
            THEN final_output_revenue - final_output_cogs
          ELSE GREATEST(final_output_revenue - final_output_cogs, 0)
        END
        * effective_revenue / final_output_revenue
      )::numeric(20,4)
      ELSE gp
    END
    + CASE
        WHEN product = 'qbit_card'
         AND physical_gp_target_rn = 1
          THEN COALESCE(physical_card_gp, 0)
        ELSE 0
      END
  )::numeric(20,4) AS gp,
  physical_card_commission_gp AS physical_card_gp,
  physical_card_commission_rate,
  (physical_card_commission_gp * physical_card_commission_rate)::numeric(20,4) AS physical_card_commission,
  -- 常规计佣基数不含实体卡毛利；实体卡毛利通过独立佣金分项计入总佣金。
  (
    CASE
      WHEN commission_base_type = 'actual_fee' THEN effective_revenue
      WHEN (
        (source_type = 'real_time_processing_fee' AND product = 'qbit_card')
        OR (product = 'open_api' AND item = 'api_monthly_settlement_fee')
      )
       AND final_output_revenue > 0
        THEN (
          CASE
            WHEN department_id = '1851130772357509121'
              THEN final_output_revenue - final_output_cogs
            ELSE GREATEST(final_output_revenue - final_output_cogs, 0)
          END
          * effective_revenue / final_output_revenue
        )::numeric(20,4)
      ELSE gp
    END
  )::numeric(20,4) AS commission_base,
  commission_rate,
  (
    (
      CASE
        WHEN commission_base_type = 'actual_fee' THEN effective_revenue
        WHEN (
          (source_type = 'real_time_processing_fee' AND product = 'qbit_card')
          OR (product = 'open_api' AND item = 'api_monthly_settlement_fee')
        )
         AND final_output_revenue > 0
          THEN (
            CASE
              WHEN department_id = '1851130772357509121'
                THEN final_output_revenue - final_output_cogs
              ELSE GREATEST(final_output_revenue - final_output_cogs, 0)
            END
            * effective_revenue / final_output_revenue
          )::numeric(20,4)
        ELSE gp
      END
    ) * commission_rate
    + physical_card_commission_gp * physical_card_commission_rate
  )::numeric(20,4) AS estimated_commission,
  active_days,
  rule_code,
  now() AS refreshed_at
FROM output_with_physical_card_commission
WITH DATA
DISTRIBUTED BY (id);

ALTER MATERIALIZED VIEW "dws"."mv_sales_commission_recent_estimate"
  OWNER TO "flink_cdc_user";

COMMENT ON MATERIALIZED VIEW "dws"."mv_sales_commission_recent_estimate" IS '销售佣金8号前预估物化视图 v3，含实体卡毛利、实体卡费率和实体卡佣金分项；实体卡佣金计入总预估佣金。';

CREATE INDEX IF NOT EXISTS "idx_mv_sales_commission_recent_estimate_query" ON "dws"."mv_sales_commission_recent_estimate" (
  "settlement_month",
  "sale_id",
  "am_id",
  "commission_stage"
);

CREATE INDEX IF NOT EXISTS "idx_mv_sales_commission_recent_estimate_payable" ON "dws"."mv_sales_commission_recent_estimate" (
  "payable_settlement_month",
  "sale_id",
  "am_id"
);

CREATE INDEX IF NOT EXISTS "idx_mv_sales_commission_recent_estimate_account" ON "dws"."mv_sales_commission_recent_estimate" (
  "root_account_id",
  "settlement_month"
);
