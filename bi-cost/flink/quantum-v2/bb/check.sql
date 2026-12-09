--********************************************************************--
-- Author:         Codex
-- Created Time:   2026-07-20
-- Updated Time:   2026-12-09 16:00:14
-- Description:    BB V2 成本口径独立排查 SQL
-- Purpose:
--   1. 不依赖 bi_month 脚本中的 tmp_* 临时表，可单独执行。
--   2. 优先排查差异大的 Dollar Volume / Volume Fee Cost。
--   3. 优先排查为 0 的 Refund 三项。
-- Usage:
--   1. 修改 params 中的 start_time / end_time。
--   2. 分段执行每个 SELECT，部分客户端不支持一次执行多个结果集。
--********************************************************************--

-- =========================================================
-- 1. DWS 当前成本项汇总：对齐 query_bb_card_cost_detail_v2.sql
-- =========================================================

WITH params AS (
    SELECT
        DATE '2026-07-01' AS start_date,
        DATE '2026-08-01' AS end_date
),
bb_base AS (
    SELECT
        COALESCE(SUM(bb.m_dom_auth_count * 0.1090), 0) AS mastercard_domestic_count_fee,
        COALESCE(SUM(bb.m_int_auth_count * 0.4845), 0) AS mastercard_international_count_fee,
        COALESCE(SUM(bb.v_dom_auth_count * 0.0725), 0) AS visa_domestic_count_fee,
        COALESCE(SUM(bb.v_int_auth_count * 0.4770), 0) AS visa_international_count_fee,
        COALESCE(SUM(bb.av_m_dom_count * 0.1090), 0) AS ac_mastercard_domestic_count_fee,
        COALESCE(SUM(bb.av_m_int_count * 0.4845), 0) AS ac_mastercard_international_count_fee,
        COALESCE(SUM(bb.av_v_dom_count * 0.0725), 0) AS ac_visa_domestic_count_fee,
        COALESCE(SUM(bb.av_v_int_count * 0.4770), 0) AS ac_visa_international_count_fee,

        COALESCE(SUM(bb.m_int_reversal_count * 0.7190), 0) AS mastercard_international_reversal_fee,
        COALESCE(SUM(bb.v_int_reversal_count * 0.7140), 0) AS visa_international_reversal_fee,
        COALESCE(SUM(bb.dom_reversal_count * 0.1780), 0) AS domestic_reversal_fee,
        COALESCE(SUM(bb.m_int_refund_count * 0.4845), 0) AS mastercard_international_refund_fee,
        COALESCE(SUM(bb.v_int_refund_count * 0.4770), 0) AS visa_international_refund_fee,
        COALESCE(SUM(bb.dom_decline_count * 0.0890), 0) AS domestic_decline_fee,


        COALESCE(SUM(bb.m_dom_clearing_vol * 0.0021), 0) AS mastercard_domestic_dollar_volume_fee,
        COALESCE(SUM(bb.m_int_clearing_vol * 0.0111), 0) AS mastercard_international_dollar_volume_fee,
        COALESCE(SUM(bb.v_dom_clearing_vol * 0.0016), 0) AS visa_domestic_dollar_volume_fee,
        COALESCE(SUM(bb.v_int_clearing_vol * 0.0116), 0) AS visa_international_dollar_volume_fee,

        COALESCE(SUM(CASE WHEN bb.report_date >= DATE '2026-11-01' THEN bb.m_int_decline_count * 0.3 ELSE bb.m_int_decline_count * 0.3595 END), 0) AS mastercard_international_decline_fee,
        COALESCE(SUM(bb.v_int_decline_count * 0.3570), 0) AS visa_international_decline_fee,
        COALESCE(SUM(bb.dom_refund_count * 0.1090), 0) AS domestic_refund_fee,

        COALESCE(SUM(CASE WHEN bb.report_date >= DATE '2026-11-01' THEN bb.ac_m_int_decline_count * 0.3 ELSE bb.ac_m_int_decline_count * 0.3595 END), 0) AS ac_mastercard_international_decline_fee,
        COALESCE(SUM(bb.ac_v_int_decline_count * 0.3570), 0) AS ac_visa_international_decline_fee,
        COALESCE(SUM(bb.ac_dom_decline_count * 0.0890), 0) AS ac_domestic_decline_fee,

        COALESCE(SUM(bb.active_card_count * 0.1), 0) AS active_card_account_fee,
        COALESCE(SUM(bb.total_net_amount), 0) AS total_net_amount,
        COALESCE(SUM(bb.cost_fixed_fee), 0) AS fixed_fee
    FROM dws.dws_bb_card_finance_daily_v2_p bb
    CROSS JOIN params p
    WHERE bb.delete_time IS NULL
      AND bb.report_date >= p.start_date
      AND bb.report_date < p.end_date
),
bb_detail AS (
    SELECT
        *,
        CASE
            WHEN total_net_amount = 0 THEN 0
            WHEN total_net_amount <= 5000000 THEN total_net_amount * 0.0055
            WHEN total_net_amount <= 10000000 THEN 5000000 * 0.0055 + (total_net_amount - 5000000) * 0.0045
            ELSE 5000000 * 0.0055 + 5000000 * 0.0045 + (total_net_amount - 10000000) * 0.004
        END AS volume_fee_cost
    FROM bb_base
),
bb_cost_item AS (
    SELECT 1 AS sort_no, 'Mastercard Domestic Count Fee' AS cost_item, mastercard_domestic_count_fee AS cost_amount FROM bb_detail
    UNION ALL SELECT 2, 'Mastercard International Count Fee', mastercard_international_count_fee FROM bb_detail
    UNION ALL SELECT 3, 'VISA Domestic Count Fee', visa_domestic_count_fee FROM bb_detail
    UNION ALL SELECT 4, 'VISA International Count Fee', visa_international_count_fee FROM bb_detail
    UNION ALL SELECT 5, 'AC Mastercard Domestic Count Fee', ac_mastercard_domestic_count_fee FROM bb_detail
    UNION ALL SELECT 6, 'AC Mastercard International Count Fee', ac_mastercard_international_count_fee FROM bb_detail
    UNION ALL SELECT 7, 'AC VISA Domestic Count Fee', ac_visa_domestic_count_fee FROM bb_detail
    UNION ALL SELECT 8, 'AC VISA International Count Fee', ac_visa_international_count_fee FROM bb_detail
    UNION ALL SELECT 9, 'Mastercard Domestic Dollar Volume Fee', mastercard_domestic_dollar_volume_fee FROM bb_detail
    UNION ALL SELECT 10, 'Mastercard International Dollar Volume Fee', mastercard_international_dollar_volume_fee FROM bb_detail
    UNION ALL SELECT 11, 'Visa Domestic Dollar Volume Fee', visa_domestic_dollar_volume_fee FROM bb_detail
    UNION ALL SELECT 12, 'Visa International Dollar Volume Fee', visa_international_dollar_volume_fee FROM bb_detail
    UNION ALL SELECT 13, 'Mastercard International Reversal Fee', mastercard_international_reversal_fee FROM bb_detail
    UNION ALL SELECT 14, 'Visa International Reversal Fee', visa_international_reversal_fee FROM bb_detail
    UNION ALL SELECT 15, 'Domestic Reversal Fee', domestic_reversal_fee FROM bb_detail
    UNION ALL SELECT 16, 'Mastercard International Refund Fee', mastercard_international_refund_fee FROM bb_detail
    UNION ALL SELECT 17, 'VISA International Refund Fee', visa_international_refund_fee FROM bb_detail
    UNION ALL SELECT 18, 'Domestic Refund Fee', domestic_refund_fee FROM bb_detail
    UNION ALL SELECT 19, 'Mastercard International Decline Fee', mastercard_international_decline_fee FROM bb_detail
    UNION ALL SELECT 20, 'Visa International Decline Fee', visa_international_decline_fee FROM bb_detail
    UNION ALL SELECT 21, 'Domestic Decline Fee', domestic_decline_fee FROM bb_detail
    UNION ALL SELECT 22, 'AC Mastercard International Decline Fee', ac_mastercard_international_decline_fee FROM bb_detail
    UNION ALL SELECT 23, 'AC Visa International Decline Fee', ac_visa_international_decline_fee FROM bb_detail
    UNION ALL SELECT 24, 'AC Domestic Decline Fee', ac_domestic_decline_fee FROM bb_detail
    UNION ALL SELECT 25, 'Active Card Account Fee', active_card_account_fee FROM bb_detail
    UNION ALL SELECT 26, 'Volume Fee Cost', volume_fee_cost FROM bb_detail
    UNION ALL SELECT 27, 'Fixed Fee', fixed_fee FROM bb_detail
),
result_detail AS (
    SELECT
        sort_no,
        cost_item,
        CAST(COALESCE(cost_amount, 0) AS NUMERIC(20, 4)) AS cost_amount
    FROM bb_cost_item

    UNION ALL

    SELECT
        999 AS sort_no,
        'TOTAL' AS cost_item,
        CAST(COALESCE(SUM(cost_amount), 0) AS NUMERIC(20, 4)) AS cost_amount
    FROM bb_cost_item
)
SELECT
    cost_item,
    cost_amount
FROM result_detail
ORDER BY sort_no;


