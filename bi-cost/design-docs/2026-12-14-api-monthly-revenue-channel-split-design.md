# API 月度实收按产品渠道拆分方案

## 摘要

将原先汇总在 `open_api / month_revenue` 的 API 月度实收，切换为 Crypto 与 Global Account 的产品级指标。新指标纳入销售佣金预估视图的对应产品收入及毛利，合伙人毛利跟随更新；旧汇总码与新拆分码按生效月份互斥，避免重复计算。合伙人返佣仍沿用当前仅支持 `qbit_card` 和 `crypto` 的产品范围，Global Account 毛利可更新，但暂不进入返佣计算。

## 背景

月度收入表新增以下指标，表示原 API 月度实收按产品和费用类型拆分：

| 产品 | 指标码 | 展示名称 |
|---|---|---|
| `crypto_connect` | `api_client_bill_monthly_fee_received_crypto` | Crypto 月结手续费实收 |
| `global_account` | `api_client_bill_monthly_fee_received_global_account` | Global Account 月结手续费实收 |
| `global_account` | `api_client_bill_monthly_api_fee_received_global_account` | Global Account 月度 API 费实收 |

销售佣金预估物化视图当前只读取 `open_api / month_revenue`，并按 Open API 的历史账单逻辑生成收入项。新拆分码不在来源筛选中，会被漏掉。合伙人毛利视图读取销售佣金预估结果，但过滤 `item = 'month_revenue'`；上游已将旧码映射成 `api_monthly_fee` 或 `api_monthly_settlement_fee`，因此该过滤不能可靠表达“排除 API 实收”的业务规则。

## 目标

- 将新拆分实收计入对应产品收入及毛利，不再把拆分部分归入 Open API 汇总收入。
- 在上游明确新旧指标的生效边界，确保同一笔实收只计一次。
- 使合伙人毛利按拆分后的产品收入重新计算。
- 更新相关月度快照，并按当前产品资格计算合伙人返佣。

## 非目标

- 本次不扩展合伙人返佣的产品范围；返佣批处理仍只处理 `qbit_card`、`crypto`。
- 不修改在线日收入汇总视图。该视图读取 `dws_revenue_daily`，不是本次新增指标所在的月度来源表。
- 不把实收再次计入应收或 Open API 收入。
- 不修改销售毛利近半年估算视图；本次只调整销售佣金及合伙人毛利链路。

## 方案

### 方案比较

1. **按产品承接拆分实收（采用）**：将三个码作为 `crypto`、`group_account` 产品收入进入销售佣金预估和合伙人毛利；按生效月份停用对应旧总码。符合“原总额拆到各渠道”的口径，可计算产品毛利。
2. **保留旧 Open API 总额**：继续按 `open_api / month_revenue` 计入，不把新码进入毛利。实现改动少，但无法反映产品渠道归属及相应毛利变化。
3. **新旧同时累加**：实现上最直接，但会把同一笔实收算两遍，不采用。

### 销售佣金预估视图

修改 `sale-repoet/sales-commission/table-scripts/mv_sales_commission_recent_estimate_v3.sql`：

- 在 `revenue_base_raw` 来源筛选中加入三个新指标码，并使用 `income_value` 汇总。
- 沿用现有产品映射：`crypto_connect → crypto`、`global_account → group_account`。
- 为三个实收码分别设置可追溯的收入项/来源类型，使用其实际产品类别参与收入、成本分摊和毛利计算；不得套用旧 `open_api / month_revenue` 的逾期账单、拒付费用或 Open API 专属产品归类。
- 依据原记录的 `report_date`、`settlement_month` 保持实收月份及应付月份口径，并在视图输出保留源产品和费用类型，便于核对。
- 新拆分码与旧码重叠时，按 `root_account_id + report_date + 原始 settlement_month + provider + sale_id + am_id` 对齐；旧 `open_api / month_revenue` 仅扣除这些新码金额，保留未拆分余额。视图展示的实收结算月和应付月继续沿用旧码按 `report_date` 的归属规则。
- 新码沿用旧实收的费用项规则（有 provider 为 `api_monthly_settlement_fee`，否则 `api_monthly_fee`）和账龄来源分类，确保本次变更只改变产品归属，不改变既有返佣口径。

### 合伙人毛利视图

修改 `table-scripts/mv_partner_account_profit_recent_estimate.sql`：

- 让上游拆分实收进入 `effective_revenue`，按 `effective_revenue - cogs` 重新计算产品毛利。
- 移除或替换单纯依赖 `item <> 'month_revenue'` 的过滤。新拆分收入应纳入其所属产品；旧汇总码去重应在销售佣金预估视图的来源层处理。
- 保留产品维度：Crypto 归为 `crypto`，Global Account 归为 `group_account`；不再把这部分金额归并回 Open API/Qbit Card。

### 销售毛利近半年估算视图

本次不修改 `dws.mv_sales_gross_profit_recent_estimate`。该视图读取 `dws_sales_metric_daily` 的 API 实收，月度来源只取 `month_receivable` 和离线 API 收入；本次新增码来自 `dws_metrics_sales_revenue_monthly`，当前 SQL 没有直接读取这些码。

### 合伙人快照与返佣

- 更新 `mv_partner_account_profit_recent_estimate` 后，重刷受影响月份的合伙人毛利主快照和明细快照。
- 重新运行对应月份的合伙人返佣批处理。
- 返佣现阶段只包含 `qbit_card`、`crypto`；`group_account` 毛利会出现在合伙人毛利结果中，但不进入现有返佣结果。若业务要求 Global Account 也返佣，需另行调整产品类型映射及配置规则，本方案不包含该扩展。

## 验收

- 三个新指标均进入正确产品，拆分后的实收总和与旧总额在生效范围内对得上。
- 旧总码和新拆分码不会重复进入销售佣金预估、销售毛利或合伙人毛利。
- 新实收影响对应产品的 `effective_revenue`、`gp`；成本分摊按既有产品维度规则执行。
- 合伙人毛利视图不再依赖 `item = 'month_revenue'` 判断实收是否应排除。
- Crypto 毛利按现有规则进入 Crypto 合伙人返佣；Global Account 维持不返佣。
- `mv_sales_gross_profit_recent_estimate` 保持不变，不纳入本次改造。
- 变更后完成受影响月份快照和佣金重算。

## 主要风险与核对项

- **新旧数据共存**：确认新码覆盖的账户、月份和金额范围，定义旧码停用或残额处理规则。
- **实收时间归属**：确认新码的 `report_date`、`settlement_month` 是否与旧总码一致。
- **佣金规则匹配**：确认 Crypto 新收入项可匹配现有 Crypto 佣金规则；Global Account 仍按当前不返佣范围处理。

## 评审状态

用户已确认这是对旧 API 实收的渠道拆分，并提供 Crypto 客户 `f67cd913-4d76-47bf-b6f6-02c7531a2a69` 的改造前佣金视图样例（`0.283`，`api_monthly_fee`，`billing_decline_fee`）。按此将新码视作重分类，并保留旧码未被覆盖的余额。日表 `dws_revenue_daily` 是否另有同步拆分不在本次范围。获准开始实现；本次不执行 DDL、刷新物化视图或重跑快照。
