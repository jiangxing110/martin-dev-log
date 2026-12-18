1.应计总额 已回款部分 未回款部分
未回款部分 成本 拿成本* 未回款部分/应计总额的占比来算
2.
我觉得得先干Finance Adjustments这个 
新增上传excel的按钮，字段与New adjustment功能保持一致
会有可以新的客户 销售 调账表
3.本次需求对应销售收入报表一期 /Users/martinjiang/VsCodeProjects/martin-dev-log/sale-repoet原来记录的是有效收入
本次多了收入部分
WITH params AS (
    SELECT DATE '2026-09-01' AS start_date,
           DATE '2026-10-01' AS end_date_exclusive
),
-- 日汇总层：三项手续费收入按月、归属键拆开。
fee_by_month AS (
    SELECT
        date_trunc('month', d.create_date::timestamp)::date AS settlement_month,
        d.root_account_id,
        NULLIF(TRIM(d.provider_st), '') AS provider,
        NULLIF(TRIM(d.sale_id), '') AS sale_id,
        NULLIF(TRIM(d.am_id), '') AS am_id,
        SUM(d.income_value) FILTER (WHERE d.metric_code = 'deposit_fee') AS deposit_fee,
        SUM(d.income_value) FILTER (WHERE d.metric_code = 'payment_fee') AS payment_fee,
        SUM(d.income_value) FILTER (WHERE d.metric_code = 'fx_income') AS fx_income,
        SUM(d.income_value)::numeric(20,3) AS global_account_income,
        0::numeric AS client_rebate_deduction
    FROM dwm.dwm_global_account_sales_revenue_daily d
    CROSS JOIN params p
    WHERE d.create_date >= p.start_date
      AND d.create_date < p.end_date_exclusive
      AND d.metric_code IN ('deposit_fee', 'payment_fee', 'fx_income')
      AND NULLIF(TRIM(d.root_account_id), '') IS NOT NULL
    GROUP BY 1, 2, 3, 4, 5
),
-- 归因明细层：客户返现按同一归属键汇总，转三位小数后取负。
rebate_by_month AS (
    SELECT
        date_trunc('month', r.create_date::timestamp)::date AS settlement_month,
        r.root_account_id,
        NULLIF(TRIM(r.provider), '') AS provider,
        NULLIF(TRIM(r.sale_id), '') AS sale_id,
        NULLIF(TRIM(r.am_id), '') AS am_id,
        0::numeric AS deposit_fee,
        0::numeric AS payment_fee,
        0::numeric AS fx_income,
        0::numeric AS global_account_income,
        -SUM(r.income_value)::numeric(20,3) AS client_rebate_deduction
    FROM dwm.dwm_client_rebate_sales_attribution_detail r
    CROSS JOIN params p
    WHERE r.create_date >= p.start_date
      AND r.create_date < p.end_date_exclusive
      AND r.product = 'global_account'
      AND r.metric_code = 'global_account_client_rebates'
      AND NULLIF(TRIM(r.root_account_id), '') IS NOT NULL
    GROUP BY 1, 2, 3, 4, 5
),
components AS (
    SELECT * FROM fee_by_month
    UNION ALL
    SELECT * FROM rebate_by_month
)
SELECT
    settlement_month,
    root_account_id,
    provider,
    sale_id,
    am_id,
    COALESCE(SUM(deposit_fee), 0) AS deposit_fee,
    COALESCE(SUM(payment_fee), 0) AS payment_fee,
    COALESCE(SUM(fx_income), 0) AS fx_income,
    SUM(global_account_income)::numeric(20,3) AS global_account_income,
    SUM(client_rebate_deduction)::numeric(20,3) AS client_rebate_deduction,
    SUM(global_account_income + client_rebate_deduction)::numeric(20,3) AS main
FROM components
GROUP BY settlement_month, root_account_id, provider, sale_id, am_id
ORDER BY settlement_month, root_account_id, provider, sale_id, am_id;
统计全球账户的收入 global_account_income