-- =========================================================
-- 2. Refund 专项排查：raw -> dwm -> dws
-- 如果 raw 有值但 dwm 为 0，先重跑 DWM transaction batch。
-- 如果 dwm 有值但 dws 为 0，先重跑 DWS finance daily batch。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-06-01 00:00:00' AS start_time,
        TIMESTAMP '2026-07-01 00:00:00' AS end_time
),
raw_refund_by_post_date AS (
    SELECT
        'raw_refund_by_post_date' AS layer,
        COUNT(DISTINCT CASE WHEN RIGHT(s.raw_data::json->>'txnLocation', 2) NOT IN ('US', 'USA') AND c."type" = 'Master' THEN t.source_id END) AS master_int_refund_count,
        COUNT(DISTINCT CASE WHEN RIGHT(s.raw_data::json->>'txnLocation', 2) NOT IN ('US', 'USA') AND c."type" = 'VISA' THEN t.source_id END) AS visa_int_refund_count,
        COUNT(DISTINCT CASE WHEN RIGHT(s.raw_data::json->>'txnLocation', 2) IN ('US', 'USA') AND c."type" IN ('Master', 'VISA') THEN t.source_id END) AS dom_refund_count
    FROM public.quantum_card_transaction_extend_p t
    INNER JOIN public."qbitCard" c
        ON c."id" = t.card_id
    INNER JOIN ods.ods_qbit_card_settlement s
        ON t.card_transaction_id::text = s.qbit_card_transaction_id
    CROSS JOIN params p
    WHERE t.channel_provision = 'BLUEBANC'
      AND t.delete_time IS NULL
      AND t.type = 'Credit'
      AND c."type" IN ('Master', 'VISA')
      AND (t.detail IS NULL OR t.detail NOT LIKE 'AUTO CLASS CAR RENTAL%')
      AND s.delete_time IS NULL
      AND s.provider = 'BlueBancCard'
      AND s.transaction_type = 'refund.clearing'
      AND s.raw_data::json->>'responseCode' = 'APPROVE'
      AND CAST(s.raw_data::json->>'postDate' AS timestamp) >= p.start_time
      AND CAST(s.raw_data::json->>'postDate' AS timestamp) < p.end_time
      AND s.id NOT IN (
          '234e26db-0e1d-424f-952b-053ab2e42d30',
          '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
          '711e7995-ea26-499f-a1c5-9e4faf15f31f',
          '5e974989-8792-401f-93b6-b107e0b46e51',
          '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
          'a97006e9-2609-4e70-a165-2ae6b9f49689',
          'ad861604-ff4f-4cd1-997e-fe613c67970e',
          '37959ee2-880f-49ea-8d74-976a69382c90',
          'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
          'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
          '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
          '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
          'cff4d9c4-ee01-43fa-9518-62872afbbe91',
          '160b403b-2a16-4b43-afac-a3b37916c968',
          '0fd4e8ed-e208-44e5-b463-ece053a915f3',
          '4a63f4ec-637e-4627-a668-5339fe64b9be'
      )
),
dwm_refund_by_post_date AS (
    SELECT
        'dwm_refund_by_post_date' AS layer,
        COUNT(DISTINCT CASE WHEN card_org = 'Master' AND settle_country NOT IN ('US', 'USA') THEN source_id END) AS master_int_refund_count,
        COUNT(DISTINCT CASE WHEN card_org = 'VISA' AND settle_country NOT IN ('US', 'USA') THEN source_id END) AS visa_int_refund_count,
        COUNT(DISTINCT CASE WHEN settle_country IN ('US', 'USA') THEN source_id END) AS dom_refund_count
    FROM dwm.dwm_bb_card_transaction_detail_v2_p t
    CROSS JOIN params p
    WHERE t.delete_time IS NULL
      AND t.business_type = 'Credit'
      AND t.transaction_type = 'refund.clearing'
      AND t.resp_code = 'APPROVE'
      AND t.settlement_post_date >= p.start_time
      AND t.settlement_post_date < p.end_time
      AND t.settlement_id NOT IN (
          '234e26db-0e1d-424f-952b-053ab2e42d30',
          '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
          '711e7995-ea26-499f-a1c5-9e4faf15f31f',
          '5e974989-8792-401f-93b6-b107e0b46e51',
          '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
          'a97006e9-2609-4e70-a165-2ae6b9f49689',
          'ad861604-ff4f-4cd1-997e-fe613c67970e',
          '37959ee2-880f-49ea-8d74-976a69382c90',
          'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
          'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
          '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
          '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
          'cff4d9c4-ee01-43fa-9518-62872afbbe91',
          '160b403b-2a16-4b43-afac-a3b37916c968',
          '0fd4e8ed-e208-44e5-b463-ece053a915f3',
          '4a63f4ec-637e-4627-a668-5339fe64b9be'
      )
),
dws_refund_by_report_date AS (
    SELECT
        'dws_refund_by_report_date' AS layer,
        COALESCE(SUM(m_int_refund_count), 0) AS master_int_refund_count,
        COALESCE(SUM(v_int_refund_count), 0) AS visa_int_refund_count,
        COALESCE(SUM(dom_refund_count), 0) AS dom_refund_count
    FROM dws.dws_bb_card_finance_daily_v2_p d
    CROSS JOIN params p
    WHERE d.delete_time IS NULL
      AND d.report_date >= CAST(p.start_time AS date)
      AND d.report_date < CAST(p.end_time AS date)
)
SELECT *
FROM raw_refund_by_post_date
UNION ALL
SELECT *
FROM dwm_refund_by_post_date
UNION ALL
SELECT *
FROM dws_refund_by_report_date;

-- =========================================================
-- 3. 大差异专项排查：Dollar Volume / Volume Fee Cost
-- 看 16 个手工排除 settlement id 对金额差异的贡献。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-06-01 00:00:00' AS start_time,
        TIMESTAMP '2026-07-01 00:00:00' AS end_time
),
dwm_amount AS (
    SELECT
        COUNT(*) AS settlement_rows,
        SUM(CASE WHEN settlement_id IN (
            '234e26db-0e1d-424f-952b-053ab2e42d30',
            '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
            '711e7995-ea26-499f-a1c5-9e4faf15f31f',
            '5e974989-8792-401f-93b6-b107e0b46e51',
            '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
            'a97006e9-2609-4e70-a165-2ae6b9f49689',
            'ad861604-ff4f-4cd1-997e-fe613c67970e',
            '37959ee2-880f-49ea-8d74-976a69382c90',
            'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
            'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
            '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
            '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
            'cff4d9c4-ee01-43fa-9518-62872afbbe91',
            '160b403b-2a16-4b43-afac-a3b37916c968',
            '0fd4e8ed-e208-44e5-b463-ece053a915f3',
            '4a63f4ec-637e-4627-a668-5339fe64b9be'
        ) THEN 1 ELSE 0 END) AS excluded_rows,
        COALESCE(SUM(CASE WHEN card_org = 'Master' AND settle_country IN ('US', 'USA') AND transaction_type = 'authorization.clearing' AND resp_code = 'APPROVE' THEN -billing_amount ELSE 0 END), 0) AS m_dom_vol_before_exclude,
        COALESCE(SUM(CASE WHEN card_org = 'Master' AND settle_country NOT IN ('US', 'USA') AND transaction_type = 'authorization.clearing' AND resp_code = 'APPROVE' THEN -billing_amount ELSE 0 END), 0) AS m_int_vol_before_exclude,
        COALESCE(SUM(CASE WHEN card_org = 'VISA' AND settle_country IN ('US', 'USA') AND transaction_type = 'authorization.clearing' AND resp_code = 'APPROVE' THEN -billing_amount ELSE 0 END), 0) AS v_dom_vol_before_exclude,
        COALESCE(SUM(CASE WHEN card_org = 'VISA' AND settle_country NOT IN ('US', 'USA') AND transaction_type = 'authorization.clearing' AND resp_code = 'APPROVE' THEN -billing_amount ELSE 0 END), 0) AS v_int_vol_before_exclude,
        COALESCE(SUM(CASE WHEN card_org = 'Master' AND settle_country IN ('US', 'USA') AND transaction_type = 'authorization.clearing' AND resp_code = 'APPROVE' AND settlement_id NOT IN (
            '234e26db-0e1d-424f-952b-053ab2e42d30', '82ff7fa6-8035-4c7b-8c18-ace860c3dfae', '711e7995-ea26-499f-a1c5-9e4faf15f31f', '5e974989-8792-401f-93b6-b107e0b46e51', '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72', 'a97006e9-2609-4e70-a165-2ae6b9f49689', 'ad861604-ff4f-4cd1-997e-fe613c67970e', '37959ee2-880f-49ea-8d74-976a69382c90', 'bebf7744-ed33-46cd-8ca6-40bc43d928eb', 'ece578c8-e8c1-46ec-83b9-116ea049a2e8', '69e04460-0cb4-4d9d-9001-2b786cfc3d7b', '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470', 'cff4d9c4-ee01-43fa-9518-62872afbbe91', '160b403b-2a16-4b43-afac-a3b37916c968', '0fd4e8ed-e208-44e5-b463-ece053a915f3', '4a63f4ec-637e-4627-a668-5339fe64b9be'
        ) THEN -billing_amount ELSE 0 END), 0) AS m_dom_vol_after_exclude,
        COALESCE(SUM(CASE WHEN card_org = 'Master' AND settle_country NOT IN ('US', 'USA') AND transaction_type = 'authorization.clearing' AND resp_code = 'APPROVE' AND settlement_id NOT IN (
            '234e26db-0e1d-424f-952b-053ab2e42d30', '82ff7fa6-8035-4c7b-8c18-ace860c3dfae', '711e7995-ea26-499f-a1c5-9e4faf15f31f', '5e974989-8792-401f-93b6-b107e0b46e51', '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72', 'a97006e9-2609-4e70-a165-2ae6b9f49689', 'ad861604-ff4f-4cd1-997e-fe613c67970e', '37959ee2-880f-49ea-8d74-976a69382c90', 'bebf7744-ed33-46cd-8ca6-40bc43d928eb', 'ece578c8-e8c1-46ec-83b9-116ea049a2e8', '69e04460-0cb4-4d9d-9001-2b786cfc3d7b', '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470', 'cff4d9c4-ee01-43fa-9518-62872afbbe91', '160b403b-2a16-4b43-afac-a3b37916c968', '0fd4e8ed-e208-44e5-b463-ece053a915f3', '4a63f4ec-637e-4627-a668-5339fe64b9be'
        ) THEN -billing_amount ELSE 0 END), 0) AS m_int_vol_after_exclude,
        COALESCE(SUM(CASE WHEN card_org = 'VISA' AND settle_country IN ('US', 'USA') AND transaction_type = 'authorization.clearing' AND resp_code = 'APPROVE' AND settlement_id NOT IN (
            '234e26db-0e1d-424f-952b-053ab2e42d30', '82ff7fa6-8035-4c7b-8c18-ace860c3dfae', '711e7995-ea26-499f-a1c5-9e4faf15f31f', '5e974989-8792-401f-93b6-b107e0b46e51', '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72', 'a97006e9-2609-4e70-a165-2ae6b9f49689', 'ad861604-ff4f-4cd1-997e-fe613c67970e', '37959ee2-880f-49ea-8d74-976a69382c90', 'bebf7744-ed33-46cd-8ca6-40bc43d928eb', 'ece578c8-e8c1-46ec-83b9-116ea049a2e8', '69e04460-0cb4-4d9d-9001-2b786cfc3d7b', '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470', 'cff4d9c4-ee01-43fa-9518-62872afbbe91', '160b403b-2a16-4b43-afac-a3b37916c968', '0fd4e8ed-e208-44e5-b463-ece053a915f3', '4a63f4ec-637e-4627-a668-5339fe64b9be'
        ) THEN -billing_amount ELSE 0 END), 0) AS v_dom_vol_after_exclude,
        COALESCE(SUM(CASE WHEN card_org = 'VISA' AND settle_country NOT IN ('US', 'USA') AND transaction_type = 'authorization.clearing' AND resp_code = 'APPROVE' AND settlement_id NOT IN (
            '234e26db-0e1d-424f-952b-053ab2e42d30', '82ff7fa6-8035-4c7b-8c18-ace860c3dfae', '711e7995-ea26-499f-a1c5-9e4faf15f31f', '5e974989-8792-401f-93b6-b107e0b46e51', '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72', 'a97006e9-2609-4e70-a165-2ae6b9f49689', 'ad861604-ff4f-4cd1-997e-fe613c67970e', '37959ee2-880f-49ea-8d74-976a69382c90', 'bebf7744-ed33-46cd-8ca6-40bc43d928eb', 'ece578c8-e8c1-46ec-83b9-116ea049a2e8', '69e04460-0cb4-4d9d-9001-2b786cfc3d7b', '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470', 'cff4d9c4-ee01-43fa-9518-62872afbbe91', '160b403b-2a16-4b43-afac-a3b37916c968', '0fd4e8ed-e208-44e5-b463-ece053a915f3', '4a63f4ec-637e-4627-a668-5339fe64b9be'
        ) THEN -billing_amount ELSE 0 END), 0) AS v_int_vol_after_exclude
    FROM dwm.dwm_bb_card_transaction_detail_v2_p t
    CROSS JOIN params p
    WHERE t.delete_time IS NULL
      AND t.original_completion_time >= p.start_time
      AND t.original_completion_time < p.end_time
      AND t.business_type IN ('Credit', 'Consumption')
)
SELECT
    settlement_rows,
    excluded_rows,
    m_dom_vol_before_exclude * 0.0021 AS m_dom_fee_before_exclude,
    m_dom_vol_after_exclude * 0.0021 AS m_dom_fee_after_exclude,
    (m_dom_vol_before_exclude - m_dom_vol_after_exclude) * 0.0021 AS m_dom_fee_excluded_delta,
    m_int_vol_before_exclude * 0.0111 AS m_int_fee_before_exclude,
    m_int_vol_after_exclude * 0.0111 AS m_int_fee_after_exclude,
    (m_int_vol_before_exclude - m_int_vol_after_exclude) * 0.0111 AS m_int_fee_excluded_delta,
    v_dom_vol_before_exclude * 0.0016 AS v_dom_fee_before_exclude,
    v_dom_vol_after_exclude * 0.0016 AS v_dom_fee_after_exclude,
    (v_dom_vol_before_exclude - v_dom_vol_after_exclude) * 0.0016 AS v_dom_fee_excluded_delta,
    v_int_vol_before_exclude * 0.0116 AS v_int_fee_before_exclude,
    v_int_vol_after_exclude * 0.0116 AS v_int_fee_after_exclude,
    (v_int_vol_before_exclude - v_int_vol_after_exclude) * 0.0116 AS v_int_fee_excluded_delta
