# Sprint 22 销售业绩看板 V2：接口查询 SQL 与业务经营指标核对汇总（测试用）

- Created Time: 2026-12-29 11:25:00
- Updated Time: 2026-12-29 11:25:00
- 适用范围：Sprint 22 销售业绩看板 V2 全量 4 个页面（总览、业绩趋势、客户、财务调整）及 5 项业务经营指标（TPV）数仓清洗核对
- 关联代码仓库：`/Users/martinjiang/Engineering-OS/projects/qbit-assets`
- 关联清洗脚本：
  - [dws_online_sales_business_metric-cdc-sql.sql](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/sql/cdc/dws_online_sales_business_metric-cdc-sql.sql)
  - [dws_online_sales_business_metric-batch-sql.sql](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/sql/batch/dws_online_sales_business_metric-batch-sql.sql)
  - [dws_online_sales_performance_v2-refresh-cdc-sql.sql](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/sql/cdc/dws_online_sales_performance_v2-refresh-cdc-sql.sql)
  - [dws_online_sales_performance_v2-batch-sql.sql](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/sql/batch/dws_online_sales_performance_v2-batch-sql.sql)

## 摘要

本文档面向测试同学，完整汇总了 Sprint 22 后端代码层面所有查询接口实际执行的 SQL，以及 **5 项业务经营指标（TPV）的「业务原表原值 SQL」与「数仓清洗后计算 SQL」对照模板**。所有 SQL 均可直接替换时间/销售/客户参数后在 ADB PG / 业务库执行核对。

### 核心数据口径速查

| 口径项 | 规则说明 |
|---|---|
| **数据源分布** | ① **业务库 (`public`)**：`public.qbit_finance_adjustment`（财务调整台账实时读写）；<br>② **数仓 (`@DS("dw")`)**：`dws.dws_sales_performance_detail_p`、`dws.dws_sales_performance_summary_p`、`dws.dws_sales_business_metric_daily_p`、`dws.dws_sales_commission_snapshot_detail_p`、`dws.mv_sales_commission_recent_estimate`；以及 5 大 TPV 原始表（在 ADBPG `public` schema 下同步）。 |
| **应计总额口径** | `revenue_type IN ('NON_API_RECEIVED', 'API_RECEIVABLE')`（排除 `API_RECEIVED`，防止与 `API_RECEIVABLE` 重复记账）。 |
| **实收口径** | `revenue_type IN ('NON_API_RECEIVED', 'API_RECEIVED')`；未收有效收入 = `GREATEST(API_RECEIVABLE - API_RECEIVED, 0)`。 |
| **查表路由（防重复累加）** | 仅当筛选到**单个销售**（`allowedSaleIds.size() == 1`）时查汇总表 `dws.dws_sales_performance_summary_p`；**公司全量或部门多人**均查明细表 `dws.dws_sales_performance_detail_p`（`sale_id IN (...) OR am_id IN (...)`），避免同一客户因 Sale 与 AM 同属一部门被算两遍。 |
| **20 号逾期判定** | 账期到期日 `dueDate = settlementMonth + 1 month` 的 20 号；当 `CURRENT_DATE > dueDate` 且未收有效收入 `> 0` 时判定为逾期。 |
| **实体卡 `ORDERED` 规则** | `physical_card_issuance` 中 `sub_type = 'ORDERED'`（来源调账表 `PHYSICAL_CARD_SALES`）仅在总览/客户 360 的底部实体卡卡片中**单独一行展示**，**不计入趋势图曲线、也不与已发行卡总数相加**，且实体卡数量**不做环比**。 |
| **环比（MoM）公式** | `(本期 - 上期) / ABS(上期)`（保留 4 位小数）；上期为 `0` 时返回 `null`（前端展示 `--`）。 |

---

## 一、后端查询接口与 SQL 映射总览

| 页面 | 接口路径 | Mapper 方法 | 查询表 | 数据源 |
|---|---|---|---|---|
| **总览** | `POST /api/admin/sale/performance/v2/overview/wallet` | `DwsSaleCommissionMapper.selectWalletSummary` / `selectWalletCollectedItems`（及 Estimate 版） | `dws.dws_sales_commission_snapshot_detail_p` / `dws.mv_sales_commission_recent_estimate` | `dw` |
| **总览** | `POST /api/admin/sale/performance/v2/overview/payout-forecast` | 复用 1.0 `SaleCommissionRealServiceImpl.queryEstimate` | `dws.dws_sales_commission_snapshot_detail_p` / `dws.mv_sales_commission_recent_estimate` | `dw` |
| **总览** | `POST /api/admin/sale/performance/v2/overview/summary` | `selectOverviewRawFromSummary` / `selectOverviewRawFromDetail` + `countNegativeGpCustomers` | `dws.dws_sales_performance_summary_p` / `dws.dws_sales_performance_detail_p` | `dw` |
| **总览** | `POST /api/admin/sale/performance/v2/overview/business-metrics` | `selectCustomerBusinessMetricsRaw`（不传 `rootAccountId`） | `dws.dws_sales_business_metric_daily_p` | `dw` |
| **业绩趋势** | `POST /api/admin/sale/performance/v2/trends/chart` | 财务：`selectMonthlyRawFromSummary` / `selectMonthlyRawFromDetail` / `selectOwnerMonthlyRawFromSummary`<br>TPV：`selectBusinessMetricMonthlyRaw` / `selectOwnerBusinessMetricMonthlyRaw` | `dws.dws_sales_performance_*` + `dws.dws_sales_business_metric_daily_p` | `dw` |
| **业绩趋势** | `POST /api/admin/sale/performance/v2/trends/owner-rank` & `/owner-rank/export` | `selectOwnerRawFromSummary` | `dws.dws_sales_performance_summary_p` | `dw` |
| **客户** | `POST /api/admin/sale/performance/v2/customers/page` & `/export` | `selectCustomerPortfolioRaw` + `selectCustomerSparklineRaw` | `dws.dws_sales_performance_detail_p` | `dw` |
| **客户** | `POST /api/admin/sale/performance/v2/customers/detail` | `selectCustomerDetailRaw` + `selectCustomerBusinessMetricsRaw`（传 `rootAccountId`） | `dws.dws_sales_performance_detail_p` + `dws.dws_sales_business_metric_daily_p` | `dw` |
| **财务调整** | `POST /api/admin/sale/finance-adjustment/page` | `selectAdjustmentPage` + `selectAdjustmentImpact` | `public.qbit_finance_adjustment` | 业务库 |
| **财务调整** | `POST /api/admin/sale/finance-adjustment/export` | `selectAdjustmentList` | `public.qbit_finance_adjustment` | 业务库 |
| **财务调整** | 新建 / 修改 / 批量导入防重校验 | `selectExistingSourceRefs` | `public.qbit_finance_adjustment` | 业务库 |

