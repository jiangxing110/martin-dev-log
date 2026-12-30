# Global Payouts 销售返佣与合伙人返佣执行计划

## 目标

按方案新增 Global Payouts 销售返佣及合伙人返佣支持，不处理历史快照、不修改销售看板链路、不执行线上数据库任务。

## 步骤

- [x] 核对四个目标 SQL 文件的现状，并保留已有工作区修改。
- [x] 在销售佣金估算视图增加 `global_payouts / main` 收入，补全球账户活跃天数映射及成本产品归属。
- [x] 在销售佣金视图中把 `global_payouts` 的规则匹配映射到现有 `group_account` 规则。
- [x] 在合伙人毛利视图增加 `global_payouts / main` 收入及对应成本，并保持产品明细独立。
- [x] 在合伙人返佣批处理中把 `group_account` 与 `global_payouts` 映射、合并到 `GLOBAL_ACCOUNT` 后按现有阶梯配置计佣。
- [x] 更新合伙人产品范围和返佣流程文档。
- [x] 检查 SQL CTE、UNION 字段、规则覆盖、产品和金额去重，并验证没有编辑销售看板 SQL 或历史快照写入逻辑。

## 进度

- [x] 完成现状分析并确认改造边界。
- [x] 记录设计方案和执行计划。
- [x] 完成实现与静态验证。

## 风险及处理

- `global_payouts / main` 与 `global_payouts_income` 可能为重叠指标，本次只读 `main`。
- 需在数据库验证 `global_account / main` 已不再包含拆出的 Global Payouts 金额，本次未执行线上对账。
- 合伙人返佣需先合并两种全球账户产品的 GP，再执行阶梯，避免重复行或使用 `MAX` 丢失其中一类毛利。
- `fee_cost` 的交易筛选需沿用当前视图定义，并核实已关闭记录、正成本和日期窗口条件。
- 只修改返佣估算和未来返佣链路，不触及历史快照及看板链路。