FROM dwm_amount;

-- =========================================================
-- 4. Refund 三项：DWM 结果 vs 原始月度 SQL 源表结果
-- 两段查询使用同一月份、同一 postDate 条件，便于定位 DWM 是否漏数。
-- =========================================================

-- 4.1 基于 DWM 计算
WITH params AS (
    SELECT
        TIMESTAMP '2026-06-01 00:00:00' AS post_start,
        TIMESTAMP '2026-07-01 00:00:00' AS post_end
)
SELECT
    'DWM' AS source_layer,
    COUNT(DISTINCT CASE
        WHEN card_org = 'Master'
         AND settle_country NOT IN ('US', 'USA')
        THEN source_id
    END) AS master_int_refund_count,
    COUNT(DISTINCT CASE
        WHEN card_org = 'VISA'
         AND settle_country NOT IN ('US', 'USA')
        THEN source_id
    END) AS visa_int_refund_count,
    COUNT(DISTINCT CASE
        WHEN card_org IN ('Master', 'VISA')
         AND settle_country IN ('US', 'USA')
        THEN source_id
    END) AS dom_refund_count
FROM dwm.dwm_bb_card_transaction_detail_v2_p t
CROSS JOIN params p
WHERE t.delete_time IS NULL
  AND t.business_type = 'Credit'
  AND t.transaction_type = 'refund.clearing'
  AND t.resp_code = 'APPROVE'
  AND t.settlement_post_date >= p.post_start
  AND t.settlement_post_date < p.post_end
  AND t.settlement_id NOT IN (
      '234e26db-0e1d-424f-952b-053ab2e42d30',
      '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
      '711e7995-ea26-499f-a1c5-9e4faf15f31f',
      '5e974989-8792-401f-93b6-b107e0b46e51',
      '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
      'a97006e9-2609-4e70-a165-2ae6b9f49689',
      'ad861604-ff4f-4cd1-997e-fe613c67970e',
      '37959ee2-880f-49ea-8d74-976a69382c90',
      'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
      'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
      '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
      '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
      'cff4d9c4-ee01-43fa-9518-62872afbbe91',
      '160b403b-2a16-4b43-afac-a3b37916c968',
      '0fd4e8ed-e208-44e5-b463-ece053a915f3',
      '4a63f4ec-637e-4627-a668-5339fe64b9be'
  );

-- =========================================================
-- 6.3 验证 settle_end 过宽是否造成 Dollar Volume 偏高
-- 只计算原始五月 SQL 不包含、但上一版 DWM 包含的 createTime 区间：
-- [2026-06-09, 2026-07-01)。结果应直接与“当前 - Excel”比较。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 00:00:00' AS month_start,
        TIMESTAMP '2026-06-01 00:00:00' AS month_end,
        TIMESTAMP '2026-06-09 00:00:00' AS extra_settle_start,
        TIMESTAMP '2026-07-01 00:00:00' AS extra_settle_end
),
excluded_settlement AS (
    SELECT unnest(ARRAY[
        '234e26db-0e1d-424f-952b-053ab2e42d30',
        '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
        '711e7995-ea26-499f-a1c5-9e4faf15f31f',
        '5e974989-8792-401f-93b6-b107e0b46e51',
        '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
        'a97006e9-2609-4e70-a165-2ae6b9f49689',
        'ad861604-ff4f-4cd1-997e-fe613c67970e',
        '37959ee2-880f-49ea-8d74-976a69382c90',
        'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
        'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
        '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
        '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
        'cff4d9c4-ee01-43fa-9518-62872afbbe91',
        '160b403b-2a16-4b43-afac-a3b37916c968',
        '0fd4e8ed-e208-44e5-b463-ece053a915f3',
        '4a63f4ec-637e-4627-a668-5339fe64b9be'
    ]) AS settlement_id
),
extra_settlement AS MATERIALIZED (
    SELECT
        s."id"::text AS settlement_id,
        s."qbitCardTransactionId"::text AS qbit_card_transaction_id,
        s."transactionType" AS transaction_type,
        s."billingAmount"::numeric AS billing_amount,
        s."rawData"->>'responseCode' AS response_code,
        RIGHT(s."rawData"->>'txnLocation', 2) AS settle_country
    FROM public."qbitCardSettlement" s
    CROSS JOIN params p
    WHERE s."provider" = 'BlueBancCard'
      AND s."createTime" >= p.extra_settle_start
      AND s."createTime" < p.extra_settle_end
      AND s."transactionType" IN ('authorization.clearing', 'refund.clearing')
      AND s."rawData"::text NOT LIKE '%\\u0000%'
),
extra_amount AS (
    SELECT
        c."type" AS card_org,
        CASE
            WHEN s.settle_country IN ('US', 'USA') THEN 'Domestic'
            ELSE 'International'
        END AS region,
        -SUM(s.billing_amount) AS net_amount
    FROM public.quantum_card_transaction_extend_p t
    INNER JOIN public."qbitCard" c ON c."id" = t.card_id
    INNER JOIN extra_settlement s
        ON t.card_transaction_id::text = s.qbit_card_transaction_id
    CROSS JOIN params p
    WHERE t.channel_provision = 'BLUEBANC'
      AND t.delete_time IS NULL
      AND t.type IN ('Credit', 'Consumption')
      AND t.original_completion_time >= p.month_start
      AND t.original_completion_time < p.month_end
      AND t.detail NOT LIKE 'AUTO CLASS CAR RENTAL%'
      AND c."type" IN ('Master', 'VISA')
      AND s.response_code = 'APPROVE'
      AND NOT EXISTS (
          SELECT 1
          FROM excluded_settlement e
          WHERE e.settlement_id = s.settlement_id
      )
    GROUP BY c."type", region
),
result AS (
    SELECT
        'Mastercard Domestic Dollar Volume Fee' AS cost_item,
        COALESCE(SUM(net_amount) FILTER (WHERE card_org = 'Master' AND region = 'Domestic'), 0) * 0.0021 AS extra_cost
    FROM extra_amount
    UNION ALL
    SELECT
        'Mastercard International Dollar Volume Fee',
        COALESCE(SUM(net_amount) FILTER (WHERE card_org = 'Master' AND region = 'International'), 0) * 0.0111
    FROM extra_amount
    UNION ALL
    SELECT
        'Visa Domestic Dollar Volume Fee',
        COALESCE(SUM(net_amount) FILTER (WHERE card_org = 'VISA' AND region = 'Domestic'), 0) * 0.0016
    FROM extra_amount
    UNION ALL
    SELECT
        'Visa International Dollar Volume Fee',
        COALESCE(SUM(net_amount) FILTER (WHERE card_org = 'VISA' AND region = 'International'), 0) * 0.0116
    FROM extra_amount
    UNION ALL
    SELECT
        'Extra Total Net Amount',
        COALESCE(SUM(net_amount), 0)
    FROM extra_amount
    UNION ALL
    SELECT
        'Expected Volume Fee Cost Impact',
        COALESCE(SUM(net_amount), 0) * 0.004
    FROM extra_amount
)
SELECT cost_item, ROUND(extra_cost, 6) AS extra_cost
FROM result
ORDER BY cost_item;

-- =========================================================
-- 6.7 只读基于 DWM 复现五月 q1/q2/q4，不写入/清洗 DWS
-- 用于判断剩余 Count/Reversal 差额发生在 DWM 还是 DWS。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 08:00:00' AS txn_start,
        TIMESTAMP '2026-06-01 08:00:00' AS txn_end
),
base AS MATERIALIZED (
    SELECT
        d.*,
        COALESCE(d.settlement_id IN (
            '234e26db-0e1d-424f-952b-053ab2e42d30',
            '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
            '711e7995-ea26-499f-a1c5-9e4faf15f31f',
            '5e974989-8792-401f-93b6-b107e0b46e51',
            '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
            'a97006e9-2609-4e70-a165-2ae6b9f49689',
            'ad861604-ff4f-4cd1-997e-fe613c67970e',
            '37959ee2-880f-49ea-8d74-976a69382c90',
            'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
            'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
            '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
            '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
            'cff4d9c4-ee01-43fa-9518-62872afbbe91',
            '160b403b-2a16-4b43-afac-a3b37916c968',
            '0fd4e8ed-e208-44e5-b463-ece053a915f3',
            '4a63f4ec-637e-4627-a668-5339fe64b9be'
        ), FALSE) AS is_excluded
    FROM dwm.dwm_bb_card_transaction_detail_v2_p d
    CROSS JOIN params p
    WHERE d.delete_time IS NULL
      AND d.business_type = 'Consumption'
      AND d.transaction_time >= p.txn_start
      AND d.transaction_time < p.txn_end
      AND d.source_id IS NOT NULL
),
metric AS (
    SELECT
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list NOT LIKE '%1010%'
              AND card_org = 'Master'
              AND tx_country IN ('US', 'USA')
              AND resp_code = 'APPROVE'
              AND transaction_type IN ('authorization.clearing', 'authorization.reversal')
              AND is_excluded = FALSE
        ) AS master_dom_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list NOT LIKE '%1010%'
              AND card_org = 'Master'
              AND tx_country NOT IN ('US', 'USA')
              AND resp_code = 'APPROVE'
              AND transaction_type IN ('authorization.clearing', 'authorization.reversal')
              AND is_excluded = FALSE
        ) AS master_int_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list NOT LIKE '%1010%'
              AND card_org = 'VISA'
              AND tx_country IN ('US', 'USA')
              AND resp_code = 'APPROVE'
              AND transaction_type IN ('authorization.clearing', 'authorization.reversal')
              AND is_excluded = FALSE
        ) AS visa_dom_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list NOT LIKE '%1010%'
              AND card_org = 'VISA'
              AND tx_country NOT IN ('US', 'USA')
              AND resp_code = 'APPROVE'
              AND transaction_type IN ('authorization.clearing', 'authorization.reversal')
              AND is_excluded = FALSE
        ) AS visa_int_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list LIKE '%1010%'
              AND card_org = 'Master'
              AND tx_country IN ('US', 'USA')
              AND is_excluded = FALSE
              AND (resp_code IS NULL OR resp_code <> 'DECLINE')
        ) AS ac_master_dom_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list LIKE '%1010%'
              AND card_org = 'Master'
              AND tx_country NOT IN ('US', 'USA')
              AND is_excluded = FALSE
              AND (resp_code IS NULL OR resp_code <> 'DECLINE')
        ) AS ac_master_int_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list LIKE '%1010%'
              AND card_org = 'VISA'
              AND tx_country IN ('US', 'USA')
              AND is_excluded = FALSE
              AND (resp_code IS NULL OR resp_code <> 'DECLINE')
        ) AS ac_visa_dom_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list LIKE '%1010%'
              AND card_org = 'VISA'
              AND tx_country NOT IN ('US', 'USA')
              AND is_excluded = FALSE
              AND (resp_code IS NULL OR resp_code <> 'DECLINE')
        ) AS ac_visa_int_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list NOT LIKE '%1010%'
              AND card_org = 'Master'
              AND tx_country NOT IN ('US', 'USA')
              AND resp_code = 'APPROVE'
              AND reason_code = 'APPROVE'
              AND transaction_type = 'authorization.reversal'
              AND is_excluded = FALSE
        ) AS master_int_reversal_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list NOT LIKE '%1010%'
              AND card_org = 'VISA'
              AND tx_country NOT IN ('US', 'USA')
              AND resp_code = 'APPROVE'
              AND reason_code = 'APPROVE'
              AND transaction_type = 'authorization.reversal'
              AND is_excluded = FALSE
        ) AS visa_int_reversal_count,
        COUNT(DISTINCT source_id) FILTER (
            WHERE business_code_list NOT LIKE '%1010%'
              AND tx_country IN ('US', 'USA')
              AND resp_code = 'APPROVE'
              AND reason_code = 'APPROVE'
              AND transaction_type = 'authorization.reversal'
              AND is_excluded = FALSE
        ) AS dom_reversal_count
    FROM base
),
result AS (
    SELECT 'Mastercard Domestic Count Fee' AS cost_item, master_dom_count AS base_count, master_dom_count * 0.1090 AS cost_amount FROM metric
    UNION ALL SELECT 'Mastercard International Count Fee', master_int_count, master_int_count * 0.4845 FROM metric
    UNION ALL SELECT 'VISA Domestic Count Fee', visa_dom_count, visa_dom_count * 0.0725 FROM metric
    UNION ALL SELECT 'VISA International Count Fee', visa_int_count, visa_int_count * 0.4770 FROM metric
    UNION ALL SELECT 'AC Mastercard Domestic Count Fee', ac_master_dom_count, ac_master_dom_count * 0.1090 FROM metric
    UNION ALL SELECT 'AC Mastercard International Count Fee', ac_master_int_count, ac_master_int_count * 0.4845 FROM metric
    UNION ALL SELECT 'AC VISA Domestic Count Fee', ac_visa_dom_count, ac_visa_dom_count * 0.0725 FROM metric
    UNION ALL SELECT 'AC VISA International Count Fee', ac_visa_int_count, ac_visa_int_count * 0.4770 FROM metric
    UNION ALL SELECT 'Mastercard International Reversal Fee', master_int_reversal_count, master_int_reversal_count * 0.7190 FROM metric
    UNION ALL SELECT 'Visa International Reversal Fee', visa_int_reversal_count, visa_int_reversal_count * 0.7140 FROM metric
    UNION ALL SELECT 'Domestic Reversal Fee', dom_reversal_count, dom_reversal_count * 0.1780 FROM metric
)
SELECT cost_item, base_count, ROUND(cost_amount, 6) AS cost_amount
FROM result
ORDER BY cost_item;