---

## 二、代码层面查询接口 SQL 汇总

> 下文 SQL 中的参数占位符（如 `'2026-11-01'`、`'sale-uuid-1'`）均已写成 PostgreSQL 可直接替换执行的写法；若测试公司全量视角，去掉 `AND (sale_id IN (...) OR am_id IN (...))` 条件即可。

### 2.1 总览页（Overview）

#### 1) 返佣钱包 `POST /overview/wallet`（复用 1.0，查询上月已发薪）
> 注意：前端筛选 `settlementMonth = '2026-11'` 时，SQL 内 `walletMonthExpression` 自动减 1 个月查 `'2026-10-01'`；若该月存在快照则查快照明细表，否则查实时预估物化视图 `dws.mv_sales_commission_recent_estimate`。

```sql
-- ① 查快照汇总（已出快照月份）
SELECT
    TO_CHAR(settlement_month, 'YYYY-MM') AS settlement_month,
    COALESCE(SUM(effective_revenue), 0)  AS total_effective_revenue,
    COALESCE(SUM(cogs), 0)               AS total_cogs,
    COALESCE(SUM(gp), 0)                 AS total_gp,
    COALESCE(SUM(commission_amount), 0)  AS total_commission
FROM dws.dws_sales_commission_snapshot_detail_p
WHERE delete_time IS NULL
  AND settlement_month = (DATE '2026-11-01' - INTERVAL '1 month')::date
  AND commission_stage = 'current_payout'
  AND (sale_id IN ('sale-uuid-1') OR am_id IN ('sale-uuid-1'))
GROUP BY settlement_month;

-- ② 查快照来源拆分明细（source_type）
SELECT
    source_type,
    COALESCE(SUM(effective_revenue), 0) AS effective_revenue,
    COALESCE(SUM(gp), 0)                AS gp,
    COALESCE(SUM(commission_amount), 0) AS commission_amount
FROM dws.dws_sales_commission_snapshot_detail_p
WHERE delete_time IS NULL
  AND settlement_month = (DATE '2026-11-01' - INTERVAL '1 month')::date
  AND commission_stage = 'current_payout'
  AND (sale_id IN ('sale-uuid-1') OR am_id IN ('sale-uuid-1'))
GROUP BY source_type
ORDER BY source_type;

-- ③ 未出快照月份（兜底查实时预估视图）
SELECT
    TO_CHAR(settlement_month, 'YYYY-MM')   AS settlement_month,
    COALESCE(SUM(effective_revenue), 0)    AS total_effective_revenue,
    COALESCE(SUM(cogs), 0)                 AS total_cogs,
    COALESCE(SUM(gp), 0)                   AS total_gp,
    COALESCE(SUM(estimated_commission), 0) AS total_commission
FROM dws.mv_sales_commission_recent_estimate
WHERE settlement_month = (DATE '2026-11-01' - INTERVAL '1 month')::date
  AND commission_stage = 'current_payout'
  AND (sale_id IN ('sale-uuid-1') OR am_id IN ('sale-uuid-1'))
GROUP BY settlement_month;
```

#### 2) 业绩核心摘要 `POST /overview/summary`

**A. 单人视角（`selectOverviewRawFromSummary`）**：
```sql
SELECT
    s.product,
    s.revenue_type,
    COALESCE(SUM(s.total_gross_revenue), 0)     AS total_gross_revenue,
    COALESCE(SUM(s.total_rebate), 0)            AS total_rebate,
    COALESCE(SUM(s.total_effective_revenue), 0) AS total_effective_revenue,
    COALESCE(SUM(s.total_cogs), 0)              AS total_cogs,
    COALESCE(SUM(s.total_estimated_fi_cost), 0) AS total_estimated_fi_cost,
    COALESCE(SUM(s.total_physical_card_gp), 0)  AS total_physical_card_gp,
    COALESCE(SUM(s.total_gp), 0)                AS total_gp,
    MAX(s.last_refresh_date)                    AS last_refresh_date
FROM dws.dws_sales_performance_summary_p s
WHERE s.delete_time IS NULL
  AND s.settlement_month = DATE '2026-11-01'
  AND s.sale_id IN ('sale-uuid-1')
GROUP BY s.product, s.revenue_type;
```

**B. 公司全量 / 部门多人视角（`selectOverviewRawFromDetail`）**：
```sql
SELECT
    d.product,
    d.revenue_type,
    COALESCE(SUM(d.gross_revenue), 0)     AS total_gross_revenue,
    COALESCE(SUM(d.rebate_amount), 0)     AS total_rebate,
    COALESCE(SUM(d.effective_revenue), 0) AS total_effective_revenue,
    COALESCE(SUM(d.cogs), 0)              AS total_cogs,
    COALESCE(SUM(d.estimated_fi_cost), 0) AS total_estimated_fi_cost,
    COALESCE(SUM(d.physical_card_gp), 0)  AS total_physical_card_gp,
    COALESCE(SUM(d.gp), 0)                AS total_gp,
    MAX(d.last_refresh_date)              AS last_refresh_date
FROM dws.dws_sales_performance_detail_p d
WHERE d.delete_time IS NULL
  AND d.settlement_month = DATE '2026-11-01'
  -- 公司全量时不加下方权限条件；部门多人时传该部门全部销售 ID
  AND (d.sale_id IN ('sale-uuid-1', 'sale-uuid-2') OR d.am_id IN ('sale-uuid-1', 'sale-uuid-2'))
GROUP BY d.product, d.revenue_type;
```

