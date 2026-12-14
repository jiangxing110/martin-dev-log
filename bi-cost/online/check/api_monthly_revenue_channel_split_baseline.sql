-- API 月度实收渠道拆分改造前的受影响视图基线。
-- 只读查询：改造前执行并导出所有结果；改造后用相同月份重跑比较。
-- 范围：指定 4 个客户，2026-10/11 结算月；只查本次涉及的两个预估视图。

-- 1. 销售佣金预估视图：当前各产品收入、成本、GP 和预计佣金。
SELECT
    settlement_month,
    root_account_id,
    sale_id,
    am_id,
    product,
    provider,
    item,
    source_type,
    commission_stage,
    SUM(effective_revenue) AS effective_revenue,
    SUM(cogs) AS cogs,
    SUM(gp) AS gp,
    SUM(commission_base) AS commission_base,
    SUM(estimated_commission) AS estimated_commission,
    MAX(refreshed_at) AS refreshed_at
FROM dws.mv_sales_commission_recent_estimate
WHERE root_account_id IN (
        '4872aff8-4011-48f9-ad44-d1092065614d',
        'f67cd913-4d76-47bf-b6f6-02c7531a2a69',
        'c8185d4a-1cf5-4730-a2d4-7f9fc80944a1',
        '6c6f6318-0343-4e70-b3ee-b9081994257d'
    )
  AND settlement_month IN (DATE '2026-10-01', DATE '2026-11-01')
  AND product IN ('open_api', 'crypto', 'group_account', 'qbit_card')
  AND (item IN ('api_monthly_fee', 'api_monthly_settlement_fee') OR item IS NULL)
GROUP BY settlement_month, root_account_id, sale_id, am_id, product, provider, item,
         source_type, commission_stage
ORDER BY settlement_month, root_account_id, sale_id, am_id, product, provider, item,
         source_type, commission_stage;

-- 2. 合伙人毛利预估视图：当前各客户/产品的收入、成本和毛利。
SELECT
    settlement_month,
    root_account_referral_id AS partner_id,
    root_account_id,
    product,
    source_product,
    provider,
    item,
    source_type,
    SUM(effective_revenue) AS effective_revenue,
    SUM(cogs) AS cogs,
    SUM(gp) AS gp,
    MAX(refreshed_at) AS refreshed_at
FROM dws.mv_partner_account_profit_recent_estimate
WHERE root_account_id IN (
        '4872aff8-4011-48f9-ad44-d1092065614d',
        'f67cd913-4d76-47bf-b6f6-02c7531a2a69',
        'c8185d4a-1cf5-4730-a2d4-7f9fc80944a1',
        '6c6f6318-0343-4e70-b3ee-b9081994257d'
    )
  AND settlement_month IN (DATE '2026-10-01', DATE '2026-11-01')
  AND (item IN ('api_monthly_fee', 'api_monthly_settlement_fee') OR item IS NULL)
GROUP BY settlement_month, root_account_referral_id, root_account_id,
         product, source_product, provider, item, source_type
ORDER BY settlement_month, partner_id, root_account_id,
         product, source_product, provider, item, source_type;