-- 6.4 验证当前 DWM 额外纳入的 detail IS NULL 交易金额。
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 00:00:00' AS month_start,
        TIMESTAMP '2026-06-01 00:00:00' AS month_end,
        TIMESTAMP '2026-04-01 00:00:00' AS settle_start,
        TIMESTAMP '2026-06-09 00:00:00' AS settle_end
),
settlement AS MATERIALIZED (
    SELECT
        s."id"::text AS settlement_id,
        s."qbitCardTransactionId"::text AS qbit_card_transaction_id,
        s."transactionType" AS transaction_type,
        s."billingAmount"::numeric AS billing_amount,
        s."rawData"->>'responseCode' AS response_code,
        RIGHT(s."rawData"->>'txnLocation', 2) AS settle_country
    FROM public."qbitCardSettlement" s
    CROSS JOIN params p
    WHERE s."provider" = 'BlueBancCard'
      AND s."createTime" >= p.settle_start
      AND s."createTime" < p.settle_end
      AND s."transactionType" IN ('authorization.clearing', 'refund.clearing')
      AND s."rawData"::text NOT LIKE '%\\u0000%'
),
null_detail_amount AS (
    SELECT
        c."type" AS card_org,
        CASE WHEN s.settle_country IN ('US', 'USA') THEN 'Domestic' ELSE 'International' END AS region,
        -SUM(s.billing_amount) AS net_amount
    FROM public.quantum_card_transaction_extend_p t
    INNER JOIN public."qbitCard" c ON c."id" = t.card_id
    INNER JOIN settlement s ON t.card_transaction_id::text = s.qbit_card_transaction_id
    CROSS JOIN params p
    WHERE t.channel_provision = 'BLUEBANC'
      AND t.delete_time IS NULL
      AND t.type IN ('Credit', 'Consumption')
      AND t.original_completion_time >= p.month_start
      AND t.original_completion_time < p.month_end
      AND t.detail IS NULL
      AND c."type" IN ('Master', 'VISA')
      AND s.response_code = 'APPROVE'
      AND s.settlement_id NOT IN (
          '234e26db-0e1d-424f-952b-053ab2e42d30',
          '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
          '711e7995-ea26-499f-a1c5-9e4faf15f31f',
          '5e974989-8792-401f-93b6-b107e0b46e51',
          '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
          'a97006e9-2609-4e70-a165-2ae6b9f49689',
          'ad861604-ff4f-4cd1-997e-fe613c67970e',
          '37959ee2-880f-49ea-8d74-976a69382c90',
          'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
          'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
          '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
          '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
          'cff4d9c4-ee01-43fa-9518-62872afbbe91',
          '160b403b-2a16-4b43-afac-a3b37916c968',
          '0fd4e8ed-e208-44e5-b463-ece053a915f3',
          '4a63f4ec-637e-4627-a668-5339fe64b9be'
      )
    GROUP BY c."type", region
)
SELECT
    card_org,
    region,
    ROUND(net_amount, 4) AS extra_net_amount,
    ROUND(
        net_amount * CASE
            WHEN card_org = 'Master' AND region = 'Domestic' THEN 0.0021
            WHEN card_org = 'Master' AND region = 'International' THEN 0.0111
            WHEN card_org = 'VISA' AND region = 'Domestic' THEN 0.0016
            WHEN card_org = 'VISA' AND region = 'International' THEN 0.0116
            ELSE 0
        END,
        6
    ) AS extra_volume_fee
FROM null_detail_amount
ORDER BY card_org, region;

-- 6.5 原始 q3 与 DWM q3 分组成分对比：定位多出的净金额属于哪种 settlement。
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 00:00:00' AS month_start,
        TIMESTAMP '2026-06-01 00:00:00' AS month_end,
        TIMESTAMP '2026-04-01 00:00:00' AS settle_start,
        TIMESTAMP '2026-06-09 00:00:00' AS settle_end
),
excluded_settlement AS (
    SELECT unnest(ARRAY[
        '234e26db-0e1d-424f-952b-053ab2e42d30',
        '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
        '711e7995-ea26-499f-a1c5-9e4faf15f31f',
        '5e974989-8792-401f-93b6-b107e0b46e51',
        '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
        'a97006e9-2609-4e70-a165-2ae6b9f49689',
        'ad861604-ff4f-4cd1-997e-fe613c67970e',
        '37959ee2-880f-49ea-8d74-976a69382c90',
        'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
        'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
        '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
        '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
        'cff4d9c4-ee01-43fa-9518-62872afbbe91',
        '160b403b-2a16-4b43-afac-a3b37916c968',
        '0fd4e8ed-e208-44e5-b463-ece053a915f3',
        '4a63f4ec-637e-4627-a668-5339fe64b9be'
    ]) AS settlement_id
),
raw_settlement AS MATERIALIZED (
    SELECT
        s."id"::text AS settlement_id,
        s."qbitCardTransactionId"::text AS qbit_card_transaction_id,
        s."transactionType" AS transaction_type,
        s."billingAmount"::numeric AS billing_amount,
        s."rawData"->>'responseCode' AS response_code,
        RIGHT(s."rawData"->>'txnLocation', 2) AS settle_country
    FROM public."qbitCardSettlement" s
    CROSS JOIN params p
    WHERE s."provider" = 'BlueBancCard'
      AND s."createTime" >= p.settle_start
      AND s."createTime" < p.settle_end
      AND s."transactionType" IN ('authorization.clearing', 'refund.clearing')
      AND s."rawData"::text NOT LIKE '%\\u0000%'
),
raw_q3 AS (
    SELECT
        'RAW_Q3' AS source_layer,
        s.transaction_type,
        c."type" AS card_org,
        CASE WHEN s.settle_country IN ('US', 'USA') THEN 'Domestic' ELSE 'International' END AS region,
        COUNT(*) AS joined_rows,
        COUNT(DISTINCT CONCAT(t.id::text, ':', s.settlement_id)) AS distinct_pairs,
        -SUM(s.billing_amount) AS net_amount
    FROM public.quantum_card_transaction_extend_p t
    INNER JOIN public."qbitCard" c ON c."id" = t.card_id
    INNER JOIN raw_settlement s ON t.card_transaction_id::text = s.qbit_card_transaction_id
    CROSS JOIN params p
    WHERE t.channel_provision = 'BLUEBANC'
      AND t.delete_time IS NULL
      AND t.type IN ('Credit', 'Consumption')
      AND t.original_completion_time >= p.month_start
      AND t.original_completion_time < p.month_end
      AND t.detail NOT LIKE 'AUTO CLASS CAR RENTAL%'
      AND c."type" IN ('Master', 'VISA')
      AND s.response_code = 'APPROVE'
      AND NOT EXISTS (
          SELECT 1 FROM excluded_settlement e WHERE e.settlement_id = s.settlement_id
      )
    GROUP BY s.transaction_type, c."type", region
),
dwm_q3 AS (
    SELECT
        'DWM_Q3' AS source_layer,
        d.transaction_type,
        d.card_org,
        CASE WHEN d.settle_country IN ('US', 'USA') THEN 'Domestic' ELSE 'International' END AS region,
        COUNT(*) AS joined_rows,
        COUNT(DISTINCT CONCAT(d.txn_id::text, ':', d.settlement_id)) AS distinct_pairs,
        -SUM(d.billing_amount) AS net_amount
    FROM dwm.dwm_bb_card_transaction_detail_v2_p d
    CROSS JOIN params p
    WHERE d.delete_time IS NULL
      AND d.business_type IN ('Credit', 'Consumption')
      AND d.original_completion_time >= p.month_start
      AND d.original_completion_time < p.month_end
      AND d.transaction_type IN ('authorization.clearing', 'refund.clearing')
      AND d.settlement_match_type = 'card_transaction_id'
      AND d.resp_code = 'APPROVE'
      AND d.card_org IN ('Master', 'VISA')
      AND NOT EXISTS (
          SELECT 1 FROM excluded_settlement e WHERE e.settlement_id = d.settlement_id
      )
    GROUP BY d.transaction_type, d.card_org, region
),
combined AS (
    SELECT * FROM raw_q3
    UNION ALL
    SELECT * FROM dwm_q3
)
SELECT
    source_layer,
    transaction_type,
    card_org,
    region,
    joined_rows,
    distinct_pairs,
    joined_rows - distinct_pairs AS duplicate_rows,
    ROUND(net_amount, 4) AS net_amount,
    ROUND(
        net_amount * CASE
            WHEN card_org = 'Master' AND region = 'Domestic' THEN 0.0021
            WHEN card_org = 'Master' AND region = 'International' THEN 0.0111
            WHEN card_org = 'VISA' AND region = 'Domestic' THEN 0.0016
            WHEN card_org = 'VISA' AND region = 'International' THEN 0.0116
            ELSE 0
        END,
        6
    ) AS volume_fee