**C. 负毛利客户数（`countNegativeGpCustomers`）**：
```sql
SELECT COUNT(1) AS negative_gp_customer_count
FROM (
    SELECT d.root_account_id
    FROM dws.dws_sales_performance_detail_p d
    WHERE d.delete_time IS NULL
      AND d.settlement_month = DATE '2026-11-01'
      AND d.revenue_type IN ('NON_API_RECEIVED', 'API_RECEIVABLE')
      -- 权限过滤（按需）
      -- AND (d.sale_id IN (...) OR d.am_id IN (...))
    GROUP BY d.root_account_id
    HAVING COALESCE(SUM(d.gp), 0) < 0
) neg_accounts;
```

> **服务端四大视图组装公式（核对 `/overview/summary` 返回值用）**：
> - `accrualTotal`（应计总额）= `NON_API_RECEIVED + API_RECEIVABLE`
> - `collected`（已回款/实收）= `NON_API_RECEIVED + API_RECEIVED`
> - `apiReceivable`（API 应收）= `API_RECEIVABLE`
> - `uncollected`（未回款）= `API_RECEIVABLE - API_RECEIVED`（其中 `uncollected.effectiveRevenue = GREATEST(apiRecEff - apiPaidEff, 0)`，COGS/GP 按未收比例 `(1 - apiPaidRatio)` 估算）
> - 本月与上月各查一次上述 SQL，计算顶部 KPI 的环比 `momRate`。

#### 3) 总览底部 4 张业务量卡 `POST /overview/business-metrics`
```sql
-- 对应 Mapper：selectCustomerBusinessMetricsRaw（总览页不传 root_account_id）
SELECT
    date_trunc('month', m.report_date)::date AS settlement_month,
    m.metric_code,
    m.sub_type,
    COALESCE(SUM(m.metric_amount), 0)        AS total_amount,
    COALESCE(SUM(m.metric_fee), 0)           AS total_fee,
    COALESCE(SUM(m.metric_count), 0)         AS total_count
FROM dws.dws_sales_business_metric_daily_p m
WHERE m.delete_time IS NULL
  AND m.report_date >= DATE '2026-10-01'   -- 上月 1 号（用于算环比）
  AND m.report_date <  DATE '2026-12-01'   -- 当月 + 1 月（左闭右开）
  -- 权限过滤（按需）
  -- AND (m.sale_id IN ('sale-uuid-1') OR m.am_id IN ('sale-uuid-1'))
GROUP BY date_trunc('month', m.report_date)::date, m.metric_code, m.sub_type
ORDER BY settlement_month ASC, m.metric_code ASC, m.sub_type ASC;
```

---

### 2.2 业绩趋势页（Trends）

#### 1) 8 大指标月度趋势图 `POST /trends/chart`

**A. 财务三指标（毛利 / 总收入 / 有效收入）——单线模式（公司 / 团队 / 单人）**：
```sql
-- 单人视角：selectMonthlyRawFromSummary
SELECT
    s.settlement_month,
    s.revenue_type,
    COALESCE(SUM(s.total_gross_revenue), 0)     AS total_gross_revenue,
    COALESCE(SUM(s.total_effective_revenue), 0) AS total_effective_revenue,
    COALESCE(SUM(s.total_cogs), 0)              AS total_cogs,
    COALESCE(SUM(s.total_gp), 0)                AS total_gp
FROM dws.dws_sales_performance_summary_p s
WHERE s.delete_time IS NULL
  AND s.settlement_month >= DATE '2026-01-01'
  AND s.settlement_month <= DATE '2026-11-01'
  AND s.sale_id IN ('sale-uuid-1')
GROUP BY s.settlement_month, s.revenue_type
ORDER BY s.settlement_month ASC;

-- 公司全量 / 部门多人视角：selectMonthlyRawFromDetail
SELECT
    d.settlement_month,
    d.revenue_type,
    COALESCE(SUM(d.gross_revenue), 0)     AS total_gross_revenue,
    COALESCE(SUM(d.effective_revenue), 0) AS total_effective_revenue,
    COALESCE(SUM(d.cogs), 0)              AS total_cogs,
    COALESCE(SUM(d.gp), 0)                AS total_gp
FROM dws.dws_sales_performance_detail_p d
WHERE d.delete_time IS NULL
  AND d.settlement_month >= DATE '2026-01-01'
  AND d.settlement_month <= DATE '2026-11-01'
  -- AND (d.sale_id IN (...) OR d.am_id IN (...))
GROUP BY d.settlement_month, d.revenue_type
ORDER BY d.settlement_month ASC;
```

**B. 财务三指标——多线对比模式（`compareScope = owner / team`，`selectOwnerMonthlyRawFromSummary`）**：
```sql
SELECT
    s.sale_id,
    s.settlement_month,
    s.revenue_type,
    COALESCE(SUM(s.total_gross_revenue), 0)     AS total_gross_revenue,
    COALESCE(SUM(s.total_effective_revenue), 0) AS total_effective_revenue,
    COALESCE(SUM(s.total_cogs), 0)              AS total_cogs,
    COALESCE(SUM(s.total_physical_card_gp), 0)  AS total_physical_card_gp,
    COALESCE(SUM(s.total_gp), 0)                AS total_gp
FROM dws.dws_sales_performance_summary_p s
WHERE s.delete_time IS NULL
  AND s.settlement_month >= DATE '2026-01-01'
  AND s.settlement_month <= DATE '2026-11-01'
  AND s.revenue_type IN ('NON_API_RECEIVED', 'API_RECEIVABLE')
  -- AND s.sale_id IN (...)
GROUP BY s.sale_id, s.settlement_month, s.revenue_type
ORDER BY s.sale_id ASC, s.settlement_month ASC;
```

**C. TPV 五指标（卡消费净额 / 加密兑换额 / 账户入金 / 账户出金 / 实体卡发行量）——单线模式（`selectBusinessMetricMonthlyRaw`）**：
```sql
SELECT
    date_trunc('month', m.report_date)::date AS settlement_month,
    m.metric_code,
    COALESCE(SUM(m.metric_amount), 0)        AS total_amount,
    COALESCE(SUM(m.metric_count), 0)         AS total_count
FROM dws.dws_sales_business_metric_daily_p m
WHERE m.delete_time IS NULL
  AND m.report_date >= DATE '2026-01-01'
  AND m.report_date <  DATE '2026-12-01'  -- endMonthDate + 1 month
  AND NOT (m.metric_code = 'physical_card_issuance' AND m.sub_type = 'ORDERED')
  -- AND (m.sale_id IN (...) OR m.am_id IN (...))
GROUP BY date_trunc('month', m.report_date)::date, m.metric_code
ORDER BY settlement_month ASC;
```
> 趋势取值规则：`physical_card_issuance` 取 `total_count`，其余 4 项取 `total_amount`。

