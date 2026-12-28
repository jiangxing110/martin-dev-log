# 合伙人客户毛利快照过滤条件执行计划

**目标**：排除未归属合伙人和 `api_monthly_billing` 应收明细，确保快照输入符合已归属客户的当前返佣口径。

**方案**：物化视图最终输出增加 `commission_stage` 字段，`api_monthly_billing` 为 `future_payout`，其他来源为 `current_payout`。Batch 与月度 CDC 源查询按 referralCode 关联 account，并通过 p.type 显式限定三种合伙人类型，同时筛选该字段并排除空值或全零 UUID 的合伙人归属。当前视图保留 `open_api/month_receivable` 并标记为 `future_payout`，快照源查询按阶段过滤。

**范围**：物化视图 SQL、batch 快照 SQL、月度 CDC 快照 SQL。保持表结构、快照粒度、主键、分区不变。不回刷历史数据，不执行部署、提交或推送。

## 步骤

- [x] 核对物化视图和两份快照脚本的现有筛选逻辑。
- [x] 更新物化视图最终输出的归属非空条件和文件更新时间。
- [x] 更新 batch、CDC 快照源查询的归属非空条件和文件更新时间。
- [x] 静态验证三个 SQL 的条件和字段依赖，确认阶段范围由应收来源过滤条件表达。
- [x] 记录实际验证结果。

## 验证结果

- `git diff --check` 通过。
- 静态检查确认物化视图输出 `commission_stage`，batch 和 CDC 源查询筛选 `current_payout`，并排除空值、全零 UUID 合伙人归属。
- 物化视图新增 `commission_stage` 输出列并贯穿聚合，账单来源标记 `future_payout`，快照源查询按 `current_payout` 筛选。
- 用户截图显示数据库物化视图与本地 SQL 有差异。未连接数据库执行 SQL，也未部署、刷新物化视图或回刷历史快照。

- 产品汇总中用于计算收入的 `commission_stage` 来自销售佣金视图；本次新增的是合伙人视图阶段标签，以便快照过滤。

- [x] 根据对账差异移除 `crypto_connect_income` 对 `crypto_connect/main` 的重复扣减，保留量子卡专项扣减。

- [x] 在 batch 和 CDC 快照取数查询增加 account/referralCode 关联及三种合伙人类型判断。