FROM combined
ORDER BY transaction_type, card_org, region, source_layer;

-- =========================================================
-- 6.6 只读基于 DWM 复现五月 q3，不写入/清洗 DWS
-- 输出四个 Dollar Volume Fee、净金额和 Volume Fee Cost。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 00:00:00' AS month_start,
        TIMESTAMP '2026-06-01 00:00:00' AS month_end
),
dwm_q3 AS (
    SELECT
        COALESCE(SUM(CASE
            WHEN d.card_org = 'Master' AND d.settle_country IN ('US', 'USA')
            THEN -d.billing_amount ELSE 0
        END), 0) AS master_dom_net_amount,
        COALESCE(SUM(CASE
            WHEN d.card_org = 'Master' AND d.settle_country NOT IN ('US', 'USA')
            THEN -d.billing_amount ELSE 0
        END), 0) AS master_int_net_amount,
        COALESCE(SUM(CASE
            WHEN d.card_org = 'VISA' AND d.settle_country IN ('US', 'USA')
            THEN -d.billing_amount ELSE 0
        END), 0) AS visa_dom_net_amount,
        COALESCE(SUM(CASE
            WHEN d.card_org = 'VISA' AND d.settle_country NOT IN ('US', 'USA')
            THEN -d.billing_amount ELSE 0
        END), 0) AS visa_int_net_amount
    FROM dwm.dwm_bb_card_transaction_detail_v2_p d
    CROSS JOIN params p
    WHERE d.delete_time IS NULL
      AND d.business_type IN ('Credit', 'Consumption')
      AND d.original_completion_time >= p.month_start
      AND d.original_completion_time < p.month_end
      AND d.detail NOT LIKE 'AUTO CLASS CAR RENTAL%'
      AND d.card_org IN ('Master', 'VISA')
      AND d.transaction_type IN ('authorization.clearing', 'refund.clearing')
      AND d.settlement_match_type = 'card_transaction_id'
      AND d.resp_code = 'APPROVE'
      AND d.settlement_id NOT IN (
          '234e26db-0e1d-424f-952b-053ab2e42d30',
          '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
          '711e7995-ea26-499f-a1c5-9e4faf15f31f',
          '5e974989-8792-401f-93b6-b107e0b46e51',
          '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
          'a97006e9-2609-4e70-a165-2ae6b9f49689',
          'ad861604-ff4f-4cd1-997e-fe613c67970e',
          '37959ee2-880f-49ea-8d74-976a69382c90',
          'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
          'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
          '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
          '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
          'cff4d9c4-ee01-43fa-9518-62872afbbe91',
          '160b403b-2a16-4b43-afac-a3b37916c968',
          '0fd4e8ed-e208-44e5-b463-ece053a915f3',
          '4a63f4ec-637e-4627-a668-5339fe64b9be'
      )
),
amount AS (
    SELECT
        master_dom_net_amount,
        master_int_net_amount,
        visa_dom_net_amount,
        visa_int_net_amount,
        master_dom_net_amount
          + master_int_net_amount
          + visa_dom_net_amount
          + visa_int_net_amount AS total_net_amount
    FROM dwm_q3
),
result AS (
    SELECT 'Mastercard Domestic Dollar Volume Fee' AS cost_item,
           master_dom_net_amount * 0.0021 AS cost_amount FROM amount
    UNION ALL
    SELECT 'Mastercard International Dollar Volume Fee',
           master_int_net_amount * 0.0111 FROM amount
    UNION ALL
    SELECT 'Visa Domestic Dollar Volume Fee',
           visa_dom_net_amount * 0.0016 FROM amount
    UNION ALL
    SELECT 'Visa International Dollar Volume Fee',
           visa_int_net_amount * 0.0116 FROM amount
    UNION ALL
    SELECT 'Total Net Amount', total_net_amount FROM amount
    UNION ALL
    SELECT 'Volume Fee Cost',
        CASE
            WHEN total_net_amount <= 5000000 THEN total_net_amount * 0.0055
            WHEN total_net_amount <= 10000000 THEN
                5000000 * 0.0055 + (total_net_amount - 5000000) * 0.0045
            ELSE
                5000000 * 0.0055
                + 5000000 * 0.0045
                + (total_net_amount - 10000000) * 0.004
        END
    FROM amount
)
SELECT
    cost_item,
    ROUND(cost_amount, 6) AS cost_amount
FROM result
ORDER BY cost_item;

-- =========================================================
-- 6. 五月原始 SQL / ODS / DWM 三层 settlement 对比
-- 唯一基准：bi_month/bb-202605.sql。
-- 原始 settlement 扩窗按 createTime，而 Refund Count 再按 postDate 限定五月。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 00:00:00' AS month_start,
        TIMESTAMP '2026-06-01 00:00:00' AS month_end,
        TIMESTAMP '2026-05-01 08:00:00' AS txn_start,
        TIMESTAMP '2026-06-01 08:00:00' AS txn_end,
        TIMESTAMP '2026-04-01 00:00:00' AS settle_start,
        TIMESTAMP '2026-06-09 00:00:00' AS settle_end
),
raw_txn AS MATERIALIZED (
    SELECT
        t.id,
        t.source_id,
        t.card_transaction_id::text AS card_transaction_id,
        t.country,
        t.type,
        t.transaction_time,
        t.original_completion_time,
        t.business_code_list,
        c."type" AS card_org
    FROM public.quantum_card_transaction_extend_p t
    INNER JOIN public."qbitCard" c ON c."id" = t.card_id
    CROSS JOIN params p
    WHERE t.channel_provision = 'BLUEBANC'
      AND t.delete_time IS NULL
      AND t.type IN ('Consumption', 'Credit')
      AND c."type" IN ('Master', 'VISA')
      AND t.detail NOT LIKE 'AUTO CLASS CAR RENTAL%'
      AND (
          (t.transaction_time >= p.txn_start AND t.transaction_time < p.txn_end)
          OR
          (t.original_completion_time >= p.month_start AND t.original_completion_time < p.month_end)
      )
),
raw_settle AS MATERIALIZED (
    SELECT
        s."id"::text AS settlement_id,
        s."transactionId"::text AS transaction_id,
        s."qbitCardTransactionId"::text AS qbit_card_transaction_id,
        s."transactionType" AS transaction_type,
        s."billingAmount"::numeric AS billing_amount,
        s."createTime" AS create_time,
        s."rawData"->>'responseCode' AS response_code,
        s."rawData"->>'reasonCode' AS reason_code,
        RIGHT(s."rawData"->>'txnLocation', 2) AS settle_country,
        (s."rawData"->>'postDate')::timestamp AS post_date
    FROM public."qbitCardSettlement" s
    CROSS JOIN params p
    WHERE s."provider" = 'BlueBancCard'
      AND s."createTime" >= p.settle_start
      AND s."createTime" < p.settle_end
      AND s."rawData"::text NOT LIKE '%\\u0000%'
),
ods_settle_text AS MATERIALIZED (
    SELECT s.*
    FROM ods.ods_qbit_card_settlement s
    CROSS JOIN params p
    WHERE s.delete_time IS NULL
      AND s.provider = 'BlueBancCard'
      AND s.create_time >= p.settle_start
      AND s.create_time < p.settle_end
      AND s.raw_data NOT LIKE '%\\u0000%'
),
ods_settle AS MATERIALIZED (
    SELECT
        s.id::text AS settlement_id,
        s.transaction_id::text AS transaction_id,
        s.qbit_card_transaction_id::text AS qbit_card_transaction_id,
        s.transaction_type,
        s.billing_amount::numeric AS billing_amount,
        s.create_time,
        s.raw_data::json->>'responseCode' AS response_code,
        s.raw_data::json->>'reasonCode' AS reason_code,
        RIGHT(s.raw_data::json->>'txnLocation', 2) AS settle_country,
        (s.raw_data::json->>'postDate')::timestamp AS post_date
    FROM ods_settle_text s
),
layer_summary AS (
    SELECT
        'RAW_SETTLEMENT' AS source_layer,
        transaction_type,
        COUNT(*) AS row_count,
        COUNT(DISTINCT settlement_id) AS settlement_count,
        COALESCE(SUM(billing_amount), 0) AS billing_amount
    FROM raw_settle
    GROUP BY transaction_type

    UNION ALL

    SELECT
        'ODS_SETTLEMENT',
        transaction_type,
        COUNT(*),
        COUNT(DISTINCT settlement_id),
        COALESCE(SUM(billing_amount), 0)
    FROM ods_settle
    GROUP BY transaction_type

    UNION ALL

    SELECT
        'DWM',
        transaction_type,
        COUNT(*),
        COUNT(DISTINCT settlement_id),
        COALESCE(SUM(billing_amount), 0)
    FROM dwm.dwm_bb_card_transaction_detail_v2_p d
    CROSS JOIN params p
    WHERE d.delete_time IS NULL
      AND (
          (d.transaction_time >= p.txn_start AND d.transaction_time < p.txn_end)
          OR
          (d.original_completion_time >= p.month_start AND d.original_completion_time < p.month_end)
          OR
          (d.settlement_post_date >= p.month_start AND d.settlement_post_date < p.month_end)
      )
      AND d.settlement_id IS NOT NULL
    GROUP BY transaction_type
)
SELECT *
FROM layer_summary
WHERE transaction_type IN (
    'authorization.clearing',
    'authorization.reversal',
    'refund.clearing'
)
ORDER BY transaction_type, source_layer;

-- 6.2 原表存在但 ODS 不存在，以及 ODS 存在但 DWM 不存在的 settlement 数量。
WITH params AS (
    SELECT
        TIMESTAMP '2026-04-01 00:00:00' AS settle_start,
        TIMESTAMP '2026-06-09 00:00:00' AS settle_end,
        TIMESTAMP '2026-05-01 00:00:00' AS month_start,
        TIMESTAMP '2026-06-01 00:00:00' AS month_end,
        TIMESTAMP '2026-05-01 08:00:00' AS txn_start,
        TIMESTAMP '2026-06-01 08:00:00' AS txn_end
),
raw_ids AS MATERIALIZED (
    SELECT s."id"::text AS settlement_id
    FROM public."qbitCardSettlement" s
    CROSS JOIN params p
    WHERE s."provider" = 'BlueBancCard'
      AND s."createTime" >= p.settle_start
      AND s."createTime" < p.settle_end
      AND s."transactionType" IN (
          'authorization.clearing',
          'authorization.reversal',
          'refund.clearing'
      )
      AND s."rawData"::text NOT LIKE '%\\u0000%'
),
ods_ids AS MATERIALIZED (
    SELECT s.id::text AS settlement_id
    FROM ods.ods_qbit_card_settlement s
    CROSS JOIN params p
    WHERE s.delete_time IS NULL
      AND s.provider = 'BlueBancCard'
      AND s.create_time >= p.settle_start
      AND s.create_time < p.settle_end
      AND s.transaction_type IN (
          'authorization.clearing',
          'authorization.reversal',
          'refund.clearing'
      )
),
dwm_ids AS MATERIALIZED (
    SELECT DISTINCT d.settlement_id
    FROM dwm.dwm_bb_card_transaction_detail_v2_p d
    CROSS JOIN params p
    WHERE d.delete_time IS NULL
      AND d.settlement_id IS NOT NULL
      AND d.transaction_type IN (
          'authorization.clearing',
          'authorization.reversal',
          'refund.clearing'
      )
      AND (
          (d.transaction_time >= p.txn_start AND d.transaction_time < p.txn_end)
          OR
          (d.original_completion_time >= p.month_start AND d.original_completion_time < p.month_end)
          OR
          (d.settlement_post_date >= p.month_start AND d.settlement_post_date < p.month_end)
      )
)
SELECT
    (SELECT COUNT(*) FROM raw_ids r LEFT JOIN ods_ids o USING (settlement_id) WHERE o.settlement_id IS NULL)
        AS raw_missing_in_ods,
    (SELECT COUNT(*) FROM ods_ids o LEFT JOIN raw_ids r USING (settlement_id) WHERE r.settlement_id IS NULL)
        AS ods_missing_in_raw,
    (SELECT COUNT(*) FROM ods_ids o LEFT JOIN dwm_ids d USING (settlement_id) WHERE d.settlement_id IS NULL)
        AS ods_missing_in_dwm;

