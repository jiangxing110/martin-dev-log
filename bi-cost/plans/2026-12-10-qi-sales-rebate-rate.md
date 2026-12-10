# QI 销售返现 rate 口径修正执行计划

关联方案：[QI 销售返现 rate 口径修正方案](../design-docs/2026-12-10-qi-sales-rebate-rate-design.md)

## 执行步骤

- [x] 核对 QI 返现公式及两个销售视图的当前状态。
- [x] 经用户确认方案：Interchange 固定乘 `1`，Incentive 直接读取配置 rate。
- [x] 更新销售佣金预估物化视图 v3 SQL 中的 QI 返现表达式。
- [x] 更新销售毛利预估物化视图 SQL 中的 QI 返现表达式。
- [x] 检查两个视图的差异，确认仅修改 QI 返现表达式及更新时间，且未执行数据库操作。

## 进度

完成。静态差异检查确认两个视图的 Interchange 均固定乘 `1`，Incentive 均直接使用 `rebate_incentive_rate`；未执行数据库 DDL 或刷新。