**D. TPV 五指标——销售负责人多线对比模式（`selectOwnerBusinessMetricMonthlyRaw`）**：
```sql
SELECT
    u.owner_id AS sale_id,
    u.settlement_month,
    u.metric_code,
    COALESCE(SUM(u.metric_amount), 0) AS total_amount,
    COALESCE(SUM(u.metric_count), 0)  AS total_count
FROM (
    SELECT
        m.sale_id AS owner_id,
        date_trunc('month', m.report_date)::date AS settlement_month,
        m.metric_code, m.metric_amount, m.metric_count
    FROM dws.dws_sales_business_metric_daily_p m
    WHERE m.delete_time IS NULL
      AND m.sale_id IS NOT NULL
      AND m.report_date >= DATE '2026-01-01'
      AND m.report_date <  DATE '2026-12-01'
      AND NOT (m.metric_code = 'physical_card_issuance' AND m.sub_type = 'ORDERED')
    UNION ALL
    SELECT
        m.am_id AS owner_id,
        date_trunc('month', m.report_date)::date AS settlement_month,
        m.metric_code, m.metric_amount, m.metric_count
    FROM dws.dws_sales_business_metric_daily_p m
    WHERE m.delete_time IS NULL
      AND m.am_id IS NOT NULL
      AND (m.sale_id IS NULL OR m.am_id <> m.sale_id)
      AND m.report_date >= DATE '2026-01-01'
      AND m.report_date <  DATE '2026-12-01'
      AND NOT (m.metric_code = 'physical_card_issuance' AND m.sub_type = 'ORDERED')
) u
-- WHERE u.owner_id IN (...)
GROUP BY u.owner_id, u.settlement_month, u.metric_code
ORDER BY u.owner_id ASC, u.settlement_month ASC;
```

#### 2) 销售负责人业绩排名 & 导出 `POST /trends/owner-rank` & `/owner-rank/export`
```sql
-- 对应 Mapper：selectOwnerRawFromSummary（一次拉取当月与上月算环比）
SELECT
    s.sale_id,
    s.settlement_month,
    s.revenue_type,
    COALESCE(SUM(s.total_gross_revenue), 0)     AS total_gross_revenue,
    COALESCE(SUM(s.total_effective_revenue), 0) AS total_effective_revenue,
    COALESCE(SUM(s.total_cogs), 0)              AS total_cogs,
    COALESCE(SUM(s.total_physical_card_gp), 0)  AS total_physical_card_gp,
    COALESCE(SUM(s.total_gp), 0)                AS total_gp
FROM dws.dws_sales_performance_summary_p s
WHERE s.delete_time IS NULL
  AND s.settlement_month IN (DATE '2026-11-01', DATE '2026-10-01')
  -- AND s.sale_id IN (...)
GROUP BY s.sale_id, s.settlement_month, s.revenue_type;
```

---

### 2.3 客户页（Customers）

#### 1) 客户组合分页 & 导出 `POST /customers/page` & `/customers/export`

**A. 客户当月 + 上月业绩聚合（`selectCustomerPortfolioRaw`）**：
```sql
SELECT
    d.root_account_id,
    MAX(d.sale_id)                        AS sale_id,
    MAX(d.am_id)                          AS am_id,
    d.settlement_month,
    d.product,
    d.revenue_type,
    COALESCE(SUM(d.gross_revenue), 0)     AS total_gross_revenue,
    COALESCE(SUM(d.rebate_amount), 0)     AS total_rebate,
    COALESCE(SUM(d.effective_revenue), 0) AS total_effective_revenue,
    COALESCE(SUM(d.cogs), 0)              AS total_cogs,
    COALESCE(SUM(d.physical_card_gp), 0)  AS total_physical_card_gp,
    COALESCE(SUM(d.gp), 0)                AS total_gp
FROM dws.dws_sales_performance_detail_p d
WHERE d.delete_time IS NULL
  AND d.settlement_month IN (DATE '2026-11-01', DATE '2026-10-01')
  -- AND (d.sale_id IN (...) OR d.am_id IN (...))
GROUP BY d.root_account_id, d.settlement_month, d.product, d.revenue_type;
```

**B. 当前页客户近 6 个月毛利缩略图（`selectCustomerSparklineRaw`，内嵌在 `/customers/page` 响应中）**：
```sql
SELECT
    d.root_account_id,
    d.settlement_month,
    COALESCE(SUM(d.effective_revenue), 0) AS effective_revenue,
    COALESCE(SUM(d.gp), 0)                AS gp
FROM dws.dws_sales_performance_detail_p d
WHERE d.delete_time IS NULL
  AND d.settlement_month >= DATE '2026-06-01'  -- 2026-01 起近 6 个月
  AND d.settlement_month <= DATE '2026-11-01'
  AND d.revenue_type IN ('NON_API_RECEIVED', 'API_RECEIVABLE')
  AND d.root_account_id IN ('account-uuid-1', 'account-uuid-2')
  -- AND (d.sale_id IN (...) OR d.am_id IN (...))
GROUP BY d.root_account_id, d.settlement_month
ORDER BY d.root_account_id ASC, d.settlement_month ASC;
```

#### 2) 客户 360 详情 `POST /customers/detail`

**A. 单客户近 12 个月财务业绩 + YTD + 产品贡献 + 回款（`selectCustomerDetailRaw`）**：
```sql
SELECT
    d.root_account_id,
    MAX(d.sale_id)                        AS sale_id,
    MAX(d.am_id)                          AS am_id,
    d.settlement_month,
    d.product,
    d.revenue_type,
    COALESCE(SUM(d.gross_revenue), 0)     AS total_gross_revenue,
    COALESCE(SUM(d.rebate_amount), 0)     AS total_rebate,
    COALESCE(SUM(d.effective_revenue), 0) AS total_effective_revenue,
    COALESCE(SUM(d.cogs), 0)              AS total_cogs,
    COALESCE(SUM(d.physical_card_gp), 0)  AS total_physical_card_gp,
    COALESCE(SUM(d.gp), 0)                AS total_gp
FROM dws.dws_sales_performance_detail_p d
WHERE d.delete_time IS NULL
  AND d.root_account_id = 'account-uuid-1'
  AND d.settlement_month >= DATE '2026-01-01'
  AND d.settlement_month <= DATE '2026-11-01'
  -- AND (d.sale_id IN (...) OR d.am_id IN (...))
GROUP BY d.root_account_id, d.settlement_month, d.product, d.revenue_type
ORDER BY d.settlement_month ASC;
```