-- =========================================================
-- 5. 只读模拟 DWM Refund 链路，不写入任何表
-- 用 WITH 复现 DWM：原始交易 -> settlement 直接关联 -> DWM 字段 -> 三项计数。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 00:00:00' AS post_start,
        TIMESTAMP '2026-06-01 00:00:00' AS post_end
),
refund_settlement AS (
    SELECT
        s.id::text AS settlement_id,
        s.transaction_id::text AS transaction_id,
        s.qbit_card_transaction_id::text AS qbit_card_transaction_id,
        s.transaction_type,
        s.billing_amount,
        s.raw_data,
        CAST(s.raw_data::json->>'postDate' AS timestamp) AS settlement_post_date,
        s.raw_data::json->>'responseCode' AS resp_code,
        RIGHT(s.raw_data::json->>'txnLocation', 2) AS settle_country
    FROM ods.ods_qbit_card_settlement s
    CROSS JOIN params p
    WHERE s.delete_time IS NULL
      AND s.provider = 'BlueBancCard'
      AND s.transaction_type = 'refund.clearing'
      AND s.raw_data::json->>'responseCode' = 'APPROVE'
      AND CAST(s.raw_data::json->>'postDate' AS timestamp) >= p.post_start
      AND CAST(s.raw_data::json->>'postDate' AS timestamp) < p.post_end
),
refund_transaction AS (
    SELECT
        t.id AS txn_id,
        t.source_id,
        t.card_transaction_id::text AS card_transaction_id,
        t.account_id::text AS account_id,
        t.country AS tx_country,
        t.type AS business_type,
        t.transaction_time,
        t.original_completion_time,
        t.business_code_list,
        t.remarks,
        t.card_id::text AS card_id,
        t.detail,
        c."type" AS card_org
    FROM public.quantum_card_transaction_extend_p t
    INNER JOIN public."qbitCard" c
        ON c."id" = t.card_id
    WHERE t.channel_provision = 'BLUEBANC'
      AND t.delete_time IS NULL
      AND t.type = 'Credit'
      AND c."type" IN ('Master', 'VISA')
      AND (t.detail IS NULL OR t.detail NOT LIKE 'AUTO CLASS CAR RENTAL%')
),
refund_dwm_shape AS (
    SELECT
        t.txn_id,
        t.source_id,
        t.card_transaction_id,
        t.account_id,
        t.business_type,
        t.card_org,
        t.tx_country,
        r.settle_country,
        r.resp_code,
        r.transaction_type,
        r.settlement_id,
        r.settlement_post_date,
        r.billing_amount
    FROM refund_transaction t
    INNER JOIN refund_settlement r
        ON t.card_transaction_id = r.qbit_card_transaction_id
),
refund_counts AS (
    SELECT
        COUNT(*) AS joined_rows,
        COUNT(DISTINCT source_id) AS distinct_refund_transactions,
        COUNT(DISTINCT CASE
            WHEN card_org = 'Master'
             AND settle_country NOT IN ('US', 'USA')
            THEN source_id
        END) AS master_int_refund_count,
        COUNT(DISTINCT CASE
            WHEN card_org = 'VISA'
             AND settle_country NOT IN ('US', 'USA')
            THEN source_id
        END) AS visa_int_refund_count,
        COUNT(DISTINCT CASE
            WHEN card_org IN ('Master', 'VISA')
             AND settle_country IN ('US', 'USA')
            THEN source_id
        END) AS dom_refund_count
    FROM refund_dwm_shape
)
SELECT *
FROM refund_counts;

-- 查看模拟 DWM 实际会写入的 Refund 明细。
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 00:00:00' AS post_start,
        TIMESTAMP '2026-06-01 00:00:00' AS post_end
)
SELECT
    s.id AS settlement_id,
    t.id AS txn_id,
    t.source_id,
    t.card_transaction_id,
    c."type" AS card_org,
    RIGHT(s.raw_data::json->>'txnLocation', 2) AS settle_country,
    s.raw_data::json->>'responseCode' AS resp_code,
    s.raw_data::json->>'postDate' AS post_date,
    s.transaction_type,
    s.billing_amount
FROM ods.ods_qbit_card_settlement s
INNER JOIN public.quantum_card_transaction_extend_p t
    ON t.card_transaction_id::text = s.qbit_card_transaction_id
INNER JOIN public."qbitCard" c
    ON c."id" = t.card_id
CROSS JOIN params p
WHERE s.delete_time IS NULL
  AND s.provider = 'BlueBancCard'
  AND s.transaction_type = 'refund.clearing'
  AND s.raw_data::json->>'responseCode' = 'APPROVE'
  AND CAST(s.raw_data::json->>'postDate' AS timestamp) >= p.post_start
  AND CAST(s.raw_data::json->>'postDate' AS timestamp) < p.post_end
  AND t.channel_provision = 'BLUEBANC'
  AND t.delete_time IS NULL
  AND t.type = 'Credit'
  AND c."type" IN ('Master', 'VISA')
ORDER BY post_date, settlement_id
LIMIT 100;

-- 4.2 基于原始月度 SQL 的源表计算
WITH params AS (
    SELECT
        DATE '2026-06-01' AS post_start,
        DATE '2026-07-01' AS post_end
)
SELECT
    'ORIGINAL' AS source_layer,
    COUNT(DISTINCT CASE
        WHEN RIGHT(s.raw_data::json->>'txnLocation', 2) NOT IN ('US', 'USA')
         AND c."type" = 'Master'
        THEN t.source_id
    END) AS master_int_refund_count,
    COUNT(DISTINCT CASE
        WHEN RIGHT(s.raw_data::json->>'txnLocation', 2) NOT IN ('US', 'USA')
         AND c."type" = 'VISA'
        THEN t.source_id
    END) AS visa_int_refund_count,
    COUNT(DISTINCT CASE
        WHEN RIGHT(s.raw_data::json->>'txnLocation', 2) IN ('US', 'USA')
         AND c."type" IN ('Master', 'VISA')
        THEN t.source_id
    END) AS dom_refund_count
FROM public.quantum_card_transaction_extend_p t
INNER JOIN public."qbitCard" c
    ON c."id" = t.card_id
INNER JOIN ods.ods_qbit_card_settlement s
    ON t.card_transaction_id::text = s.qbit_card_transaction_id
CROSS JOIN params p
WHERE t.channel_provision = 'BLUEBANC'
  AND t.delete_time IS NULL
  AND t.type = 'Credit'
  AND c."type" IN ('Master', 'VISA')
  AND (t.detail IS NULL OR t.detail NOT LIKE 'AUTO CLASS CAR RENTAL%')
  AND s.delete_time IS NULL
  AND s.provider = 'BlueBancCard'
  AND s.transaction_type = 'refund.clearing'
  AND s.raw_data::json->>'responseCode' = 'APPROVE'
  AND CAST(s.raw_data::json->>'postDate' AS timestamp) >= p.post_start
  AND CAST(s.raw_data::json->>'postDate' AS timestamp) < p.post_end
  AND s.id NOT IN (
      '234e26db-0e1d-424f-952b-053ab2e42d30',
      '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
      '711e7995-ea26-499f-a1c5-9e4faf15f31f',
      '5e974989-8792-401f-93b6-b107e0b46e51',
      '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72',
      'a97006e9-2609-4e70-a165-2ae6b9f49689',
      'ad861604-ff4f-4cd1-997e-fe613c67970e',
      '37959ee2-880f-49ea-8d74-976a69382c90',
      'bebf7744-ed33-46cd-8ca6-40bc43d928eb',
      'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
      '69e04460-0cb4-4d9d-9001-2b786cfc3d7b',
      '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
      'cff4d9c4-ee01-43fa-9518-62872afbbe91',
      '160b403b-2a16-4b43-afac-a3b37916c968',
      '0fd4e8ed-e208-44e5-b463-ece053a915f3',
      '4a63f4ec-637e-4627-a668-5339fe64b9be'
  );