WITH params AS (
    SELECT DATE '2026-09-01' AS start_date,
           DATE '2026-10-01' AS end_date_exclusive
),
source_rows AS (
    SELECT create_date AS business_date, root_account_id,
           provider_st AS provider, sale_id, am_id, metric_code,
           'main_fee' AS component, income_value
    FROM dwm.dwm_qbit_card_main_fee_sales_detail

    UNION ALL

    SELECT create_date, root_account_id,
           provider_st, sale_id, am_id, metric_code,
           'virtual_card_create_fee', income_value
    FROM dwm.dwm_qbit_virtual_card_create_fee_sales_detail

    UNION ALL

    SELECT create_month, root_account_id,
           provider_st, sale_id, am_id, 'qbit_account_recharge_fee',
           'recharge_fee', income_value
    FROM dwm.dwm_qbit_card_recharge_fee_channel_monthly_share

    UNION ALL

    SELECT create_date, root_account_id,
           provider_st, sale_id, am_id, metric_code,
           'pc_channel_rebate', income_value
    FROM dwm.dwm_qbit_card_cash_back_file_up_sales_detail
    WHERE product = 'qbit_card'
      AND metric_code = 'qbit_card_cash_back_file_up_amount'

    UNION ALL

    SELECT create_date, root_account_id,
           provider, sale_id, am_id, metric_code,
           'client_rebate', income_value
    FROM dwm.dwm_client_rebate_sales_attribution_detail
    WHERE product = 'qbit_card'
      AND metric_code = 'qbit_card_client_rebates'
),
monthly_components AS (
    SELECT
        date_trunc('month', s.business_date::timestamp)::date AS settlement_month,
        s.root_account_id,
        NULLIF(TRIM(s.provider), '') AS provider,
        NULLIF(TRIM(s.sale_id), '') AS sale_id,
        NULLIF(TRIM(s.am_id), '') AS am_id,
        s.metric_code,
        s.component,
        SUM(s.income_value)::numeric(20,3) AS amount
    FROM source_rows s
    CROSS JOIN params p
    WHERE s.business_date >= p.start_date
      AND s.business_date < p.end_date_exclusive
      AND NULLIF(TRIM(s.root_account_id), '') IS NOT NULL
    GROUP BY 1, 2, 3, 4, 5, 6, 7
)
SELECT
    settlement_month,
    root_account_id,
    provider,
    sale_id,
    am_id,
    COALESCE(SUM(amount) FILTER (WHERE component = 'main_fee'), 0)
        AS main_fee,
    COALESCE(SUM(amount) FILTER (WHERE component = 'virtual_card_create_fee'), 0)
        AS virtual_card_create_fee,
    COALESCE(SUM(amount) FILTER (WHERE component = 'recharge_fee'), 0)
        AS recharge_fee,
    COALESCE(SUM(amount) FILTER (WHERE component = 'pc_channel_rebate'), 0)
        AS pc_channel_rebate,
    -COALESCE(SUM(amount) FILTER (WHERE component = 'client_rebate'), 0)
        AS client_rebate_deduction,
    SUM(CASE WHEN component = 'client_rebate' THEN -amount ELSE amount END)
        ::numeric(20,3) AS main
FROM monthly_components
GROUP BY 1, 2, 3, 4, 5
ORDER BY 1, 2, 3, 4, 5;
量子卡收入:main_fee+virtual_card_create_fee +recharge_fee+pc_channel_rebate