**B. 单客户底部 4 张业务量卡（`selectCustomerBusinessMetricsRaw`，传 `rootAccountId`）**：
```sql
SELECT
    date_trunc('month', m.report_date)::date AS settlement_month,
    m.metric_code,
    m.sub_type,
    COALESCE(SUM(m.metric_amount), 0)        AS total_amount,
    COALESCE(SUM(m.metric_fee), 0)           AS total_fee,
    COALESCE(SUM(m.metric_count), 0)         AS total_count
FROM dws.dws_sales_business_metric_daily_p m
WHERE m.delete_time IS NULL
  AND m.report_date >= DATE '2026-10-01'   -- 上月 1 号
  AND m.report_date <  DATE '2026-12-01'   -- 当月 + 1 月
  AND m.root_account_id = 'account-uuid-1'
  -- AND (m.sale_id IN (...) OR m.am_id IN (...))
GROUP BY date_trunc('month', m.report_date)::date, m.metric_code, m.sub_type
ORDER BY settlement_month ASC, m.metric_code ASC, m.sub_type ASC;
```

---

### 2.4 财务调整页（Finance Adjustment，业务库 `public.qbit_finance_adjustment`）

#### 1) 分页台账 & 导出 `POST /finance-adjustment/page` & `/export`
```sql
-- 对应 Mapper：selectAdjustmentPage / selectAdjustmentList
SELECT
    t.id, t.adjustment_code, t.root_account_id, t.sale_id, t.am_id,
    t.product, t.channel, t.business_date, t.settlement_month, t.adjustment_type,
    t.revenue_delta, t.rebate_delta,
    (t.revenue_delta - t.rebate_delta)                AS effective_revenue_delta,
    t.cogs_delta,
    (t.revenue_delta - t.rebate_delta - t.cogs_delta) AS gp_delta,
    t.collection_status, t.source_ref, t.status, t.reason, t.remarks,
    t.import_source, t.import_batch_id, t.created_by, t.updated_by,
    t.version, t.create_time, t.update_time
FROM public.qbit_finance_adjustment t
WHERE t.delete_time IS NULL
  AND t.status = 'Approved'
  -- 以下均为可选动态筛选条件：
  -- AND t.settlement_month = DATE '2026-11-01'
  -- AND t.root_account_id  = 'account-uuid-1'
  -- AND t.product          = 'qbit_card'
  -- AND t.channel          = 'IQ'
  -- AND t.adjustment_type  = 'PHYSICAL_CARD_SALES'
  -- AND (t.sale_id = 'sale-uuid-1' OR t.am_id = 'sale-uuid-1')
  -- AND (t.sale_id IN (...) OR t.am_id IN (...))
  -- AND (t.adjustment_code ILIKE '%kw%' OR t.source_ref ILIKE '%kw%' OR t.root_account_id ILIKE '%kw%' OR t.reason ILIKE '%kw%')
ORDER BY t.business_date DESC, t.id DESC;
```

#### 2) 顶部 3 张影响汇总卡（内嵌在 `/finance-adjustment/page` 中，`selectAdjustmentImpact`）
```sql
SELECT
    COUNT(1)                                                           AS total_count,
    COALESCE(SUM(t.revenue_delta), 0)                                  AS total_revenue_delta,
    COALESCE(SUM(t.rebate_delta), 0)                                   AS total_rebate_delta,
    COALESCE(SUM(t.revenue_delta - t.rebate_delta), 0)                 AS total_effective_revenue_delta,
    COALESCE(SUM(t.cogs_delta), 0)                                     AS total_cogs_delta,
    COALESCE(SUM(t.revenue_delta - t.rebate_delta - t.cogs_delta), 0)  AS total_gp_delta
FROM public.qbit_finance_adjustment t
WHERE t.delete_time IS NULL
  AND t.status = 'Approved'
  -- 与上方分页查询复用完全一致的筛选条件
;
```

#### 3) 来源编号唯一性校验（`selectExistingSourceRefs`）
```sql
SELECT DISTINCT t.source_ref
FROM public.qbit_finance_adjustment t
WHERE t.delete_time IS NULL
  AND t.source_ref IN ('REF-202611-001', 'REF-202611-002')
  -- 修改场景时排除自身：AND t.id <> 10001
;
```

---

## 三、5 大业务经营指标（TPV）：原值 SQL vs 清洗后核对 SQL

> **核对时间窗口约定**：以下全部示例均以 **`[2026-12-01 00:00:00, 2026-12-25 00:00:00)`（左闭右开）** 为例，测试时只需统一替换起止日期即可在 ADBPG 直接执行对比。

### 3.1 量子卡净消费额（`card_net_spend` / `NET_SPEND`）

- **业务规则**：
  - 原表：`public."qbit_card_transaction"`；
  - 有效状态：`status IN ('Closed', 'Pending') AND "deleteTime" IS NULL`；
  - 净消费公式：`Consumption` 取 `+"originalAmount"`，`Credit / Refund / Reversal` 取 `-"originalAmount"`；
  - **清洗状态流转处理**：每日定时任务会自动抓取昨天 `"updateTime"` 变更的历史交易原 `"createTime"::date` 重算，对已变为 `Failed` 或软删的交易按原维度输出 `0` 值行 `upsert` 原地清零，确保清洗表始终与原表最新状态完全一致。

