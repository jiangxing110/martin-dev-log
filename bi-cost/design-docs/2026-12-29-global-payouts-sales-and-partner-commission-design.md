# Global Payouts 销售返佣与合伙人返佣改造方案

## 摘要

为新增 `global_payouts` 产品，改造销售返佣预估及合伙人毛利返佣链路。月度收入统一读取 `dws.dws_metrics_sales_revenue_monthly` 中 `product = 'global_payouts'`、`metric_code = 'main'`。销售返佣沿用 `group_account` 佣金规则及全球账户活跃天数口径。合伙人毛利视图保留 Global Account 与 Global Payouts 独立产品明细，合伙人返佣批任务将两者映射到现有 `GLOBAL_ACCOUNT` 业务线后合并 GP 再计算阶梯返佣。既有历史快照不回刷，销售业绩看板数据链路不修改。

## 目标

- 销售佣金预估视图增加独立 `global_payouts` 收入和成本明细。
- 为 `global_payouts` 通过规则匹配映射复用现有 `group_account` 部门、活跃天数档位、计佣基数和佣金率规则，不需重建佣金规则维表。
- 合伙人客户毛利预估视图增加 Global Payouts，并按确认的成本归属计算 GP。
- 合伙人返佣批任务将 `group_account` 和 `global_payouts` 都纳入 `GLOBAL_ACCOUNT` 返佣业务线，并先按客户、合伙人、结算月聚合两类 GP 后应用同一套配置阶梯。
- 保持已固化的销售佣金与合伙人返佣历史快照不变。

## 范围与排除项

- 修改 `sale-repoet/sales-commission` 的销售佣金估算视图及其规则匹配逻辑。
- 修改 `parter-account-profit` 的合伙人毛利估算视图与合伙人毛利返佣批处理。
- 必要时更新相关产品范围和数据口径说明。
- 不回刷或重写已存在的历史快照。
- 不修改 `sale-report2.0` 销售业绩看板数据链路。
- 不执行数据库 DDL、刷新物化视图、快照批处理或返佣批处理。

## 计算口径

### 收入

- 新增 Global Payouts 来源为月度指标表中的 `global_payouts / main`。
- 不同时叠加 `global_payouts_income`，避免同一业务金额重复计算。
- `global_payouts` 保留独立产品编码，月份、root account、provider、sale、AM 等维度沿用月度指标源。
- 上线前需要核验 `global_account / main` 已排除转入 `global_payouts / main` 的金额，避免旧总额与新拆分额重复。

### 销售返佣

- `global_payouts` 使用与 `group_account` 相同的返佣率及部门规则。
- `global_payouts` 活跃天数沿用全球账户活跃时间。
- 沿用现有毛利与负毛利计佣处理，不改变其他产品规则。

### 成本

| 来源 | 产品归属 |
|---|---|
| `ods_payment_transaction_record.extra.fee_cost`，Payment 与 Wire 出金 | `global_payouts` |
| BZ `PAYOUT_FEE` | `global_payouts` |
| `SETTLEMENT_COST` | `global_payouts` |
| CL `ACTIVE_SUB_ACCOUNT_COST` | `group_account` |
| `OFFLINE_REFUND` | 按退款对应业务明细归属，无法识别时保持原 Global Account 归属 |

底层 `dwm_finance_channel_cost_p.product_line` 继续保留 `GLOBAL_ACCOUNT`。视图层按成本类型做产品归属。无 provider 的成本在对应产品和客户月范围内分摊，不能跨 `group_account` 与 `global_payouts` 收入池分摊。

### 合伙人返佣

- 合伙人毛利视图保留 `group_account` 和 `global_payouts` 两种产品粒度。
- 返佣批任务把两种产品都映射到 `GLOBAL_ACCOUNT`，在客户、合伙人及结算月粒度对 GP 求和后匹配当前生效配置及阶梯。
- 沿用当前负毛利返佣下限和配置有效期逻辑。

## 主要实现文件

- `../sale-repoet/sales-commission/table-scripts/mv_sales_commission_recent_estimate_v3.sql`
- `../parter-account-profit/table-scripts/mv_partner_account_profit_recent_estimate.sql`
- `../parter-account-profit/batch/partner_gross_margin_commission-batch-sql.sql`
- `../parter-account-profit/合伙人客户毛利设计文档.md`

## 验收标准

- 销售返佣预估视图能输出 `global_payouts` 行，且收入仅来自 `main`。
- 新产品匹配到与 `group_account` 相同的佣金率、部门及活跃天数档位，无意外 `NO_MATCHED_RULE`，规则维表数据保持不变。
- Global Payouts 成本计入其自身 GP，不再分摊到 Global Account 收入行。
- 合伙人毛利视图保留两个产品的独立 GP 明细。
- 合伙人返佣批任务将两个产品的 GP 合并后按现有 `GLOBAL_ACCOUNT` 配置计算，不重复生成同客户同月同业务线返佣行。
- 既有快照表数据不被更新或删除，销售看板 SQL 不变。
- 对修改 SQL 完成静态结构检查和可执行的本地口径校验。

## 评审状态

用户已确认修改销售返佣和合伙人返佣两条链路，并明确收入指标为 `global_payouts / main`。用户已要求开始改造。本次不改历史快照和销售看板链路。
