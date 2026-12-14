# API 月度实收按渠道拆分执行计划

> **For agentic workers:** 本计划按任务顺序执行；先保存改造前基线，不能在基线结果留档前改收入逻辑。

**目标：** 将旧 `open_api/month_revenue` API 实收按 Crypto、Global Account 新指标归属产品并重算产品毛利和合伙人毛利，避免新旧口径重复。

**方案：** 使用已取得的销售佣金视图样例留存改造前值；更新销售佣金预估视图，使新拆分码进入产品收入、旧 `open_api/month_revenue` 仅减去按源维度匹配的新码金额并保留余额；合伙人毛利视图跟随上游收入重新计算。`mv_sales_gross_profit_recent_estimate` 不在本次改造范围。

**技术栈：** PostgreSQL / ADB PostgreSQL 兼容 SQL，物化视图及月度快照表。

**方案文档：** [API 月度实收按产品渠道拆分方案](../design-docs/2026-12-14-api-monthly-revenue-channel-split-design.md)

## 全局约束

- 新指标分别映射 `crypto_connect → crypto`、`global_account → group_account`。
- 月度收入金额继续使用 `income_value`。
- 同一笔 API 实收在旧总码和新拆分码之间只能计算一次。
- `group_account` 可进入产品毛利；合伙人返佣仍仅处理 `qbit_card`、`crypto`。
- 不执行数据库 DDL、视图刷新、快照写入或返佣重跑；本计划只修改并静态检查 SQL。
- 不新增或运行自动化测试；使用基线 SQL、源码检查和差异审阅验证。

## 重点复核

- 改造前各客户、产品的实收、成本、GP 和佣金是否来自相同视图刷新批次；记录各视图的 `refreshed_at` 或快照日期。
- 已确认的改造前样例：客户 `f67cd913-4d76-47bf-b6f6-02c7531a2a69`、Crypto 新码金额 `0.283`，对应现有佣金视图 `open_api` 行为 `api_monthly_fee`、`billing_decline_fee`、`current_payout`，预估佣金 `0.0283`。采用 `root_account_id + report_date + 原始 settlement_month + provider + sale_id + am_id` 扣减旧总码；未被新码覆盖的余额保留。
- `mv_sales_gross_profit_recent_estimate` 不直接读取本次新增的月度拆分码，本次保持不变。
- 合伙人毛利是否误将旧码映射费用项排除失效；对比第 4 项合伙人毛利基线。
- Group Account 是否应进入返佣规则；现行返佣 SQL 只含 `qbit_card`、`crypto`，本次保持不扩展。

## 执行步骤

### 任务 1：采集改造前基线

**文件：**

- 执行只读脚本：`online/check/api_monthly_revenue_channel_split_baseline.sql`
- 留档对象：销售佣金预估视图和合伙人毛利预估视图。

- [x] 已收到单个 Crypto 客户的销售佣金视图改造前样例；完整四客户/两月份基线及合伙人毛利视图基线仍需数据库控制台补跑只读脚本。
- [ ] 保存完整基线结果和各视图刷新时间，用于改造后对比。
- [x] 按样例中的客户、销售、AM、报告日和原始结算月设定去重键；保留旧码残差。

### 任务 2：更新销售佣金预估视图

**文件：**

- 修改：`../sale-repoet/sales-commission/table-scripts/mv_sales_commission_recent_estimate_v3.sql`

- [x] 在 `revenue_base_raw` 选择三个新增实收码，按产品归一化至 `crypto` / `group_account`。
- [x] 新码沿用旧实收的 `item`、账龄 `source_type`、实收结算月、收款月和应付月规则。
- [x] 按 `root_account_id + report_date + 原始 settlement_month + provider + sale_id + am_id` 扣除新码金额；若拆分合计小于旧总额，旧码保留差额。
- [x] 成本分摊与 GP 仍在既有产品维度进行。

### 任务 3：更新合伙人毛利视图

**文件：**

- 修改：`table-scripts/mv_partner_account_profit_recent_estimate.sql`

- [x] 移除按旧 `item='month_revenue'` 排除的规则；新产品拆分收入进入相应产品毛利。
- [x] 确认产品映射为 `crypto` / `group_account`，合伙人视图仅将 `open_api`、`qbit_card` 归为 `qbit_card`。

### 任务 4：静态复核

- [x] 搜索确认三个新码在佣金预估 SQL 中均被选择并映射至目标产品。
- [x] 对比基线和修改后 SQL 逻辑，确认旧码按同维度扣减新码金额并保留差额。
- [x] 检查 partner view 不再以无效的 `item='month_revenue'` 表达实收政策。
- [x] 仅修改 SQL 和文档；没有执行数据库 DDL、刷新物化视图、快照写入或返佣重跑。
- [x] `git diff --check` 通过；未执行自动化测试或数据库 SQL。

### 任务 5：数据库重算（后续单独授权）

- [ ] 刷新销售佣金预估和合伙人毛利物化视图。
- [ ] 重刷受影响月份的合伙人毛利主/明细快照。
- [ ] 重新运行合伙人返佣批处理并对照基线；Crypto 纳入现有资格，Group Account 仍不计佣。

## 状态

销售佣金与合伙人毛利 SQL 已修改，静态差异检查通过。改造前目前只留存用户提供的单个 Crypto 佣金视图样例（实收/GP `0.283`、预估佣金 `0.0283`）；完整基线脚本尚未在数据库控制台执行，所以完整四客户/两月份前后对账、物化视图刷新、快照更新和返佣重跑均待后续操作。本次不执行数据库写操作。