```sql
-- 【原值 SQL】直接查业务原表 public."qbit_card_transaction"
SELECT
    COUNT(*) AS raw_count,
    COALESCE(SUM(
        CASE
            WHEN tr."businessType" = 'Consumption' THEN COALESCE(tr."originalAmount", 0)
            WHEN tr."businessType" IN ('Credit', 'Refund', 'Reversal') THEN -COALESCE(tr."originalAmount", 0)
            ELSE 0
        END
    ), 0)::numeric(20, 4) AS raw_net_spend
FROM public."qbit_card_transaction" tr
WHERE tr."deleteTime" IS NULL
  AND tr.status IN ('Closed', 'Pending')
  AND tr."businessType" IN ('Consumption', 'Credit', 'Refund', 'Reversal')
  AND tr."accountId" IS NOT NULL
  AND tr."createTime" >= TIMESTAMP '2026-12-01 00:00:00'
  AND tr."createTime" <  TIMESTAMP '2026-12-25 00:00:00';

-- 【清洗后 SQL】查数仓结果表 dws.dws_sales_business_metric_daily_p
SELECT
    COALESCE(SUM(metric_count), 0)  AS dws_count,
    COALESCE(SUM(metric_amount), 0) AS dws_net_spend
FROM dws.dws_sales_business_metric_daily_p
WHERE delete_time IS NULL
  AND metric_code = 'card_net_spend'
  AND sub_type    = 'NET_SPEND'
  AND report_date >= DATE '2026-12-01'
  AND report_date <  DATE '2026-12-25';
```

---

### 3.2 加密货币兑换额（`crypto_exchange_volume` / `OnRamp` & `OffRamp`）

- **业务规则**：
  - 原表：`public.crypto_assets_trades` INNER JOIN `public.crypto_assets_transfers`（`fer.id = trade.id`）；
  - 过滤：`scene = 'NORMAL' AND quote_currency = 'USD' AND side IN ('sell', 'buy')` 且双表均未软删；
  - 金额：`fer.origin_amount * fer.usd_rate`；
  - 子类型：`side = 'sell'` → `OffRamp`，`side = 'buy'` → `OnRamp`。

```sql
-- 【原值 SQL】直接查业务原表
SELECT
    CASE
        WHEN trade.side = 'sell' THEN 'OffRamp'
        WHEN trade.side = 'buy'  THEN 'OnRamp'
    END AS sub_type,
    COUNT(*) AS raw_count,
    COALESCE(SUM(COALESCE(fer.origin_amount, 0) * COALESCE(fer.usd_rate, 0)), 0)::numeric(20, 4) AS raw_volume
FROM public.crypto_assets_trades trade
INNER JOIN public.crypto_assets_transfers fer
    ON fer.id = trade.id
   AND fer.delete_time IS NULL
WHERE trade.delete_time IS NULL
  AND trade.scene = 'NORMAL'
  AND trade.quote_currency = 'USD'
  AND trade.side IN ('sell', 'buy')
  AND trade.account_id IS NOT NULL
  AND trade.create_time >= TIMESTAMP '2026-12-01 00:00:00'
  AND trade.create_time <  TIMESTAMP '2026-12-25 00:00:00'
GROUP BY 1
ORDER BY 1;

-- 【清洗后 SQL】查数仓结果表
SELECT
    sub_type,
    COALESCE(SUM(metric_count), 0)  AS dws_count,
    COALESCE(SUM(metric_amount), 0) AS dws_volume
FROM dws.dws_sales_business_metric_daily_p
WHERE delete_time IS NULL
  AND metric_code = 'crypto_exchange_volume'
  AND report_date >= DATE '2026-12-01'
  AND report_date <  DATE '2026-12-25'
GROUP BY sub_type
ORDER BY sub_type;
```

---

### 3.3 全球账户入金（`account_payin` / `PAYIN`）

- **业务规则**：
  - 原表：`public."transfer"`；
  - 过滤：`status = 'Closed' AND "deleteTime" IS NULL AND "businessCode" IN ('10003', '10007')`；
  - 金额：`"usdAmount"`，手续费：`fee`。

```sql
-- 【原值 SQL】直接查业务原表 public."transfer"
SELECT
    COUNT(*) AS raw_count,
    COALESCE(SUM(tr."usdAmount"), 0)::numeric(20, 4) AS raw_payin_amount,
    COALESCE(SUM(tr.fee), 0)::numeric(20, 4)         AS raw_payin_fee
FROM public."transfer" tr
WHERE tr."deleteTime" IS NULL
  AND tr.status = 'Closed'
  AND tr."businessCode" IN ('10003', '10007')
  AND tr."accountId" IS NOT NULL
  AND tr."createTime" >= TIMESTAMP '2026-12-01 00:00:00'
  AND tr."createTime" <  TIMESTAMP '2026-12-25 00:00:00';

-- 【清洗后 SQL】查数仓结果表
SELECT
    COALESCE(SUM(metric_count), 0)  AS dws_count,
    COALESCE(SUM(metric_amount), 0) AS dws_payin_amount,
    COALESCE(SUM(metric_fee), 0)    AS dws_payin_fee
FROM dws.dws_sales_business_metric_daily_p
WHERE delete_time IS NULL
  AND metric_code = 'account_payin'
  AND sub_type    = 'PAYIN'
  AND report_date >= DATE '2026-12-01'
  AND report_date <  DATE '2026-12-25';
```

---

### 3.4 全球账户出金（`account_payout` / `FIAT_PAYMENT` & `CRYPTO_WIRE`）

- **业务规则**：由两部分合并构成：
  1. **法币出金 (`FIAT_PAYMENT`)**：`public."transfer"`，`status = 'Closed' AND "deleteTime" IS NULL AND "businessTypeDetail" = 'Payment'`，取 `"usdAmount"` 与 `fee`；
  2. **加密电汇出金 (`CRYPTO_WIRE`)**：`public.crypto_assets_transfers`，`status = 'Closed' AND delete_time IS NULL AND action = 'out' AND recipient_type = 'wire'`，币种恒为 USD，取 `origin_amount` 与 `fee`。

