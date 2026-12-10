# QI 销售返现 rate 口径修正方案

## 摘要

修正 `mv_sales_commission_recent_estimate` 的 QI 渠道返现计算：Interchange 返现基数固定乘 `1`；Incentive 返现继续乘 `dws_qi_card_finance_daily_v2_p.rebate_incentive_rate` 配置值。

## 目标与边界

- 修改以下两个销售视图中的 QI 返现口径：
  - `sale-repoet/sales-commission/table-scripts/mv_sales_commission_recent_estimate_v3.sql`
  - `qbit-assets/sprint-19/销售毛利报表/sql/table-scripts/mv_sales_gross_profit_recent_estimate.sql`
- Incentive 使用已有月度 rate，不调整其来源或其他返现项目。
- 不执行数据库 DDL、不刷新物化视图、不改刷新过程。

## 实现方式

将两个视图中参与销售口径的 Interchange 返现都按基数乘 `1` 计算，不使用 `rebate_interchange_rate`。Incentive 返现使用 `rebate_incentive_rate` 配置列，不添加 rate 默认值。

## 验收

- 两个视图的销售口径中，Interchange 使用固定系数 `1`，不引用 `rebate_interchange_rate`。
- Incentive 使用配置列 `rebate_incentive_rate`。
- 差异仅限上述两个视图的 QI 返现公式；不执行数据库操作。

## 待评审

请确认本方案后，再按仓库工作流建立执行计划并修改视图 SQL。
