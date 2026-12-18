--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-18 10:33:00
-- Updated Time:   2026-12-18 10:42:00
-- Description:    数仓 V2 销售业绩明细表与汇总表每日刷新函数（不建中间物化视图）
-- 作业元信息：
--   作业类型：ADBPG刷新函数脚本
--   运行方式：
--     1. T+1 每日调度（由 Flink JDBC 包装任务调用）：
--        SELECT "dws"."sp_refresh_sales_performance_v2_daily"(6, NULL);
--     2. 特殊情况人工补刷指定单月（如 2026-11-01）：
--        SELECT "dws"."sp_refresh_sales_performance_v2_daily"(1, DATE '2026-11-01');
-- Notes:
--   1. 本脚本只创建数据库函数，不注册数据库内置定时任务；只能在 ADBPG 执行，不能提交到 Flink SQL Gateway。
--   2. 使用 advisory lock 避免重复调度并发刷新。
--   3. 直接按目标 settlement_month 覆盖写入 dws_sales_performance_detail_v2_p 与 dws_sales_performance_summary_v2_p。
--   4. 底层按 revenue_type 存 3 类事实行：NON_API_RECEIVED / API_RECEIVABLE / API_RECEIVED，不冗余 department_id。
--   5. 完整迁入 1.0 mv_sales_commission_recent_estimate_v3.sql 的 10 项销售成本归集、量子卡渠道返现加回、
--      qbit_card_collection_fee 专项扣减与 physical_card_gp 实体卡专项毛利。
--   6. V2 适配：
--      - global_account_offline_fee_cost（payment_transaction_record fee_cost）归属 global_payouts；
--      - 成本与返现/扣减仅在应计行（NON_API_RECEIVED + API_RECEIVABLE）间分摊，API_RECEIVED 行 cogs = 0，防重复计成本；
--      - 接入 ods.ods_qbit_finance_adjustment（后续单客户/销售调账仅在此表维护）。
--********************************************************************--