WITH params AS (
    SELECT DATE '2026-09-01' AS start_date,
           DATE '2026-10-01' AS end_date_exclusive
),
-- 承兑手续费：取日汇总，月表收入编码为 crypto_connect_income。
fee_by_month AS (
    SELECT
        date_trunc('month', d.create_date::timestamp)::date AS settlement_month,
        d.root_account_id,
        NULL::text AS provider,
        NULLIF(TRIM(d.sale_id), '') AS sale_id,
        NULLIF(TRIM(d.am_id), '') AS am_id,
        SUM(d.income_value)::numeric(20,3) AS crypto_connect_income,
        0::numeric AS client_rebate_deduction
    FROM dwm.dwm_crypto_connect_sales_revenue_daily d
    CROSS JOIN params p
    WHERE d.create_date >= p.start_date
      AND d.create_date < p.end_date_exclusive
      AND d.metric_code = 'assets_acceptance_fee'
      AND NULLIF(TRIM(d.root_account_id), '') IS NOT NULL
    GROUP BY 1, 2, 3, 4, 5
),
-- 客户返现：取归因 Detail，分组汇总转三位后取负。
rebate_by_month AS (
    SELECT
        date_trunc('month', r.create_date::timestamp)::date AS settlement_month,
        r.root_account_id,
        NULLIF(TRIM(r.provider), '') AS provider,
        NULLIF(TRIM(r.sale_id), '') AS sale_id,
        NULLIF(TRIM(r.am_id), '') AS am_id,
        0::numeric AS crypto_connect_income,
        -(SUM(r.income_value)::numeric(20,3)) AS client_rebate_deduction
    FROM dwm.dwm_client_rebate_sales_attribution_detail r
    CROSS JOIN params p
    WHERE r.create_date >= p.start_date
      AND r.create_date < p.end_date_exclusive
      AND r.product = 'crypto_connect'
      AND r.metric_code = 'crypto_connect_client_rebates'
      AND NULLIF(TRIM(r.root_account_id), '') IS NOT NULL
    GROUP BY 1, 2, 3, 4, 5
),
components AS (
    SELECT * FROM fee_by_month
    UNION ALL
    SELECT * FROM rebate_by_month
)
SELECT
    settlement_month,
    root_account_id,
    provider,
    sale_id,
    am_id,
    SUM(crypto_connect_income)::numeric(20,3) AS crypto_connect_income,
    SUM(client_rebate_deduction)::numeric(20,3) AS client_rebate_deduction,
    (
        SUM(crypto_connect_income) + SUM(client_rebate_deduction)
    )::numeric(20,3) AS main
FROM components
GROUP BY settlement_month, root_account_id, provider, sale_id, am_id
ORDER BY settlement_month, root_account_id, provider, sale_id, am_id;
加密收入:crypto_connect_income




WITH params AS (
    SELECT DATE '2026-08-01' AS start_date,
           DATE '2026-09-01' AS end_date_exclusive
),
offline_api_detail AS (
    SELECT
        d.settlement_month,
        d.root_account_id,
        d.provider,
        d.sale_id,
        d.am_id,
        d.metric_value
    FROM dwm.dwm_bi_month_tag_sales_attribution_detail d
    CROSS JOIN params p
    WHERE d.settlement_month >= p.start_date
      AND d.settlement_month < p.end_date_exclusive
      AND d.product = 'bi_month_tag'
      AND d.metric_code = 'offline_api_income_amount'
)
SELECT
    settlement_month AS report_date,
    settlement_month,
    root_account_id,
    'bi_month_tag' AS product,
    'offline_api_income_amount' AS metric_code,
    provider,
    sale_id,
    am_id,
    ROUND(SUM(metric_value), 3)::numeric(20,3) AS income_value,
    'base_metric' AS type_desc,
    COUNT(*) AS source_record_count
FROM offline_api_detail
GROUP BY settlement_month, root_account_id, provider, sale_id, am_id
ORDER BY settlement_month, root_account_id, provider, sale_id, am_id;
线下收入:income_value