```sql
-- 【原值 SQL】法币出金 + 加密电汇出金分项核对
SELECT
    'FIAT_PAYMENT' AS sub_type,
    COUNT(*) AS raw_count,
    COALESCE(SUM(tr."usdAmount"), 0)::numeric(20, 4) AS raw_payout_amount,
    COALESCE(SUM(tr.fee), 0)::numeric(20, 4)         AS raw_payout_fee
FROM public."transfer" tr
WHERE tr."deleteTime" IS NULL
  AND tr.status = 'Closed'
  AND tr."businessTypeDetail" = 'Payment'
  AND tr."accountId" IS NOT NULL
  AND tr."createTime" >= TIMESTAMP '2026-12-01 00:00:00'
  AND tr."createTime" <  TIMESTAMP '2026-12-25 00:00:00'

UNION ALL

SELECT
    'CRYPTO_WIRE' AS sub_type,
    COUNT(*) AS raw_count,
    COALESCE(SUM(tr.origin_amount), 0)::numeric(20, 4) AS raw_payout_amount,
    COALESCE(SUM(tr.fee), 0)::numeric(20, 4)           AS raw_payout_fee
FROM public.crypto_assets_transfers tr
WHERE tr.delete_time IS NULL
  AND tr.status = 'Closed'
  AND tr.action = 'out'
  AND tr.recipient_type = 'wire'
  AND tr.account_id IS NOT NULL
  AND tr.create_time >= TIMESTAMP '2026-12-01 00:00:00'
  AND tr.create_time <  TIMESTAMP '2026-12-25 00:00:00';

-- 【清洗后 SQL】查数仓结果表
SELECT
    sub_type,
    COALESCE(SUM(metric_count), 0)  AS dws_count,
    COALESCE(SUM(metric_amount), 0) AS dws_payout_amount,
    COALESCE(SUM(metric_fee), 0)    AS dws_payout_fee
FROM dws.dws_sales_business_metric_daily_p
WHERE delete_time IS NULL
  AND metric_code = 'account_payout'
  AND report_date >= DATE '2026-12-01'
  AND report_date <  DATE '2026-12-25'
GROUP BY sub_type
ORDER BY sub_type;
```

---

### 3.5 实体卡发行量 + 已订购（`physical_card_issuance` / `cardStyle` & `ORDERED`）

- **业务规则**：
  1. **已发行实体卡**：来源 `public."qbitPhysicalCard"`，按 `"cardStyle"`（空值归为 `'Unknown'`）计数；
  2. **已订购（`ORDERED`，单独统计）**：来源 `ods.ods_qbit_finance_adjustment`，取 `status = 'Approved' AND adjustment_type = 'PHYSICAL_CARD_SALES' AND delete_time IS NULL`，按 `business_date` 落入区间计数（暂按记录条数 `COUNT(*)` 统计）。

```sql
-- 【原值 SQL】已发行（按 cardStyle）+ 已订购（ORDERED）
SELECT
    COALESCE(NULLIF(TRIM(qpc."cardStyle"), ''), 'Unknown') AS sub_type,
    COUNT(*) AS raw_count
FROM public."qbitPhysicalCard" qpc
WHERE qpc."deleteTime" IS NULL
  AND qpc."accountId" IS NOT NULL
  AND qpc."createTime" >= TIMESTAMP '2026-12-01 00:00:00'
  AND qpc."createTime" <  TIMESTAMP '2026-12-25 00:00:00'
GROUP BY 1

UNION ALL

SELECT
    'ORDERED' AS sub_type,
    COUNT(*)  AS raw_count
FROM ods.ods_qbit_finance_adjustment a
WHERE a.delete_time IS NULL
  AND a.status = 'Approved'
  AND a.adjustment_type = 'PHYSICAL_CARD_SALES'
  AND a.root_account_id IS NOT NULL
  AND a.business_date >= DATE '2026-12-01'
  AND a.business_date <  DATE '2026-12-25';

-- 【清洗后 SQL】查数仓结果表
SELECT
    sub_type,
    COALESCE(SUM(metric_count), 0) AS dws_count
FROM dws.dws_sales_business_metric_daily_p
WHERE delete_time IS NULL
  AND metric_code = 'physical_card_issuance'
  AND report_date >= DATE '2026-12-01'
  AND report_date <  DATE '2026-12-25'
GROUP BY sub_type
ORDER BY sub_type;
```

---

### 3.6 一键总账对账 SQL（5 大指标原值 vs 清洗后差额检查）

> 在 ADB PG 中直接执行本条 SQL，检查最后一列 `amount_diff`、`fee_diff`、`count_diff` 是否全部为 `0`：