CREATE OR REPLACE FUNCTION "dws"."sp_refresh_sales_performance_v2_daily"(
    p_lookback_months int4 DEFAULT 6,
    p_target_month date DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_lock_key bigint := hashtext('dws.sales_performance_v2.daily_refresh')::bigint;
    v_locked boolean;
    v_start_month date;
    v_end_month_exclusive date;
BEGIN
    v_locked := pg_try_advisory_lock(v_lock_key);
    IF NOT v_locked THEN
        RAISE NOTICE 'dws.sales_performance_v2 daily refresh is already running, skip this call.';
        RETURN;
    END IF;

    BEGIN
        -- 1. 确定本次刷新的账期月时间窗口（支持人工指定单月，或默认 T+1 滚动近 N 个月）
        IF p_target_month IS NOT NULL THEN
            v_start_month := date_trunc('month', p_target_month)::date;
            v_end_month_exclusive := (v_start_month + interval '1 month')::date;
        ELSE
            v_start_month := date_trunc('month', CURRENT_DATE - make_interval(months => GREATEST(p_lookback_months, 1)))::date;
            v_end_month_exclusive := (date_trunc('month', CURRENT_DATE) + interval '1 month')::date;
        END IF;

        -- 2. 删除目标窗口旧明细并重算写入 dws.dws_sales_performance_detail_v2_p
        DELETE FROM "dws"."dws_sales_performance_detail_v2_p"
        WHERE settlement_month >= v_start_month
          AND settlement_month < v_end_month_exclusive;

        WITH
        -- ==================== 公共维表辅助 ====================
        account_root_relation AS (
            SELECT
                account_id::varchar AS account_id,
                root_id::varchar AS root_id
            FROM public.api_account_relation
            WHERE delete_time IS NULL
        ),
        crypto_rule_departments AS (
            SELECT DISTINCT department_id
            FROM "dim"."dim_sales_commission_rule"
            WHERE enabled = true
              AND delete_time IS NULL
              AND (product = 'crypto' OR product IS NULL)
        ),
        -- 仅用于加密承兑成本区分海外二部（1851130772357509121），不落表 department_id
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

        -- ==================== 一、业务收入事实（3 类 revenue_type） ====================
        -- 1.1 非 API 实收：全球账户（仅计入金手续费 + 换汇手续费，排除付款手续费）
        ga_non_api AS (
            SELECT
                date_trunc('month', d.create_date::timestamp)::date AS settlement_month,
                'NON_API_RECEIVED'::varchar(32) AS revenue_type,
                d.root_account_id,
                'group_account'::varchar(64) AS product,
                NULLIF(TRIM(d.provider_st), '') AS provider,
                NULL::varchar(64) AS item,
                'global_account_income'::varchar(128) AS metric_code,
                NULLIF(TRIM(d.sale_id), '') AS sale_id,
                NULLIF(TRIM(d.am_id), '') AS am_id,
                date_trunc('month', d.create_date::timestamp)::date AS activity_month,
                date_trunc('month', d.create_date::timestamp)::date AS collection_month,
                SUM(COALESCE(d.income_value, 0))::numeric(20,4) AS gross_revenue,
                0::numeric(20,4) AS rebate_amount
            FROM dwm.dwm_global_account_sales_revenue_daily d
            WHERE d.create_date >= v_start_month
              AND d.create_date < v_end_month_exclusive
              AND d.metric_code IN ('deposit_fee', 'fx_income')
              AND NULLIF(TRIM(d.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 5, 8, 9
        ),
        -- 1.2 非 API 实收：全球付款（Global Payouts，独立拆分；后续对齐 dws_metrics_sales_revenue_monthly/global_payouts）
        gp_non_api AS (
            SELECT
                date_trunc('month', d.create_date::timestamp)::date AS settlement_month,
                'NON_API_RECEIVED'::varchar(32) AS revenue_type,
                d.root_account_id,
                'global_payouts'::varchar(64) AS product,
                NULLIF(TRIM(d.provider_st), '') AS provider,
                NULL::varchar(64) AS item,
                'payment_fee'::varchar(128) AS metric_code,
                NULLIF(TRIM(d.sale_id), '') AS sale_id,
                NULLIF(TRIM(d.am_id), '') AS am_id,
                date_trunc('month', d.create_date::timestamp)::date AS activity_month,
                date_trunc('month', d.create_date::timestamp)::date AS collection_month,
                SUM(COALESCE(d.income_value, 0))::numeric(20,4) AS gross_revenue,
                0::numeric(20,4) AS rebate_amount
            FROM dwm.dwm_global_account_sales_revenue_daily d
            WHERE d.create_date >= v_start_month
              AND d.create_date < v_end_month_exclusive
              AND d.metric_code = 'payment_fee'
              AND NULLIF(TRIM(d.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 5, 8, 9
        ),
        -- 1.3 非 API 实收：量子卡总收入（main_fee + virtual_card_create_fee + recharge_fee + pc_channel_rebate）
        card_non_api_src AS (
            SELECT create_date AS business_date, root_account_id, provider_st AS provider, sale_id, am_id, income_value
            FROM dwm.dwm_qbit_card_main_fee_sales_detail
            WHERE create_date >= v_start_month AND create_date < v_end_month_exclusive
            UNION ALL
            SELECT create_date, root_account_id, provider_st, sale_id, am_id, income_value
            FROM dwm.dwm_qbit_virtual_card_create_fee_sales_detail
            WHERE create_date >= v_start_month AND create_date < v_end_month_exclusive
            UNION ALL
            SELECT create_month, root_account_id, provider_st, sale_id, am_id, income_value
            FROM dwm.dwm_qbit_card_recharge_fee_channel_monthly_share
            WHERE create_month >= v_start_month AND create_month < v_end_month_exclusive
            UNION ALL
            SELECT create_date, root_account_id, provider_st, sale_id, am_id, income_value
            FROM dwm.dwm_qbit_card_cash_back_file_up_sales_detail
            WHERE create_date >= v_start_month AND create_date < v_end_month_exclusive
              AND product = 'qbit_card'
              AND metric_code = 'qbit_card_cash_back_file_up_amount'
        ),
        card_non_api AS (
            SELECT
                date_trunc('month', s.business_date::timestamp)::date AS settlement_month,
                'NON_API_RECEIVED'::varchar(32) AS revenue_type,
                s.root_account_id,
                'qbit_card'::varchar(64) AS product,
                NULLIF(TRIM(s.provider), '') AS provider,
                NULL::varchar(64) AS item,
                'qbit_card_income'::varchar(128) AS metric_code,
                NULLIF(TRIM(s.sale_id), '') AS sale_id,
                NULLIF(TRIM(s.am_id), '') AS am_id,
                date_trunc('month', s.business_date::timestamp)::date AS activity_month,
                date_trunc('month', s.business_date::timestamp)::date AS collection_month,
                SUM(COALESCE(s.income_value, 0))::numeric(20,4) AS gross_revenue,
                0::numeric(20,4) AS rebate_amount
            FROM card_non_api_src s
            WHERE NULLIF(TRIM(s.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 5, 8, 9
        ),
        -- 1.4 非 API 实收：加密资产承兑手续费
        crypto_non_api AS (
            SELECT
                date_trunc('month', d.create_date::timestamp)::date AS settlement_month,
                'NON_API_RECEIVED'::varchar(32) AS revenue_type,
                d.root_account_id,
                'crypto'::varchar(64) AS product,
                NULL::varchar(128) AS provider,
                NULL::varchar(64) AS item,
                'crypto_connect_income'::varchar(128) AS metric_code,
                NULLIF(TRIM(d.sale_id), '') AS sale_id,
                NULLIF(TRIM(d.am_id), '') AS am_id,
                date_trunc('month', d.create_date::timestamp)::date AS activity_month,
                date_trunc('month', d.create_date::timestamp)::date AS collection_month,
                SUM(COALESCE(d.income_value, 0))::numeric(20,4) AS gross_revenue,
                0::numeric(20,4) AS rebate_amount
            FROM dwm.dwm_crypto_connect_sales_revenue_daily d
            WHERE d.create_date >= v_start_month
              AND d.create_date < v_end_month_exclusive
              AND d.metric_code = 'assets_acceptance_fee'
              AND NULLIF(TRIM(d.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 8, 9
        ),
        -- 1.5 非 API 实收：线下 API 收入 + 实体卡制卡费
        offline_and_physical_non_api AS (
            SELECT
                d.settlement_month,
                'NON_API_RECEIVED'::varchar(32) AS revenue_type,
                d.root_account_id,
                'open_api'::varchar(64) AS product,
                NULLIF(TRIM(d.provider), '') AS provider,
                'api_one_time_fee'::varchar(64) AS item,
                'offline_api_income_amount'::varchar(128) AS metric_code,
                NULLIF(TRIM(d.sale_id), '') AS sale_id,
                NULLIF(TRIM(d.am_id), '') AS am_id,
                d.settlement_month AS activity_month,
                d.settlement_month AS collection_month,
                SUM(COALESCE(d.metric_value, 0))::numeric(20,4) AS gross_revenue,
                0::numeric(20,4) AS rebate_amount
            FROM dwm.dwm_bi_month_tag_sales_attribution_detail d
            WHERE d.settlement_month >= v_start_month
              AND d.settlement_month < v_end_month_exclusive
              AND d.product = 'bi_month_tag'
              AND d.metric_code = 'offline_api_income_amount'
              AND NULLIF(TRIM(d.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 5, 8, 9

            UNION ALL

            SELECT
                date_trunc('month', f.create_date::timestamp)::date AS settlement_month,
                'NON_API_RECEIVED'::varchar(32) AS revenue_type,
                f.root_account_id,
                'qbit_card'::varchar(64) AS product,
                NULLIF(TRIM(f.provider_st), '') AS provider,
                'physical_card_fee'::varchar(64) AS item,
                'card_creation_fee_amount'::varchar(128) AS metric_code,
                NULLIF(TRIM(f.sale_id), '') AS sale_id,
                NULLIF(TRIM(f.am_id), '') AS am_id,
                date_trunc('month', f.create_date::timestamp)::date AS activity_month,
                date_trunc('month', f.create_date::timestamp)::date AS collection_month,
                SUM(COALESCE(f.income_value, 0))::numeric(20,4) AS gross_revenue,
                0::numeric(20,4) AS rebate_amount
            FROM dwm.dwm_qbit_card_wallet_fee_sales_detail f
            WHERE f.create_date >= v_start_month
              AND f.create_date < v_end_month_exclusive
              AND f.product = 'qbit_card'
              AND f.metric_code = 'card_creation_fee_amount'
              AND NULLIF(TRIM(f.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 5, 8, 9
        ),
        -- 1.6 客户返现扣减（归属 NON_API_RECEIVED）
        client_rebates AS (
            SELECT
                date_trunc('month', r.create_date::timestamp)::date AS settlement_month,
                'NON_API_RECEIVED'::varchar(32) AS revenue_type,
                r.root_account_id,
                CASE r.product
                    WHEN 'global_account' THEN 'group_account'
                    WHEN 'crypto_connect' THEN 'crypto'
                    ELSE r.product
                END::varchar(64) AS product,
                NULLIF(TRIM(r.provider), '') AS provider,
                NULL::varchar(64) AS item,
                r.metric_code::varchar(128) AS metric_code,
                NULLIF(TRIM(r.sale_id), '') AS sale_id,
                NULLIF(TRIM(r.am_id), '') AS am_id,
                date_trunc('month', r.create_date::timestamp)::date AS activity_month,
                date_trunc('month', r.create_date::timestamp)::date AS collection_month,
                0::numeric(20,4) AS gross_revenue,
                SUM(COALESCE(r.income_value, 0))::numeric(20,4) AS rebate_amount
            FROM dwm.dwm_client_rebate_sales_attribution_detail r
            WHERE r.create_date >= v_start_month
              AND r.create_date < v_end_month_exclusive
              AND r.metric_code IN (
                  'global_account_client_rebates',
                  'qbit_card_client_rebates',
                  'crypto_connect_client_rebates'
              )
              AND NULLIF(TRIM(r.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 4, 5, 7, 8, 9
        ),
        -- 1.7 API 下的应收（三类 month_receivable，按账期月 settlement_month 归属）
        api_receivable AS (
            SELECT
                r.settlement_month,
                'API_RECEIVABLE'::varchar(32) AS revenue_type,
                r.root_account_id,
                CASE r.product
                    WHEN 'global_account' THEN 'group_account'
                    WHEN 'crypto_connect' THEN 'crypto'
                    ELSE r.product
                END::varchar(64) AS product,
                NULLIF(TRIM(r.provider), '') AS provider,
                NULL::varchar(64) AS item,
                r.metric_code::varchar(128) AS metric_code,
                NULLIF(TRIM(r.sale_id), '') AS sale_id,
                NULLIF(TRIM(r.am_id), '') AS am_id,
                r.settlement_month AS activity_month,
                NULL::date AS collection_month,
                SUM(COALESCE(r.income_value, 0))::numeric(20,4) AS gross_revenue,
                0::numeric(20,4) AS rebate_amount
            FROM dws.dws_metrics_sales_revenue_monthly r
            WHERE r.delete_time IS NULL
              AND r.settlement_month >= v_start_month
              AND r.settlement_month < v_end_month_exclusive
              AND r.product IN ('global_account', 'open_api', 'crypto_connect')
              AND r.metric_code = 'month_receivable'
              AND NULLIF(TRIM(r.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 4, 5, 7, 8, 9
        ),
        -- 1.8 API 账单还款（按账期月 settlement_month 归属回对应账期；全球账户两项实收编码拆开保留）
        api_received AS (
            SELECT
                r.settlement_month,
                'API_RECEIVED'::varchar(32) AS revenue_type,
                r.root_account_id,
                CASE r.product
                    WHEN 'global_account' THEN 'group_account'
                    WHEN 'crypto_connect' THEN 'crypto'
                    ELSE r.product
                END::varchar(64) AS product,
                NULLIF(TRIM(r.provider), '') AS provider,
                NULL::varchar(64) AS item,
                r.metric_code::varchar(128) AS metric_code,
                NULLIF(TRIM(r.sale_id), '') AS sale_id,
                NULLIF(TRIM(r.am_id), '') AS am_id,
                r.settlement_month AS activity_month,
                MAX(date_trunc('month', r.report_date)::date) AS collection_month,
                SUM(COALESCE(r.income_value, 0))::numeric(20,4) AS gross_revenue,
                0::numeric(20,4) AS rebate_amount
            FROM dws.dws_metrics_sales_revenue_monthly r
            WHERE r.delete_time IS NULL
              AND r.settlement_month >= v_start_month
              AND r.settlement_month < v_end_month_exclusive
              AND (
                  (r.product = 'crypto_connect' AND r.metric_code = 'api_client_bill_monthly_fee_received_crypto')
                  OR (r.product = 'global_account' AND r.metric_code = 'api_client_bill_monthly_fee_received_global_account')
                  OR (r.product = 'global_account' AND r.metric_code = 'api_client_bill_monthly_api_fee_received_global_account')
                  OR (r.product = 'open_api' AND r.metric_code = 'month_revenue')
              )
              AND NULLIF(TRIM(r.root_account_id), '') IS NOT NULL
            GROUP BY 1, 3, 4, 5, 7, 8, 9
        ),
        biz_facts_base AS (
            SELECT
                settlement_month, revenue_type, root_account_id, product, provider, item, metric_code,
                sale_id, am_id, activity_month, collection_month,
                SUM(gross_revenue)::numeric(20,4) AS gross_revenue,
                SUM(rebate_amount)::numeric(20,4) AS rebate_amount,
                SUM(gross_revenue - rebate_amount)::numeric(20,4) AS effective_revenue
            FROM (
                SELECT * FROM ga_non_api
                UNION ALL SELECT * FROM gp_non_api
                UNION ALL SELECT * FROM card_non_api
                UNION ALL SELECT * FROM crypto_non_api
                UNION ALL SELECT * FROM offline_and_physical_non_api
                UNION ALL SELECT * FROM client_rebates
                UNION ALL SELECT * FROM api_receivable
                UNION ALL SELECT * FROM api_received
            ) u
            GROUP BY 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
        ),

        -- ==================== 二、1.0 销售成本归集（10 项） ====================
        -- 2.1 全球账户渠道成本（BZ/CL）
        global_account_channel_cost AS (
            SELECT
                c.source_month AS settlement_month,
                COALESCE(aar.root_id, c.account_id) AS root_account_id,
                'group_account'::varchar(64) AS product,
                NULL::varchar(128) AS provider,
                SUM(COALESCE(c.cost_amount, 0))::numeric(20,4) AS cogs
            FROM "dwm"."dwm_finance_channel_cost_p" c
            LEFT JOIN account_root_relation aar ON aar.account_id = c.account_id
            WHERE c.delete_time IS NULL
              AND c.source_month >= v_start_month
              AND c.source_month < v_end_month_exclusive
              AND c.product_line = 'GLOBAL_ACCOUNT'
              AND c.provider IN ('BZ', 'CL')
            GROUP BY c.source_month, COALESCE(aar.root_id, c.account_id)
        ),
        -- 2.2 全球账户结汇成本（SETTLEMENT_COST）
        global_account_settlement_cost AS (
            SELECT
                c.source_month AS settlement_month,
                COALESCE(aar.root_id, c.account_id) AS root_account_id,
                'group_account'::varchar(64) AS product,
                NULL::varchar(128) AS provider,
                SUM(COALESCE(c.cost_amount, 0))::numeric(20,4) AS cogs
            FROM "dwm"."dwm_finance_channel_cost_p" c
            LEFT JOIN account_root_relation aar ON aar.account_id = c.account_id
            WHERE c.delete_time IS NULL
              AND c.source_month >= v_start_month
              AND c.source_month < v_end_month_exclusive
              AND c.product_line = 'GLOBAL_ACCOUNT'
              AND c.cost_type = 'SETTLEMENT_COST'
            GROUP BY c.source_month, COALESCE(aar.root_id, c.account_id)
        ),
        -- 2.3 全球付款线下手续费成本（V2 拆分至 global_payouts；从 ods_payment_transaction_record.extra 提取 fee_cost）
        global_payouts_offline_fee_cost AS (
            SELECT
                date_trunc('month', ptr.submit_time)::date AS settlement_month,
                COALESCE(aar.root_id, ptr.account_id) AS root_account_id,
                'global_payouts'::varchar(64) AS product,
                NULL::varchar(128) AS provider,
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
              AND ptr.dt >= v_start_month
              AND ptr.dt < v_end_month_exclusive
              AND ptr.status = 'Closed'
              AND date_trunc('month', ptr.submit_time)::date >= v_start_month
              AND date_trunc('month', ptr.submit_time)::date < v_end_month_exclusive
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
            GROUP BY date_trunc('month', ptr.submit_time)::date, COALESCE(aar.root_id, ptr.account_id)
        ),
        -- 2.4 量子卡 BB 渠道成本
        qbit_card_bb_month_net_amount AS (
            SELECT
                date_trunc('month', report_date)::date AS settlement_month,
                SUM(COALESCE(total_net_amount, 0))::numeric(20,4) AS month_total_net_amount
            FROM "dws"."dws_bb_card_finance_daily_v2_p"
            WHERE delete_time IS NULL
              AND report_date >= v_start_month
              AND report_date < v_end_month_exclusive
            GROUP BY date_trunc('month', report_date)::date
        ),
        qbit_card_bb_cost AS (
            SELECT
                date_trunc('month', b.report_date)::date AS settlement_month,
                COALESCE(aar.root_id, b.account_id) AS root_account_id,
                'qbit_card'::varchar(64) AS product,
                'BB'::varchar(128) AS provider,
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
            LEFT JOIN account_root_relation aar ON aar.account_id = b.account_id
            LEFT JOIN qbit_card_bb_month_net_amount mn
              ON mn.settlement_month = date_trunc('month', b.report_date)::date
            WHERE b.delete_time IS NULL
              AND b.report_date >= v_start_month
              AND b.report_date < v_end_month_exclusive
            GROUP BY date_trunc('month', b.report_date)::date, COALESCE(aar.root_id, b.account_id)
        ),
        -- 2.5 量子卡 IQ 渠道成本
        qbit_card_qi_cost AS (
            SELECT
                date_trunc('month', q.report_date)::date AS settlement_month,
                COALESCE(aar.root_id::varchar, q.account_id::varchar) AS root_account_id,
                'qbit_card'::varchar(64) AS product,
                'IQ'::varchar(128) AS provider,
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
            LEFT JOIN account_root_relation aar ON aar.account_id = q.account_id::varchar
            WHERE q.delete_time IS NULL
              AND q.report_date >= v_start_month
              AND q.report_date < v_end_month_exclusive
            GROUP BY date_trunc('month', q.report_date)::date, COALESCE(aar.root_id::varchar, q.account_id::varchar)
        ),
        -- 2.6 量子卡 SL 渠道成本
        qbit_card_sl_cost AS (
            SELECT
                date_trunc('month', s.report_date)::date AS settlement_month,
                COALESCE(aar.root_id, s.account_id) AS root_account_id,
                'qbit_card'::varchar(64) AS product,
                'SL'::varchar(128) AS provider,
                SUM(COALESCE(s.cost_fixed_fee, 0))::numeric(20,4) AS cogs
            FROM "dws"."dws_sl_card_finance_daily_p" s
            LEFT JOIN account_root_relation aar ON aar.account_id = s.account_id
            WHERE s.delete_time IS NULL
              AND s.report_date >= v_start_month
              AND s.report_date < v_end_month_exclusive
            GROUP BY date_trunc('month', s.report_date)::date, COALESCE(aar.root_id, s.account_id)
        ),
        -- 2.7 量子卡 BPC 渠道成本（映射 QI）
        qbit_card_bpc_cost AS (
            SELECT
                c.source_month AS settlement_month,
                COALESCE(aar.root_id, c.account_id) AS root_account_id,
                'qbit_card'::varchar(64) AS product,
                'QI'::varchar(128) AS provider,
                SUM(COALESCE(c.cost_amount, 0))::numeric(20,4) AS cogs
            FROM "dwm"."dwm_finance_channel_cost_p" c
            LEFT JOIN account_root_relation aar ON aar.account_id = c.account_id
            WHERE c.delete_time IS NULL
              AND c.source_month >= v_start_month
              AND c.source_month < v_end_month_exclusive
              AND c.product_line = 'QUANTUM_CARD'
              AND c.provider = 'BPC'
            GROUP BY c.source_month, COALESCE(aar.root_id, c.account_id)
        ),
        -- 2.8 量子卡 BZ 渠道成本
        qbit_card_bz_cost AS (
            SELECT
                date_trunc('month', z.report_date)::date AS settlement_month,
                COALESCE(aar.root_id, z.account_id) AS root_account_id,
                'qbit_card'::varchar(64) AS product,
                'BZ'::varchar(128) AS provider,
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
            LEFT JOIN account_root_relation aar ON aar.account_id = z.account_id
            WHERE z.delete_time IS NULL
              AND z.report_date >= v_start_month
              AND z.report_date < v_end_month_exclusive
            GROUP BY date_trunc('month', z.report_date)::date, COALESCE(aar.root_id, z.account_id)
        ),
        -- 2.9 加密承兑成本（0.09%，海外销售二部含 fee = 0）
        crypto_acceptance_cost AS (
            SELECT
                r.settlement_month,
                r.root_account_id,
                'crypto'::varchar(64) AS product,
                NULLIF(TRIM(r.provider), '')::varchar(128) AS provider,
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
            LEFT JOIN crypto_sale_department_mapping csdm
              ON csdm.sale_id = COALESCE(r.sale_id, r.am_id)
            WHERE r.delete_time IS NULL
              AND r.settlement_month >= v_start_month
              AND r.settlement_month < v_end_month_exclusive
              AND r.product = 'crypto_connect'
              AND r.metric_code IN ('assets_acceptance_fee_gt_zero', 'assets_acceptance_fee_eq_zero')
            GROUP BY r.settlement_month, r.root_account_id, NULLIF(TRIM(r.provider), '')
        ),
        -- 2.10 线下退款成本（全产品线）
        offline_refund_cost AS (
            SELECT
                date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date AS settlement_month,
                COALESCE(aar.root_id, t.account_id) AS root_account_id,
                CASE t.product_line
                    WHEN 'GLOBAL_ACCOUNT' THEN 'group_account'
                    WHEN 'QUANTUM_CARD' THEN 'qbit_card'
                    WHEN 'CRYPTO_ASSET' THEN 'crypto'
                END::varchar(64) AS product,
                CASE
                    WHEN t.product_line = 'GLOBAL_ACCOUNT' THEN NULL::varchar(128)
                    ELSE 'OFFLINE_REFUND'::varchar(128)
                END AS provider,
                SUM(COALESCE(t.amount, 0))::numeric(20,4) AS cogs
            FROM ods.ods_bi_month_tag t
            LEFT JOIN account_root_relation aar ON aar.account_id = t.account_id
            WHERE t.delete_time IS NULL
              AND t.account_id IS NOT NULL
              AND t.tag = 'OFFLINE_REFUND'
              AND date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date >= v_start_month
              AND date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date < v_end_month_exclusive
            GROUP BY date_trunc('month', t.statistics_time AT TIME ZONE 'Asia/Shanghai')::date, COALESCE(aar.root_id, t.account_id), t.product_line
        ),
        v_cost_by_account_product AS (
            SELECT
                settlement_month, root_account_id, product, provider,
                SUM(cogs)::numeric(20,4) AS cogs
            FROM (
                SELECT settlement_month, root_account_id, product, provider, cogs FROM global_account_channel_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM global_account_settlement_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM global_payouts_offline_fee_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_bb_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_qi_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_sl_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_bpc_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM qbit_card_bz_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM crypto_acceptance_cost
                UNION ALL SELECT settlement_month, root_account_id, product, provider, cogs FROM offline_refund_cost
            ) cost_union
            WHERE product IS NOT NULL
            GROUP BY settlement_month, root_account_id, product, provider
        ),

        -- ==================== 三、量子卡渠道返现、专项扣减与实体卡专项毛利 ====================
        qbit_card_channel_rebate AS (
            SELECT
                settlement_month, root_account_id, product, provider,
                SUM(channel_rebate)::numeric(20,4) AS channel_rebate
            FROM (
                SELECT
                    date_trunc('month', b.report_date)::date AS settlement_month,
                    COALESCE(aar.root_id, b.account_id) AS root_account_id,
                    'qbit_card'::varchar(64) AS product,
                    'BB'::varchar(128) AS provider,
                    SUM(COALESCE(b.cashback_income, 0))::numeric(20,4) AS channel_rebate
                FROM "dws"."dws_bb_card_finance_daily_v2_p" b
                LEFT JOIN account_root_relation aar ON aar.account_id = b.account_id
                WHERE b.delete_time IS NULL
                  AND b.report_date >= v_start_month
                  AND b.report_date < v_end_month_exclusive
                GROUP BY date_trunc('month', b.report_date)::date, COALESCE(aar.root_id, b.account_id)

                UNION ALL

                SELECT
                    date_trunc('month', q.report_date)::date AS settlement_month,
                    COALESCE(aar.root_id::varchar, q.account_id::varchar) AS root_account_id,
                    'qbit_card'::varchar(64) AS product,
                    'IQ'::varchar(128) AS provider,
                    ABS(SUM(
                        COALESCE(q.rebate_interchange_base_amt, 0) * 1
                      + COALESCE(q.rebate_incentive_base_amt, 0) * COALESCE(q.rebate_incentive_rate, 0)
                    ))::numeric(20,4) AS channel_rebate
                FROM "dws"."dws_qi_card_finance_daily_v2_p" q
                LEFT JOIN account_root_relation aar ON aar.account_id = q.account_id::varchar
                WHERE q.delete_time IS NULL
                  AND q.report_date >= v_start_month
                  AND q.report_date < v_end_month_exclusive
                GROUP BY date_trunc('month', q.report_date)::date, COALESCE(aar.root_id::varchar, q.account_id::varchar)

                UNION ALL

                SELECT
                    date_trunc('month', z.report_date)::date AS settlement_month,
                    COALESCE(aar.root_id, z.account_id) AS root_account_id,
                    'qbit_card'::varchar(64) AS product,
                    'BZ'::varchar(128) AS provider,
                    ABS(SUM(
                        COALESCE(z.clearing_base_amt, 0) * COALESCE(z.reimbursement_rate, 0)
                    ))::numeric(20,4) AS channel_rebate
                FROM "dws"."dws_bz_card_finance_daily_v2_p" z
                LEFT JOIN account_root_relation aar ON aar.account_id = z.account_id
                WHERE z.delete_time IS NULL
                  AND z.report_date >= v_start_month
                  AND z.report_date < v_end_month_exclusive
                GROUP BY date_trunc('month', z.report_date)::date, COALESCE(aar.root_id, z.account_id)
            ) rebate_union
            GROUP BY settlement_month, root_account_id, product, provider
        ),
        commission_metric_deduction AS (
            SELECT
                r.settlement_month,
                r.root_account_id,
                'qbit_card'::varchar(64) AS product,
                NULLIF(TRIM(r.provider), '')::varchar(128) AS provider,
                SUM(COALESCE(r.income_value, 0))::numeric(20,4) AS deduction_amount
            FROM "dws"."dws_metrics_sales_revenue_monthly" r
            WHERE r.delete_time IS NULL
              AND r.settlement_month >= v_start_month
              AND r.settlement_month < v_end_month_exclusive
              AND r.product = 'qbit_card'
              AND r.metric_code = 'qbit_card_collection_fee'
            GROUP BY r.settlement_month, r.root_account_id, NULLIF(TRIM(r.provider), '')
        ),
        qbit_card_physical_gp AS (
            SELECT
                r.settlement_month,
                r.root_account_id,
                NULLIF(TRIM(r.provider), '')::varchar(128) AS provider,
                SUM(COALESCE(r.income_value, 0))::numeric(20,4) AS physical_card_gp
            FROM "dws"."dws_metrics_sales_revenue_monthly" r
            WHERE r.delete_time IS NULL
              AND r.settlement_month >= v_start_month
              AND r.settlement_month < v_end_month_exclusive
              AND r.product = 'qbit_card'
              AND r.metric_code = 'physical_card_gp'
            GROUP BY r.settlement_month, r.root_account_id, NULLIF(TRIM(r.provider), '')
        ),

        -- ==================== 四、成本/返现/专项毛利分摊（仅对 NON_API_RECEIVED + API_RECEIVABLE 应计行分摊） ====================
        accrual_with_cost AS (
            SELECT
                x.settlement_month,
                x.revenue_type,
                x.root_account_id,
                x.product,
                x.provider,
                x.item,
                x.metric_code,
                x.sale_id,
                x.am_id,
                x.activity_month,
                x.collection_month,
                (
                    x.gross_revenue
                    + CASE WHEN x.product = 'qbit_card' AND x.cost_allocation_rn = 1 THEN x.total_channel_rebate ELSE 0 END
                )::numeric(20,4) AS gross_revenue,
                (
                    x.rebate_amount
                    + CASE
                        WHEN x.product_effective_revenue <> 0
                          THEN x.provider_metric_deduction * x.effective_revenue / x.product_effective_revenue
                        ELSE 0
                      END
                    + CASE
                        WHEN x.all_product_effective_revenue <> 0
                          THEN x.unscoped_metric_deduction * x.effective_revenue / x.all_product_effective_revenue
                        ELSE 0
                      END
                )::numeric(20,4) AS rebate_amount,
                (
                    CASE
                        WHEN x.product_effective_revenue <> 0
                          THEN x.provider_cogs * x.effective_revenue / x.product_effective_revenue
                        WHEN x.cost_allocation_rn = 1
                          THEN x.provider_cogs
                        ELSE 0
                    END
                    + CASE
                        WHEN x.all_product_effective_revenue <> 0
                          THEN x.unscoped_cogs * x.effective_revenue / x.all_product_effective_revenue
                        WHEN x.all_cost_allocation_rn = 1
                          THEN x.unscoped_cogs
                        ELSE 0
                    END
                )::numeric(20,4) AS cogs,
                0::numeric(20,4) AS estimated_fi_cost,
                CASE
                    WHEN x.product = 'qbit_card' AND x.cost_allocation_rn = 1
                      THEN x.physical_card_gp
                    ELSE 0
                END::numeric(20,4) AS physical_card_gp,
                false AS is_adjustment,
                NULL::int8 AS adjustment_id
            FROM (
                SELECT
                    b.*,
                    COALESCE(c.provider_cogs, 0)::numeric(20,4) AS provider_cogs,
                    COALESCE(c.unscoped_cogs, 0)::numeric(20,4) AS unscoped_cogs,
                    COALESCE(md.provider_metric_deduction, 0)::numeric(20,4) AS provider_metric_deduction,
                    COALESCE(md.unscoped_metric_deduction, 0)::numeric(20,4) AS unscoped_metric_deduction,
                    COALESCE(r.channel_rebate, 0)::numeric(20,4) AS total_channel_rebate,
                    COALESCE(pg.physical_card_gp, 0)::numeric(20,4) AS physical_card_gp,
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
                            b.am_id NULLS LAST,
                            b.revenue_type,
                            b.metric_code NULLS LAST
                    ) AS cost_allocation_rn,
                    ROW_NUMBER() OVER (
                        PARTITION BY b.settlement_month, b.root_account_id, b.product
                        ORDER BY
                            CASE WHEN b.effective_revenue <> 0 THEN 0 ELSE 1 END,
                            b.effective_revenue DESC,
                            b.sale_id NULLS LAST,
                            b.am_id NULLS LAST,
                            b.revenue_type,
                            b.metric_code NULLS LAST
                    ) AS all_cost_allocation_rn
                FROM biz_facts_base b
                LEFT JOIN LATERAL (
                    SELECT
                        SUM(CASE WHEN NULLIF(TRIM(c.provider), '') IS NULL THEN c.cogs ELSE 0 END) AS unscoped_cogs,
                        SUM(CASE WHEN NULLIF(TRIM(c.provider), '') IS NOT NULL AND NULLIF(TRIM(c.provider), '') = NULLIF(TRIM(b.provider), '') THEN c.cogs ELSE 0 END) AS provider_cogs
                    FROM v_cost_by_account_product c
                    WHERE c.settlement_month = b.settlement_month
                      AND c.root_account_id = b.root_account_id
                      AND c.product = b.product
                ) c ON true
                LEFT JOIN LATERAL (
                    SELECT
                        SUM(CASE WHEN NULLIF(TRIM(md.provider), '') IS NULL THEN md.deduction_amount ELSE 0 END) AS unscoped_metric_deduction,
                        SUM(CASE WHEN NULLIF(TRIM(md.provider), '') IS NOT NULL AND NULLIF(TRIM(md.provider), '') = NULLIF(TRIM(b.provider), '') THEN md.deduction_amount ELSE 0 END) AS provider_metric_deduction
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
                LEFT JOIN qbit_card_physical_gp pg
                  ON pg.settlement_month = b.settlement_month
                 AND pg.root_account_id = b.root_account_id
                 AND COALESCE(pg.provider, '') = COALESCE(b.provider, '')
                WHERE b.revenue_type IN ('NON_API_RECEIVED', 'API_RECEIVABLE')
            ) x
        ),
        -- API 账单还款行不重复分摊成本（cogs = 0），后端按未回款收入占比动态分摊成本
        api_received_rows AS (
            SELECT
                b.settlement_month,
                b.revenue_type,
                b.root_account_id,
                b.product,
                b.provider,
                b.item,
                b.metric_code,
                b.sale_id,
                b.am_id,
                b.activity_month,
                b.collection_month,
                b.gross_revenue,
                b.rebate_amount,
                0::numeric(20,4) AS cogs,
                0::numeric(20,4) AS estimated_fi_cost,
                0::numeric(20,4) AS physical_card_gp,
                false AS is_adjustment,
                NULL::int8 AS adjustment_id
            FROM biz_facts_base b
            WHERE b.revenue_type = 'API_RECEIVED'
        ),
        -- 新财务调账（读取 Flink 同步至 ODS 的 ods.ods_qbit_finance_adjustment）
        adj_facts AS (
            SELECT
                a.settlement_month,
                CASE
                    WHEN a.collection_status IN ('unpaid', 'unbilled') THEN 'API_RECEIVABLE'
                    ELSE 'NON_API_RECEIVED'
                END::varchar(32) AS revenue_type,
                a.root_account_id,
                a.product,
                NULLIF(TRIM(a.channel), '') AS provider,
                a.adjustment_type::varchar(64) AS item,
                'finance_adjustment'::varchar(128) AS metric_code,
                NULLIF(TRIM(a.sale_id), '') AS sale_id,
                NULLIF(TRIM(a.am_id), '') AS am_id,
                a.settlement_month AS activity_month,
                CASE
                    WHEN a.collection_status IN ('unpaid', 'unbilled') THEN NULL::date
                    ELSE a.settlement_month
                END AS collection_month,
                COALESCE(a.revenue_delta, 0)::numeric(20,4) AS gross_revenue,
                COALESCE(a.rebate_delta, 0)::numeric(20,4) AS rebate_amount,
                COALESCE(a.cogs_delta, 0)::numeric(20,4) AS cogs,
                0::numeric(20,4) AS estimated_fi_cost,
                0::numeric(20,4) AS physical_card_gp,
                true AS is_adjustment,
                a.id AS adjustment_id
            FROM "ods"."ods_qbit_finance_adjustment" a
            WHERE a.delete_time IS NULL
              AND a.status = 'Approved'
              AND a.settlement_month >= v_start_month
              AND a.settlement_month < v_end_month_exclusive
        ),
        all_rows AS (
            SELECT * FROM accrual_with_cost
            UNION ALL SELECT * FROM api_received_rows
            UNION ALL SELECT * FROM adj_facts
        )
        INSERT INTO "dws"."dws_sales_performance_detail_v2_p" (
            id, settlement_month, revenue_type, root_account_id, product, provider, item, metric_code,
            sale_id, am_id, activity_month, collection_month,
            gross_revenue, rebate_amount, effective_revenue, cogs, estimated_fi_cost, physical_card_gp, gp,
            is_adjustment, adjustment_id, last_refresh_date, version, remarks, create_time, update_time, delete_time
        )
        SELECT
            abs(hashtext(concat_ws(':',
                to_char(settlement_month, 'YYYYMM'),
                revenue_type,
                root_account_id,
                product,
                COALESCE(provider, ''),
                COALESCE(item, ''),
                COALESCE(metric_code, ''),
                COALESCE(sale_id, ''),
                COALESCE(am_id, ''),
                COALESCE(adjustment_id::text, '0')
            )))::bigint AS id,
            settlement_month,
            revenue_type,
            root_account_id,
            product,
            provider,
            item,
            metric_code,
            sale_id,
            am_id,
            activity_month,
            collection_month,
            gross_revenue,
            rebate_amount,
            (gross_revenue - rebate_amount)::numeric(20,4) AS effective_revenue,
            cogs,
            estimated_fi_cost,
            physical_card_gp,
            (gross_revenue - rebate_amount - cogs + physical_card_gp)::numeric(20,4) AS gp,
            is_adjustment,
            adjustment_id,
            CURRENT_DATE,
            1,
            'daily refresh by sp_refresh_sales_performance_v2_daily',
            now(),
            now(),
            NULL
        FROM all_rows;

        -- 3. 覆盖写入 V2 汇总表 dws.dws_sales_performance_summary_v2_p（按 sale_id / am_id 展开，不存 department_id）
        DELETE FROM "dws"."dws_sales_performance_summary_v2_p"
        WHERE settlement_month >= v_start_month
          AND settlement_month < v_end_month_exclusive;

        WITH detail_user AS (
            SELECT
                settlement_month,
                revenue_type,
                sale_id AS display_sale_id,
                product,
                gross_revenue, rebate_amount, effective_revenue, cogs, estimated_fi_cost, physical_card_gp, gp
            FROM "dws"."dws_sales_performance_detail_v2_p"
            WHERE settlement_month >= v_start_month
              AND settlement_month < v_end_month_exclusive
              AND delete_time IS NULL
              AND sale_id IS NOT NULL
            UNION ALL
            SELECT
                settlement_month,
                revenue_type,
                am_id AS display_sale_id,
                product,
                gross_revenue, rebate_amount, effective_revenue, cogs, estimated_fi_cost, physical_card_gp, gp
            FROM "dws"."dws_sales_performance_detail_v2_p"
            WHERE settlement_month >= v_start_month
              AND settlement_month < v_end_month_exclusive
              AND delete_time IS NULL
              AND am_id IS NOT NULL
              AND (sale_id IS NULL OR sale_id <> am_id)
        )
        INSERT INTO "dws"."dws_sales_performance_summary_v2_p" (
            id, settlement_month, revenue_type, sale_id, product,
            total_gross_revenue, total_rebate, total_effective_revenue,
            total_cogs, total_estimated_fi_cost, total_physical_card_gp, total_gp,
            last_refresh_date, version, remarks, create_time, update_time, delete_time
        )
        SELECT
            abs(hashtext(concat_ws(':',
                to_char(settlement_month, 'YYYYMM'),
                display_sale_id,
                product,
                revenue_type
            )))::bigint AS id,
            settlement_month,
            revenue_type,
            display_sale_id AS sale_id,
            product,
            SUM(gross_revenue)::numeric(20,4) AS total_gross_revenue,
            SUM(rebate_amount)::numeric(20,4) AS total_rebate,
            SUM(effective_revenue)::numeric(20,4) AS total_effective_revenue,
            SUM(cogs)::numeric(20,4) AS total_cogs,
            SUM(estimated_fi_cost)::numeric(20,4) AS total_estimated_fi_cost,
            SUM(physical_card_gp)::numeric(20,4) AS total_physical_card_gp,
            SUM(gp)::numeric(20,4) AS total_gp,
            CURRENT_DATE,
            1,
            'daily refresh from dws_sales_performance_detail_v2_p',
            now(),
            now(),
            NULL
        FROM detail_user
        GROUP BY settlement_month, revenue_type, display_sale_id, product;

    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_advisory_unlock(v_lock_key);
        RAISE;
    END;

    PERFORM pg_advisory_unlock(v_lock_key);
END;
$$;

ALTER FUNCTION "dws"."sp_refresh_sales_performance_v2_daily"(int4, date)
  OWNER TO "flink_cdc_user";

COMMENT ON FUNCTION "dws"."sp_refresh_sales_performance_v2_daily"(int4, date) IS
  'V2 销售业绩每日刷新函数：完整迁入 1.0 成本与实体卡专项毛利，直接刷新 dws_sales_performance_detail_v2_p 与 dws_sales_performance_summary_v2_p';

-- 手动执行示例：
-- SELECT "dws"."sp_refresh_sales_performance_v2_daily"(6, NULL);
-- SELECT "dws"."sp_refresh_sales_performance_v2_daily"(1, DATE '2026-11-01');