-- =========================================================
-- 6.8 检查 DWS 写入键冲突
-- DWS 按 account_type/account_category/system_type 分组，但写入主键不包含这些字段。
-- 同一 account_id + sale_id + am_id 存在多套维度时，ADBPG upsert 会互相覆盖。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 08:00:00' AS txn_start,
        TIMESTAMP '2026-06-01 08:00:00' AS txn_end
),
metric_rows AS MATERIALIZED (
    SELECT
        DATE '2026-05-01' AS report_date,
        d.account_id,
        d.account_type,
        d.account_category,
        d.system_type,
        d.sale_id,
        d.am_id,
        d.source_id,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list NOT LIKE '%1010%' AND d.card_org = 'Master' AND COALESCE(d.tx_country, '') IN ('US', 'USA') AND d.resp_code = 'APPROVE' AND d.transaction_type IN ('authorization.clearing', 'authorization.reversal') THEN 1 ELSE 0 END) AS m_dom_auth_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list NOT LIKE '%1010%' AND d.card_org = 'Master' AND COALESCE(d.tx_country, '') NOT IN ('US', 'USA') AND d.resp_code = 'APPROVE' AND d.transaction_type IN ('authorization.clearing', 'authorization.reversal') THEN 1 ELSE 0 END) AS m_int_auth_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list NOT LIKE '%1010%' AND d.card_org = 'VISA' AND COALESCE(d.tx_country, '') IN ('US', 'USA') AND d.resp_code = 'APPROVE' AND d.transaction_type IN ('authorization.clearing', 'authorization.reversal') THEN 1 ELSE 0 END) AS v_dom_auth_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list NOT LIKE '%1010%' AND d.card_org = 'VISA' AND COALESCE(d.tx_country, '') NOT IN ('US', 'USA') AND d.resp_code = 'APPROVE' AND d.transaction_type IN ('authorization.clearing', 'authorization.reversal') THEN 1 ELSE 0 END) AS v_int_auth_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list NOT LIKE '%1010%' AND d.card_org = 'Master' AND COALESCE(d.tx_country, '') NOT IN ('US', 'USA') AND d.resp_code = 'APPROVE' AND d.reason_code = 'APPROVE' AND d.transaction_type = 'authorization.reversal' THEN 1 ELSE 0 END) AS m_int_reversal_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list NOT LIKE '%1010%' AND d.card_org = 'VISA' AND COALESCE(d.tx_country, '') NOT IN ('US', 'USA') AND d.resp_code = 'APPROVE' AND d.reason_code = 'APPROVE' AND d.transaction_type = 'authorization.reversal' THEN 1 ELSE 0 END) AS v_int_reversal_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list NOT LIKE '%1010%' AND COALESCE(d.tx_country, '') IN ('US', 'USA') AND d.resp_code = 'APPROVE' AND d.reason_code = 'APPROVE' AND d.transaction_type = 'authorization.reversal' THEN 1 ELSE 0 END) AS dom_reversal_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list LIKE '%1010%' AND d.card_org = 'Master' AND COALESCE(d.tx_country, '') IN ('US', 'USA') AND (d.resp_code IS NULL OR d.resp_code <> 'DECLINE') THEN 1 ELSE 0 END) AS av_m_dom_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list LIKE '%1010%' AND d.card_org = 'Master' AND COALESCE(d.tx_country, '') NOT IN ('US', 'USA') AND (d.resp_code IS NULL OR d.resp_code <> 'DECLINE') THEN 1 ELSE 0 END) AS av_m_int_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list LIKE '%1010%' AND d.card_org = 'VISA' AND COALESCE(d.tx_country, '') IN ('US', 'USA') AND (d.resp_code IS NULL OR d.resp_code <> 'DECLINE') THEN 1 ELSE 0 END) AS av_v_dom_count,
        MAX(CASE WHEN d.business_type = 'Consumption' AND d.business_code_list LIKE '%1010%' AND d.card_org = 'VISA' AND COALESCE(d.tx_country, '') NOT IN ('US', 'USA') AND (d.resp_code IS NULL OR d.resp_code <> 'DECLINE') THEN 1 ELSE 0 END) AS av_v_int_count
    FROM dwm.dwm_bb_card_transaction_detail_v2_p d
    CROSS JOIN params p
    WHERE d.delete_time IS NULL
      AND d.source_id IS NOT NULL
      AND d.transaction_time >= p.txn_start
      AND d.transaction_time < p.txn_end
      AND COALESCE(d.settlement_id NOT IN (
          '234e26db-0e1d-424f-952b-053ab2e42d30', '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
          '711e7995-ea26-499f-a1c5-9e4faf15f31f', '5e974989-8792-401f-93b6-b107e0b46e51',
          '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72', 'a97006e9-2609-4e70-a165-2ae6b9f49689',
          'ad861604-ff4f-4cd1-997e-fe613c67970e', '37959ee2-880f-49ea-8d74-976a69382c90',
          'bebf7744-ed33-46cd-8ca6-40bc43d928eb', 'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
          '69e04460-0cb4-4d9d-9001-2b786cfc3d7b', '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
          'cff4d9c4-ee01-43fa-9518-62872afbbe91', '160b403b-2a16-4b43-afac-a3b37916c968',
          '0fd4e8ed-e208-44e5-b463-ece053a915f3', '4a63f4ec-637e-4627-a668-5339fe64b9be'
      ), TRUE)
    GROUP BY d.account_id, d.account_type, d.account_category, d.system_type,
             d.sale_id, d.am_id, d.source_id
),
dws_groups AS MATERIALIZED (
    SELECT
        report_date,
        account_id,
        account_type,
        account_category,
        system_type,
        sale_id,
        am_id,
        SUM(m_dom_auth_count) AS m_dom_auth_count,
        SUM(m_int_auth_count) AS m_int_auth_count,
        SUM(v_dom_auth_count) AS v_dom_auth_count,
        SUM(v_int_auth_count) AS v_int_auth_count,
        SUM(m_int_reversal_count) AS m_int_reversal_count,
        SUM(v_int_reversal_count) AS v_int_reversal_count,
        SUM(dom_reversal_count) AS dom_reversal_count,
        SUM(av_m_dom_count) AS av_m_dom_count,
        SUM(av_m_int_count) AS av_m_int_count,
        SUM(av_v_dom_count) AS av_v_dom_count,
        SUM(av_v_int_count) AS av_v_int_count
    FROM metric_rows
    GROUP BY report_date, account_id, account_type, account_category, system_type, sale_id, am_id
),
key_conflicts AS (
    SELECT
        report_date,
        account_id,
        sale_id,
        am_id,
        COUNT(*) AS rows_with_same_sink_key,
        SUM(m_dom_auth_count) AS m_dom_auth_count,
        SUM(m_int_auth_count) AS m_int_auth_count,
        SUM(v_dom_auth_count) AS v_dom_auth_count,
        SUM(v_int_auth_count) AS v_int_auth_count,
        SUM(m_int_reversal_count) AS m_int_reversal_count,
        SUM(v_int_reversal_count) AS v_int_reversal_count,
        SUM(dom_reversal_count) AS dom_reversal_count,
        SUM(av_m_dom_count) AS av_m_dom_count,
        SUM(av_m_int_count) AS av_m_int_count,
        SUM(av_v_dom_count) AS av_v_dom_count,
        SUM(av_v_int_count) AS av_v_int_count
    FROM dws_groups
    GROUP BY report_date, account_id, sale_id, am_id
    HAVING COUNT(*) > 1
)
SELECT
    COUNT(*) AS conflicting_sink_keys,
    SUM(rows_with_same_sink_key) AS conflicting_output_rows,
    SUM(m_dom_auth_count) AS affected_m_dom_auth_count,
    SUM(m_int_auth_count) AS affected_m_int_auth_count,
    SUM(v_dom_auth_count) AS affected_v_dom_auth_count,
    SUM(v_int_auth_count) AS affected_v_int_auth_count,
    SUM(m_int_reversal_count) AS affected_m_int_reversal_count,
    SUM(v_int_reversal_count) AS affected_v_int_reversal_count,
    SUM(dom_reversal_count) AS affected_dom_reversal_count,
    SUM(av_m_dom_count) AS affected_av_m_dom_count,
    SUM(av_m_int_count) AS affected_av_m_int_count,
    SUM(av_v_dom_count) AS affected_av_v_dom_count,
    SUM(av_v_int_count) AS affected_av_v_int_count
FROM key_conflicts;

-- 冲突键明细：确认同一个写入键对应了哪些不同账户维度。
WITH grouped AS (
    SELECT
        DATE '2026-05-01' AS report_date,
        account_id,
        sale_id,
        am_id,
        account_type,
        account_category,
        system_type,
        COUNT(DISTINCT source_id) AS source_count
    FROM dwm.dwm_bb_card_transaction_detail_v2_p
    WHERE delete_time IS NULL
      AND source_id IS NOT NULL
      AND transaction_time >= TIMESTAMP '2026-05-01 08:00:00'
      AND transaction_time < TIMESTAMP '2026-06-01 08:00:00'
    GROUP BY account_id, sale_id, am_id, account_type, account_category, system_type
), conflict_keys AS (
    SELECT report_date, account_id, sale_id, am_id
    FROM grouped
    GROUP BY report_date, account_id, sale_id, am_id
    HAVING COUNT(*) > 1
)
SELECT g.*
FROM grouped g
INNER JOIN conflict_keys k
    ON k.report_date = g.report_date
   AND k.account_id = g.account_id
   AND k.sale_id IS NOT DISTINCT FROM g.sale_id
   AND k.am_id IS NOT DISTINCT FROM g.am_id
ORDER BY g.account_id, g.sale_id, g.am_id, g.source_count DESC
LIMIT 200;

-- =========================================================
-- 6.9 确认 DWS 五月数据版本，并逐客户对账 DWM -> DWS
-- 先执行第一条轻量查询；普通成本行应全部是最新 remarks。
-- =========================================================
SELECT
    COALESCE(special_fee_type, 'NORMAL') AS row_type,
    remarks,
    COUNT(*) AS row_count,
    MIN(update_time) AS min_update_time,
    MAX(update_time) AS max_update_time,
    SUM(m_dom_auth_count) AS m_dom_auth_count,
    SUM(m_int_auth_count) AS m_int_auth_count,
    SUM(v_dom_auth_count) AS v_dom_auth_count,
    SUM(v_int_auth_count) AS v_int_auth_count,
    SUM(m_int_reversal_count) AS m_int_reversal_count,
    SUM(v_int_reversal_count) AS v_int_reversal_count,
    SUM(dom_reversal_count) AS dom_reversal_count,
    SUM(av_m_dom_count) AS av_m_dom_count,
    SUM(av_m_int_count) AS av_m_int_count,
    SUM(av_v_dom_count) AS av_v_dom_count,
    SUM(av_v_int_count) AS av_v_int_count
FROM dws.dws_bb_card_finance_daily_v2_p
WHERE delete_time IS NULL
  AND report_date = DATE '2026-05-01'
GROUP BY COALESCE(special_fee_type, 'NORMAL'), remarks
ORDER BY row_type, remarks;