WITH params AS (
    SELECT DATE '2026-10-01' AS start_date,
           DATE '2026-11-01' AS end_date_exclusive
),
contributions AS (
    SELECT
        f.create_date,
        f.root_account_id,
        NULLIF(TRIM(f.provider_st), '') AS provider,
        NULLIF(TRIM(f.sale_id), '') AS sale_id,
        NULLIF(TRIM(f.am_id), '') AS am_id,
        f.income_value::numeric AS card_creation_fee,
        0::numeric AS cost_card_quantity
    FROM dwm.dwm_qbit_card_wallet_fee_sales_detail f
    CROSS JOIN params p
    WHERE f.create_date >= p.start_date
      AND f.create_date < p.end_date_exclusive
      AND f.product = 'qbit_card'
      AND f.metric_code = 'card_creation_fee_amount'

    UNION ALL

    SELECT
        d.create_date,
        d.root_account_id,
        NULLIF(TRIM(d.provider_st), ''),
        NULLIF(TRIM(d.sale_id), ''),
        NULLIF(TRIM(d.am_id), ''),
        0::numeric,
        CASE d.metric_code
            WHEN 'active_physical_card_count' THEN d.card_quantity::numeric
            WHEN 'physical_card_other_created_count' THEN -d.card_quantity::numeric
        END
    FROM dwm.dwm_qbit_physical_card_created_daily d
    CROSS JOIN params p
    WHERE d.create_date >= p.start_date
      AND d.create_date < p.end_date_exclusive
      AND d.product = 'qbit_card'
      AND d.metric_code IN (
          'active_physical_card_count',
          'physical_card_other_created_count'
      )
),
monthly AS (
    SELECT
        date_trunc('month', create_date::timestamp)::date AS settlement_month,
        root_account_id,
        provider,
        sale_id,
        am_id,
        SUM(card_creation_fee) AS card_creation_fee,
        SUM(cost_card_quantity) AS cost_card_quantity
    FROM contributions
    GROUP BY 1, 2, 3, 4, 5
)
SELECT
    settlement_month,
    root_account_id,
    provider,
    sale_id,
    am_id,
    card_creation_fee,
    cost_card_quantity,
    4 * cost_card_quantity AS card_creation_cost,
    ROUND((card_creation_fee - 4 * cost_card_quantity) * 0.15, 3)
        AS physical_card_gp
FROM monthly
ORDER BY settlement_month, root_account_id, provider, sale_id, am_id;
实体卡fee:card_creation_fee


WITH params AS (
    SELECT DATE '2026-09-01' AS start_date,
           DATE '2026-10-01' AS end_date_exclusive
),
allocation_codes(metric_code, include_in_revenue) AS (
    VALUES
        ('api_client_bill_monthly_fee_received_amount', TRUE),
        ('api_client_bill_monthly_fx_fee_received_amount', TRUE),
        ('api_client_bill_monthly_crypto_fee_received_amount', TRUE),
        ('api_client_bill_one_time_api_fee_received_amount', TRUE),
        ('api_client_bill_monthly_api_fee_received_amount', TRUE),
        ('api_client_bill_revenue_adjustment_received_amount', TRUE),
        ('api_client_bill_uncategorized_fee_received_amount', TRUE),
        ('api_client_bill_monthly_kyc_fee_received_amount', FALSE),
        ('api_client_bill_minimum_commitment_received_amount', FALSE),
        ('api_client_bill_physical_card_fee_received_amount', FALSE)
),
revenue_detail AS (
    SELECT
        d.state_date AS report_date,
        d.root_account_id,
        d.provider,
        NULLIF(TRIM(d.sale_id), '') AS sale_id,
        NULLIF(TRIM(d.am_id), '') AS am_id,
        d.metric_code,
        d.income_value,
        CASE
            WHEN d.source_detail_id ~ '^DEBIT_RECORD:[0-9]+:'
                THEN split_part(d.source_detail_id, ':', 2)::bigint
            WHEN d.metric_source_id ~ '^RECEIVED:[0-9]+:'
                THEN split_part(d.metric_source_id, ':', 2)::bigint
        END AS debit_event_id
    FROM dwm.dwm_open_api_monthly_revenue_attribution_detail d
    CROSS JOIN params p
    WHERE d.product = 'open_api'
      AND d.state_date >= p.start_date
      AND d.state_date < p.end_date_exclusive
),
bill_month_by_debit AS (
    SELECT
        ids.debit_event_id,
        CASE WHEN LEFT(TRIM(b.bill_month), 7) ~ '^[1-9][0-9]{3}-(0[1-9]|1[0-2])$'
             THEN (LEFT(TRIM(b.bill_month), 7) || '-01')::date
        END AS settlement_month
    FROM (SELECT DISTINCT debit_event_id FROM revenue_detail) ids
    LEFT JOIN public.api_client_debit_record debit ON debit.id = ids.debit_event_id
    LEFT JOIN public.api_client_bill b ON b.id = debit.bill_id
),
allocated_by_debit AS (
    -- 排除项仍计入已分摊总额，避免从残差漏回收入。
    SELECT d.debit_event_id, SUM(d.income_value)::numeric(38,6) AS allocated_amount
    FROM revenue_detail d
    JOIN allocation_codes c ON c.metric_code = d.metric_code
    GROUP BY d.debit_event_id
),
contributions AS (
    SELECT
        d.report_date, b.settlement_month, d.root_account_id,
        d.provider, d.sale_id, d.am_id,
        d.income_value AS included_fee_amount,
        0::numeric AS residual_amount
    FROM revenue_detail d
    JOIN allocation_codes c ON c.metric_code = d.metric_code
    LEFT JOIN bill_month_by_debit b ON b.debit_event_id = d.debit_event_id
    WHERE c.include_in_revenue

    UNION ALL

    SELECT
        d.report_date, b.settlement_month, d.root_account_id,
        NULL::text AS provider, d.sale_id, d.am_id,
        0::numeric,
        (d.income_value - COALESCE(a.allocated_amount, 0))::numeric(38,6)
    FROM revenue_detail d
    LEFT JOIN bill_month_by_debit b ON b.debit_event_id = d.debit_event_id
    LEFT JOIN allocated_by_debit a ON a.debit_event_id = d.debit_event_id
    WHERE d.metric_code = 'api_client_bill_actual_received_amount'
)
SELECT
    report_date,
    settlement_month,
    root_account_id,
    'open_api' AS product,
    'month_revenue' AS metric_code,
    provider,
    sale_id,
    am_id,
    SUM(included_fee_amount) AS included_fee_amount,
    SUM(residual_amount) AS residual_amount,
    SUM(included_fee_amount + residual_amount)::numeric(20,3) AS month_revenue