```sql
WITH params AS (
    SELECT
        TIMESTAMP '2026-12-01 00:00:00' AS start_ts,
        TIMESTAMP '2026-12-25 00:00:00' AS end_ts,
        DATE '2026-12-01' AS start_date,
        DATE '2026-12-25' AS end_date
),
raw_summary AS (
    -- 1. 量子卡净消费
    SELECT 'card_net_spend' AS metric_code, 'NET_SPEND' AS sub_type,
           COALESCE(SUM(CASE WHEN tr."businessType" = 'Consumption' THEN COALESCE(tr."originalAmount", 0)
                             WHEN tr."businessType" IN ('Credit', 'Refund', 'Reversal') THEN -COALESCE(tr."originalAmount", 0)
                             ELSE 0 END), 0)::numeric(20,4) AS raw_amount,
           0::numeric(20,4) AS raw_fee,
           COUNT(*)::bigint AS raw_count
    FROM public."qbit_card_transaction" tr, params p
    WHERE tr."deleteTime" IS NULL AND tr.status IN ('Closed', 'Pending')
      AND tr."businessType" IN ('Consumption', 'Credit', 'Refund', 'Reversal')
      AND tr."accountId" IS NOT NULL
      AND tr."createTime" >= p.start_ts AND tr."createTime" < p.end_ts

    UNION ALL
    -- 2. 加密货币兑换
    SELECT 'crypto_exchange_volume',
           CASE WHEN trade.side = 'sell' THEN 'OffRamp' ELSE 'OnRamp' END,
           COALESCE(SUM(COALESCE(fer.origin_amount, 0) * COALESCE(fer.usd_rate, 0)), 0)::numeric(20,4),
           0::numeric(20,4),
           COUNT(*)::bigint
    FROM public.crypto_assets_trades trade
    INNER JOIN public.crypto_assets_transfers fer ON fer.id = trade.id AND fer.delete_time IS NULL
    CROSS JOIN params p
    WHERE trade.delete_time IS NULL AND trade.scene = 'NORMAL' AND trade.quote_currency = 'USD'
      AND trade.side IN ('sell', 'buy') AND trade.account_id IS NOT NULL
      AND trade.create_time >= p.start_ts AND trade.create_time < p.end_ts
    GROUP BY 2

    UNION ALL
    -- 3. 账户入金
    SELECT 'account_payin', 'PAYIN',
           COALESCE(SUM(tr."usdAmount"), 0)::numeric(20,4),
           COALESCE(SUM(tr.fee), 0)::numeric(20,4),
           COUNT(*)::bigint
    FROM public."transfer" tr, params p
    WHERE tr."deleteTime" IS NULL AND tr.status = 'Closed'
      AND tr."businessCode" IN ('10003', '10007') AND tr."accountId" IS NOT NULL
      AND tr."createTime" >= p.start_ts AND tr."createTime" < p.end_ts

    UNION ALL
    -- 4.1 法币出金
    SELECT 'account_payout', 'FIAT_PAYMENT',
           COALESCE(SUM(tr."usdAmount"), 0)::numeric(20,4),
           COALESCE(SUM(tr.fee), 0)::numeric(20,4),
           COUNT(*)::bigint
    FROM public."transfer" tr, params p
    WHERE tr."deleteTime" IS NULL AND tr.status = 'Closed'
      AND tr."businessTypeDetail" = 'Payment' AND tr."accountId" IS NOT NULL
      AND tr."createTime" >= p.start_ts AND tr."createTime" < p.end_ts

    UNION ALL
    -- 4.2 加密电汇出金
    SELECT 'account_payout', 'CRYPTO_WIRE',
           COALESCE(SUM(tr.origin_amount), 0)::numeric(20,4),
           COALESCE(SUM(tr.fee), 0)::numeric(20,4),
           COUNT(*)::bigint
    FROM public.crypto_assets_transfers tr, params p
    WHERE tr.delete_time IS NULL AND tr.status = 'Closed'
      AND tr.action = 'out' AND tr.recipient_type = 'wire' AND tr.account_id IS NOT NULL
      AND tr.create_time >= p.start_ts AND tr.create_time < p.end_ts

    UNION ALL
    -- 5.1 实体卡发行
    SELECT 'physical_card_issuance',
           COALESCE(NULLIF(TRIM(qpc."cardStyle"), ''), 'Unknown'),
           0::numeric(20,4), 0::numeric(20,4), COUNT(*)::bigint
    FROM public."qbitPhysicalCard" qpc, params p
    WHERE qpc."deleteTime" IS NULL AND qpc."accountId" IS NOT NULL
      AND qpc."createTime" >= p.start_ts AND qpc."createTime" < p.end_ts
    GROUP BY 2

    UNION ALL
    -- 5.2 实体卡已订购
    SELECT 'physical_card_issuance', 'ORDERED',
           0::numeric(20,4), 0::numeric(20,4), COUNT(*)::bigint
    FROM ods.ods_qbit_finance_adjustment a, params p
    WHERE a.delete_time IS NULL AND a.status = 'Approved'
      AND a.adjustment_type = 'PHYSICAL_CARD_SALES' AND a.root_account_id IS NOT NULL
      AND a.business_date >= p.start_date AND a.business_date < p.end_date
),
dws_summary AS (
    SELECT
        metric_code, sub_type,
        COALESCE(SUM(metric_amount), 0)::numeric(20,4) AS dws_amount,
        COALESCE(SUM(metric_fee), 0)::numeric(20,4)    AS dws_fee,
        COALESCE(SUM(metric_count), 0)::bigint         AS dws_count
    FROM dws.dws_sales_business_metric_daily_p m, params p
    WHERE m.delete_time IS NULL
      AND m.report_date >= p.start_date
      AND m.report_date <  p.end_date
    GROUP BY metric_code, sub_type
)
SELECT
    COALESCE(r.metric_code, d.metric_code) AS metric_code,
    COALESCE(r.sub_type, d.sub_type)       AS sub_type,
    COALESCE(r.raw_amount, 0)              AS raw_amount,
    COALESCE(d.dws_amount, 0)              AS dws_amount,
    COALESCE(d.dws_amount, 0) - COALESCE(r.raw_amount, 0) AS amount_diff,
    COALESCE(r.raw_fee, 0)                 AS raw_fee,
    COALESCE(d.dws_fee, 0)                 AS dws_fee,
    COALESCE(d.dws_fee, 0) - COALESCE(r.raw_fee, 0)       AS fee_diff,
    COALESCE(r.raw_count, 0)               AS raw_count,
    COALESCE(d.dws_count, 0)               AS dws_count,
    COALESCE(d.dws_count, 0) - COALESCE(r.raw_count, 0)   AS count_diff
FROM raw_summary r
FULL OUTER JOIN dws_summary d
    ON d.metric_code = r.metric_code AND d.sub_type = r.sub_type
ORDER BY 1, 2;
```

---

### 3.7 历史销售归属规则抽检 SQL（按交易 `create_time` 验证）

> 用于验证「交易发生时属于哪个销售就归属哪个销售」（子账户直连优先 → 根账户回退），测试可任选一个在月中发生过销售变更的客户进行抽检：

```sql
-- 1. 查看指定客户（及其子账户）的历史销售归属变更时间段
SELECT
    sr.relation_account_id,
    sr.sale_id,
    sr.am_id,
    sr.relation_start_time,
    sr.relation_end_time
FROM dim.dim_sale_account_relation_p sr
WHERE sr.delete_time IS NULL
  AND sr.relation_account_id IN (
      SELECT 'root-account-uuid'
      UNION
      SELECT account_id::varchar
      FROM public.api_account_relation
      WHERE root_id::varchar = 'root-account-uuid' AND delete_time IS NULL
  )
ORDER BY sr.relation_account_id, sr.relation_start_time;

-- 2. 查看该客户在 dws.dws_sales_business_metric_daily_p 中按天、按销售归属的清洗结果
SELECT
    report_date,
    metric_code,
    sub_type,
    root_account_id,
    sale_id,
    am_id,
    metric_amount,
    metric_fee,
    metric_count
FROM dws.dws_sales_business_metric_daily_p
WHERE delete_time IS NULL
  AND root_account_id = 'root-account-uuid'
  AND report_date >= DATE '2026-12-01'
  AND report_date <  DATE '2026-12-25'
ORDER BY report_date, metric_code, sub_type;
```