-- 差额最大的客户。expected_* 是按 DWS 业务条件从 DWM 直接计算，actual_* 是 DWS 落表值。
WITH base AS MATERIALIZED (
    SELECT
        d.account_id,
        d.sale_id,
        d.am_id,
        d.source_id,
        COALESCE(d.business_code_list, '') AS business_code_list,
        d.card_org,
        COALESCE(d.tx_country, '') AS tx_country,
        d.resp_code,
        d.reason_code,
        d.transaction_type,
        COALESCE(d.settlement_id IN (
            '234e26db-0e1d-424f-952b-053ab2e42d30', '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
            '711e7995-ea26-499f-a1c5-9e4faf15f31f', '5e974989-8792-401f-93b6-b107e0b46e51',
            '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72', 'a97006e9-2609-4e70-a165-2ae6b9f49689',
            'ad861604-ff4f-4cd1-997e-fe613c67970e', '37959ee2-880f-49ea-8d74-976a69382c90',
            'bebf7744-ed33-46cd-8ca6-40bc43d928eb', 'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
            '69e04460-0cb4-4d9d-9001-2b786cfc3d7b', '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
            'cff4d9c4-ee01-43fa-9518-62872afbbe91', '160b403b-2a16-4b43-afac-a3b37916c968',
            '0fd4e8ed-e208-44e5-b463-ece053a915f3', '4a63f4ec-637e-4627-a668-5339fe64b9be'
        ), FALSE) AS is_excluded
    FROM dwm.dwm_bb_card_transaction_detail_v2_p d
    WHERE d.delete_time IS NULL
      AND d.business_type = 'Consumption'
      AND d.source_id IS NOT NULL
      AND d.transaction_time >= TIMESTAMP '2026-05-01 08:00:00'
      AND d.transaction_time < TIMESTAMP '2026-06-01 08:00:00'
), expected AS (
    SELECT
        account_id,
        sale_id,
        am_id,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list NOT LIKE '%1010%' AND card_org = 'Master' AND tx_country IN ('US', 'USA') AND resp_code = 'APPROVE' AND transaction_type IN ('authorization.clearing', 'authorization.reversal') AND is_excluded = FALSE) AS m_dom_auth_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list NOT LIKE '%1010%' AND card_org = 'Master' AND tx_country NOT IN ('US', 'USA') AND resp_code = 'APPROVE' AND transaction_type IN ('authorization.clearing', 'authorization.reversal') AND is_excluded = FALSE) AS m_int_auth_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list NOT LIKE '%1010%' AND card_org = 'VISA' AND tx_country IN ('US', 'USA') AND resp_code = 'APPROVE' AND transaction_type IN ('authorization.clearing', 'authorization.reversal') AND is_excluded = FALSE) AS v_dom_auth_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list NOT LIKE '%1010%' AND card_org = 'VISA' AND tx_country NOT IN ('US', 'USA') AND resp_code = 'APPROVE' AND transaction_type IN ('authorization.clearing', 'authorization.reversal') AND is_excluded = FALSE) AS v_int_auth_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list NOT LIKE '%1010%' AND card_org = 'Master' AND tx_country NOT IN ('US', 'USA') AND resp_code = 'APPROVE' AND reason_code = 'APPROVE' AND transaction_type = 'authorization.reversal' AND is_excluded = FALSE) AS m_int_reversal_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list NOT LIKE '%1010%' AND card_org = 'VISA' AND tx_country NOT IN ('US', 'USA') AND resp_code = 'APPROVE' AND reason_code = 'APPROVE' AND transaction_type = 'authorization.reversal' AND is_excluded = FALSE) AS v_int_reversal_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list NOT LIKE '%1010%' AND tx_country IN ('US', 'USA') AND resp_code = 'APPROVE' AND reason_code = 'APPROVE' AND transaction_type = 'authorization.reversal' AND is_excluded = FALSE) AS dom_reversal_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list LIKE '%1010%' AND card_org = 'Master' AND tx_country IN ('US', 'USA') AND is_excluded = FALSE AND (resp_code IS NULL OR resp_code <> 'DECLINE')) AS av_m_dom_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list LIKE '%1010%' AND card_org = 'Master' AND tx_country NOT IN ('US', 'USA') AND is_excluded = FALSE AND (resp_code IS NULL OR resp_code <> 'DECLINE')) AS av_m_int_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list LIKE '%1010%' AND card_org = 'VISA' AND tx_country IN ('US', 'USA') AND is_excluded = FALSE AND (resp_code IS NULL OR resp_code <> 'DECLINE')) AS av_v_dom_count,
        COUNT(DISTINCT source_id) FILTER (WHERE business_code_list LIKE '%1010%' AND card_org = 'VISA' AND tx_country NOT IN ('US', 'USA') AND is_excluded = FALSE AND (resp_code IS NULL OR resp_code <> 'DECLINE')) AS av_v_int_count
    FROM base
    GROUP BY account_id, sale_id, am_id
), actual AS (
    SELECT
        account_id,
        sale_id,
        am_id,
        SUM(m_dom_auth_count) AS m_dom_auth_count,
        SUM(m_int_auth_count) AS m_int_auth_count,
        SUM(v_dom_auth_count) AS v_dom_auth_count,
        SUM(v_int_auth_count) AS v_int_auth_count,
        SUM(m_int_reversal_count) AS m_int_reversal_count,
        SUM(v_int_reversal_count) AS v_int_reversal_count,
        SUM(dom_reversal_count) AS dom_reversal_count,
        SUM(av_m_dom_count) AS av_m_dom_count,
        SUM(av_m_int_count) AS av_m_int_count,
        SUM(av_v_dom_count) AS av_v_dom_count,
        SUM(av_v_int_count) AS av_v_int_count
    FROM dws.dws_bb_card_finance_daily_v2_p
    WHERE delete_time IS NULL
      AND report_date = DATE '2026-05-01'
      AND special_fee_type IS NULL
    GROUP BY account_id, sale_id, am_id
), comparison AS (
    SELECT
        COALESCE(e.account_id, a.account_id) AS account_id,
        COALESCE(e.sale_id, a.sale_id) AS sale_id,
        COALESCE(e.am_id, a.am_id) AS am_id,
        COALESCE(e.m_dom_auth_count, 0) - COALESCE(a.m_dom_auth_count, 0) AS diff_m_dom,
        COALESCE(e.m_int_auth_count, 0) - COALESCE(a.m_int_auth_count, 0) AS diff_m_int,
        COALESCE(e.v_dom_auth_count, 0) - COALESCE(a.v_dom_auth_count, 0) AS diff_v_dom,
        COALESCE(e.v_int_auth_count, 0) - COALESCE(a.v_int_auth_count, 0) AS diff_v_int,
        COALESCE(e.m_int_reversal_count, 0) - COALESCE(a.m_int_reversal_count, 0) AS diff_m_int_reversal,
        COALESCE(e.v_int_reversal_count, 0) - COALESCE(a.v_int_reversal_count, 0) AS diff_v_int_reversal,
        COALESCE(e.dom_reversal_count, 0) - COALESCE(a.dom_reversal_count, 0) AS diff_dom_reversal,
        COALESCE(e.av_m_dom_count, 0) - COALESCE(a.av_m_dom_count, 0) AS diff_av_m_dom,
        COALESCE(e.av_m_int_count, 0) - COALESCE(a.av_m_int_count, 0) AS diff_av_m_int,
        COALESCE(e.av_v_dom_count, 0) - COALESCE(a.av_v_dom_count, 0) AS diff_av_v_dom,
        COALESCE(e.av_v_int_count, 0) - COALESCE(a.av_v_int_count, 0) AS diff_av_v_int
    FROM expected e
    FULL JOIN actual a
      ON a.account_id = e.account_id
     AND a.sale_id IS NOT DISTINCT FROM e.sale_id
     AND a.am_id IS NOT DISTINCT FROM e.am_id
)
SELECT
    *,
    ABS(diff_m_dom) + ABS(diff_m_int) + ABS(diff_v_dom) + ABS(diff_v_int)
      + ABS(diff_m_int_reversal) + ABS(diff_v_int_reversal) + ABS(diff_dom_reversal)
      + ABS(diff_av_m_dom) + ABS(diff_av_m_int) + ABS(diff_av_v_dom) + ABS(diff_av_v_int) AS total_abs_diff
FROM comparison
WHERE diff_m_dom <> 0 OR diff_m_int <> 0 OR diff_v_dom <> 0 OR diff_v_int <> 0
   OR diff_m_int_reversal <> 0 OR diff_v_int_reversal <> 0 OR diff_dom_reversal <> 0
   OR diff_av_m_dom <> 0 OR diff_av_m_int <> 0 OR diff_av_v_dom <> 0 OR diff_av_v_int <> 0
ORDER BY total_abs_diff DESC
LIMIT 100;

-- =========================================================
-- 6.10 检查 DWS 运行后 DWM 是否仍在补写
-- cutoff 使用 6.9 查到的五月 NORMAL 行 max_update_time。
-- BEFORE_DWS 若等于 DWS、ALL_DWM 等于 6.7，说明 DWS 启动早于 DWM 完成。
-- =========================================================
WITH params AS (
    SELECT
        TIMESTAMP '2026-05-01 08:00:00' AS txn_start,
        TIMESTAMP '2026-06-01 08:00:00' AS txn_end,
        TIMESTAMP '2026-07-21 17:00:02.906' AS dws_cutoff
), base AS MATERIALIZED (
    SELECT
        d.*,
        COALESCE(d.business_code_list, '') AS normalized_business_code_list,
        COALESCE(d.tx_country, '') AS normalized_tx_country,
        COALESCE(d.settlement_id IN (
            '234e26db-0e1d-424f-952b-053ab2e42d30', '82ff7fa6-8035-4c7b-8c18-ace860c3dfae',
            '711e7995-ea26-499f-a1c5-9e4faf15f31f', '5e974989-8792-401f-93b6-b107e0b46e51',
            '0af98098-eb5e-4d5b-a5ad-76c1b1c0ae72', 'a97006e9-2609-4e70-a165-2ae6b9f49689',
            'ad861604-ff4f-4cd1-997e-fe613c67970e', '37959ee2-880f-49ea-8d74-976a69382c90',
            'bebf7744-ed33-46cd-8ca6-40bc43d928eb', 'ece578c8-e8c1-46ec-83b9-116ea049a2e8',
            '69e04460-0cb4-4d9d-9001-2b786cfc3d7b', '7fa7ea4f-40fa-4153-9ec1-426f4b2c5470',
            'cff4d9c4-ee01-43fa-9518-62872afbbe91', '160b403b-2a16-4b43-afac-a3b37916c968',
            '0fd4e8ed-e208-44e5-b463-ece053a915f3', '4a63f4ec-637e-4627-a668-5339fe64b9be'
        ), FALSE) AS is_excluded
    FROM dwm.dwm_bb_card_transaction_detail_v2_p d
    CROSS JOIN params p
    WHERE d.delete_time IS NULL
      AND d.business_type = 'Consumption'
      AND d.source_id IS NOT NULL
      AND d.transaction_time >= p.txn_start
      AND d.transaction_time < p.txn_end
), versions AS (
    SELECT 'ALL_DWM' AS data_version, * FROM base
    UNION ALL
    SELECT 'BEFORE_DWS' AS data_version, b.*
    FROM base b
    CROSS JOIN params p
    WHERE b.update_time <= p.dws_cutoff
), metric AS (
    SELECT
        data_version,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list NOT LIKE '%1010%' AND card_org = 'Master' AND normalized_tx_country IN ('US', 'USA') AND resp_code = 'APPROVE' AND transaction_type IN ('authorization.clearing', 'authorization.reversal') AND is_excluded = FALSE) AS m_dom_auth_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list NOT LIKE '%1010%' AND card_org = 'Master' AND normalized_tx_country NOT IN ('US', 'USA') AND resp_code = 'APPROVE' AND transaction_type IN ('authorization.clearing', 'authorization.reversal') AND is_excluded = FALSE) AS m_int_auth_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list NOT LIKE '%1010%' AND card_org = 'VISA' AND normalized_tx_country IN ('US', 'USA') AND resp_code = 'APPROVE' AND transaction_type IN ('authorization.clearing', 'authorization.reversal') AND is_excluded = FALSE) AS v_dom_auth_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list NOT LIKE '%1010%' AND card_org = 'VISA' AND normalized_tx_country NOT IN ('US', 'USA') AND resp_code = 'APPROVE' AND transaction_type IN ('authorization.clearing', 'authorization.reversal') AND is_excluded = FALSE) AS v_int_auth_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list NOT LIKE '%1010%' AND card_org = 'Master' AND normalized_tx_country NOT IN ('US', 'USA') AND resp_code = 'APPROVE' AND reason_code = 'APPROVE' AND transaction_type = 'authorization.reversal' AND is_excluded = FALSE) AS m_int_reversal_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list NOT LIKE '%1010%' AND card_org = 'VISA' AND normalized_tx_country NOT IN ('US', 'USA') AND resp_code = 'APPROVE' AND reason_code = 'APPROVE' AND transaction_type = 'authorization.reversal' AND is_excluded = FALSE) AS v_int_reversal_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list NOT LIKE '%1010%' AND normalized_tx_country IN ('US', 'USA') AND resp_code = 'APPROVE' AND reason_code = 'APPROVE' AND transaction_type = 'authorization.reversal' AND is_excluded = FALSE) AS dom_reversal_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list LIKE '%1010%' AND card_org = 'Master' AND normalized_tx_country IN ('US', 'USA') AND is_excluded = FALSE AND (resp_code IS NULL OR resp_code <> 'DECLINE')) AS av_m_dom_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list LIKE '%1010%' AND card_org = 'Master' AND normalized_tx_country NOT IN ('US', 'USA') AND is_excluded = FALSE AND (resp_code IS NULL OR resp_code <> 'DECLINE')) AS av_m_int_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list LIKE '%1010%' AND card_org = 'VISA' AND normalized_tx_country IN ('US', 'USA') AND is_excluded = FALSE AND (resp_code IS NULL OR resp_code <> 'DECLINE')) AS av_v_dom_count,
        COUNT(DISTINCT source_id) FILTER (WHERE normalized_business_code_list LIKE '%1010%' AND card_org = 'VISA' AND normalized_tx_country NOT IN ('US', 'USA') AND is_excluded = FALSE AND (resp_code IS NULL OR resp_code <> 'DECLINE')) AS av_v_int_count,
        MIN(update_time) AS min_dwm_update_time,
        MAX(update_time) AS max_dwm_update_time
    FROM versions
    GROUP BY data_version
)
SELECT *
FROM metric
ORDER BY data_version;