FROM contributions
WHERE root_account_id IS NOT NULL
GROUP BY report_date, settlement_month, root_account_id, provider, sale_id, am_id
ORDER BY report_date, settlement_month, root_account_id, provider, sale_id, am_id;
实时:month_revenue

统计全球账户的收入 global_account_income
量子卡收入:main_fee+virtual_card_create_fee +recharge_fee+pc_channel_rebate
加密收入:crypto_connect_income
线下收入:income_value
实体卡fee:card_creation_fee
实时:month_revenue 最终结果/Users/martinjiang/VsCodeProjects/martin-dev-log/qbit-assets/sprint-20/销售返佣字段修复/sql/table-scripts/mv_sales_commission_performance_income_recent.sql是这个
成本 和毛利的计算还是和之前一样的

我理解的就是每天初正常生成记录
去查询收入,有效收入,成本,毛利
收入回款率 ·里 
未开票 ： 目前暂不支持
已开票未回款 ：账单要10号才能生成 
            dws_metrics_sales_revenue_monthly 里的
            应收:
            INSERT INTO table_name ("product", "metric_code") VALUES ('global_account', 'month_receivable');
            INSERT INTO table_name ("product", "metric_code") VALUES ('open_api', 'month_receivable');
            INSERT INTO table_name ("product", "metric_code") VALUES ('crypto_connect', 'month_receivable');
            实收:
            INSERT INTO table_name ("product", "metric_code") VALUES ('crypto_connect', 'api_client_bill_monthly_fee_received_crypto');
            INSERT INTO table_name ("product", "metric_code") VALUES ('global_account', 'api_client_bill_monthly_api_fee_received_global_account');
            INSERT INTO table_name ("product", "metric_code") VALUES ('open_api', 'month_revenue');

其中逾期 ： 逾期指的是本月20号后 对产生账单未完全支付的

V2 预估物化视图	
V2 明细结果表	
V2 汇总结果表

调账 Update 的看板生效时效：财务修改或导入调账后，是接受 T+1 每日调度刷新，还是要求 保存后实时触发对应月份刷新？
T+1 吧我觉得遇到特殊情况我们可以人工同步脚本

全球账户实收指标编码：[remrks](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/remrks#L448) 仅列了 api_client_bill_monthly_api_fee_received_global_account，
而 c同时读取了 api_client_bill_monthly_fee_received_global_account 与 api_client_bill_monthly_api_fee_received_global_account，V2 是否统一两项合并？
按这两个拆开的吧 两个code 代表两个不同的意思


三类应收指标生产就绪度：确认 global_account 与 crypto_connect 的 month_receivable 在 dws_metrics_sales_revenue_monthly 中是否已稳定产出。
这部分应收 也是从api 账单明显拆分出来的 稳定


Global Account vs Global Payouts 拆分：确认 payment_fee 单独划入 Global Payouts 后的成本归集表与交易去重键，避免与 Global Account 重复计算。
历史 ods_bi_month_tag 手工调账切换策略：新 Finance Adjustments 上线后，历史月份是否继续兼容读取 ods_bi_month_tag（如设置切换截止月份），避免新老调账重复计入。
这个后面 global_payouts 会在dws_metrics_sales_revenue_monthly里也有拆分 暂时定义这个名字 有效收入取值
成本我们之前
全球账户线下付款手续费成本	ods.ods_payment_transaction_record 从交易记录 extra 字段读取 fee_cost
收入可以取ods.ods_payment_transaction_record fee

后续这个指标拆分完 我们要回改之前的/Users/martinjiang/VsCodeProjects/martin-dev-log/sale-repoet/sales-commission/table-scripts/mv_sales_commission_recent_estimate_v3.sql
这个脚本 这里也要对 全球账户 和全球付款进行拆分


department_id 我觉得可以不要 因为我们应该定位销售

我想要可以区分
非api实收
api 下的应收
API账单 还款




按 **P0 财务调整 → P1 总览 → P2 业务趋势 → P3 客户** 的优先级，整个 Sprint 22 看板建议拆分为 **3 个 Controller（复用 1.0 + 扩展 V2 + 新增财务调整）**，共约 **14 个接口**：

---

### 公共筛选入参（总览 / 趋势 / 客户 / 财务调整通用）
- `settlementMonth`（`yyyy-MM`，如 `2026-11`，**已去掉 `period`**）
- `departmentId`（团队/部门筛选，后端结合 `SystemUserDepartmentMapper` 动态解析可见销售集合）
- `saleId`（销售负责人筛选，服务端校验数据权限，含 `sale_id` 与 `am_id`）

---

### P0：财务调整（`SalesFinanceAdjustmentController`，`/api/admin/sale/finance-adjustment`）
> **权限**：仅 **财务、BI**；直接读写业务库 `public.qbit_finance_adjustment`

| 接口 | 用途 | 核心要点 |
|---|---|---|
| `POST /page` | 财务调整台账分页列表 + 顶部 3 张影响汇总卡 | 支持分页、按月份/团队/销售筛选；同时返回当前范围调整收入/有效收入/毛利影响合计 |
| `GET /{id}` | 单条调账详情 | 展示完整字段、操作人、版本号 |
| `POST /create` | 手工新建调账 | 客户 & 销售拆开必填、`source_ref` 必填去重、`Card` 必填 `channel(IQ/BB/BZ)`、9 项类型含 `CUSTOMER_REBATE`、去掉佣金资格与审批，提交即 `Approved` |
| `POST /update` | 实时修改（`Update`） | 回填原记录实时更新，`version + 1`；`source_ref` 唯一性校验排除自身 |
| `GET /excel/template` | 下载 Excel 导入模板（仅 `.xlsx`） | 与新建表单字段完全一致 |
| `POST /excel/preview` | 上传 Excel 预校验 | 返回总行数、通过数、错误行号与原因（含主数据不存在、重复 `source_ref`、`Card` 缺渠道） |
| `POST /excel/import` | 确认批量导入 | 校验全通过后事务性批量写入 `public.qbit_finance_adjustment`（同一 `import_batch_id`，直接 `Approved`） |

---

### P1：总览页（`SalesPerformanceV2Controller`，`/api/admin/sale/performance/v2` + 复用 1.0）
> **权限**：财务、BI、销售

| 区块 | 接口 | 数据来源与说明 |
|---|---|---|
| **我的佣金钱包** | **复用 1.0** `POST /api/admin/sale/commission/wallet` | 沿用 1.0 快照/视图的总返佣金值与上期已回款毛利；补充后端反算 `示意提成率 = 提成 ÷ 毛利` |
| **待发放佣金预测** | `POST /overview/payout-forecast` | `Projected payout` 复用 1.0 `performance / next_payout`；`Pending collection` 查 V2 汇总表按 `待回款毛利 × 10%` 计算 |
| **全产品业绩 + 收入回款率 + 管理指标** | `POST /overview/summary` | 一次查 `dws_sales_performance_summary_v2_p` 的 3 类 `revenue_type`，后端组装 **3 组 `basis`（`ALL / COLLECTED / UNCOLLECTED`）的 List** 一次返回（含未回款成本分摊、环比上月、已开票未回款、20 号后逾期、预估金融机构成本），前端切换 Tab 秒切不重调；「毛利为负客户数」由 `detail_v2_p` 聚合带出 |
| **业务量四卡** | **TPV 侧提供** | 参考 `qbit-assets` `com/qbit/admin/analysis/controller/reportform/v2` 既有接口（实体卡不返环比） |

---

### P2：业务趋势页（`/api/admin/sale/performance/v2/trends`）
> **权限**：财务、BI、销售

| 区块 | 接口 | 数据来源与说明 |
|---|---|---|
| **顶部 KPI + 趋势折线图（`gp / r / e`）** | `POST /trends/chart` | 查 `summary_v2_p`，固定返回 **2026 年起近 12 个月**；按 `scope`（公司合计 / 团队 / 销售负责人）分组，部门归属通过 `SystemUserDepartmentMapper` 动态聚合；TPV 5 项指标（`spend / crypto / payin / payout / physical`）走 TPV 侧接口 |
| **销售负责人业绩排名** | `POST /trends/owner-rank` | 查 `summary_v2_p` 当月与上月数据，按毛利倒序返回总收入、有效收入、毛利润、毛利环比、毛利率、未回款毛利 |

---

### P3：客户纬度页（`/api/admin/sale/performance/v2/customers`）
> **权限**：财务、BI、销售

| 区块 | 接口 | 数据来源与说明 |
|---|---|---|
| **客户组合分页列表 + 顶部 3 卡** | `POST /customers/page` | 查 `detail_v2_p` 当月 + 上月（算毛利环比），**默认分页 20 条/页**；支持搜索与 `全部 / 增长 / 下降 / 毛利为负 / 逾期` 筛选；`已启用产品` 批量关联客户钱包开通状态 |
| **批量毛利趋势缩略图** | `POST /customers/sparklines` | 接收当前页 `rootAccountIds` 列表（20 个），一次查 `detail_v2_p` 近 6 个月毛利返回，避免 N+1 |
| **客户 360 详情** | `POST /customers/detail` | 查 `detail_v2_p` 返回单客户本期/YTD 毛利、近 12 个月趋势、产品开通情况、产品贡献表、账单状态（未开票暂不支持 / 已开票未回款 / 逾期）；底部四张业务量卡走 TPV 侧接口 |

---

如果你觉得这个拆分粒度合适，我可以帮你把这套接口清单补进 [销售收入与佣金看板整体开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E9%94%80%E5%94%AE%E6%94%B6%E5%85%A5%E4%B8%8E%E4%BD%A3%E9%87%91%E7%9C%8B%E6%9D%BF%E6%95%B4%E4%BD%93%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md) 第六章，或者直接出 **P0 财务调整** 的详细接口入参/出参 DTO 契约。



{"ruleType": "SYSTEM_PRESET","ruleCode": "CUSTOMER_MODE_GATEWAY","accountIds": ["e9cec14d-0dd1-4956-a714-717c83ac3906"]}