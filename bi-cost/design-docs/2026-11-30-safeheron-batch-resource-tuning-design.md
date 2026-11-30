# Safeheron 批处理资源配置调整方案

## 目标

降低 Safeheron 金融渠道成本批处理的 Flink slot 需求。最近日志显示作业需要约 130 个 slot，并在申请 TaskManager；目标 SQL 还关闭了 source 与子计划复用。

## 范围

- 修改 `online/batch/total_cost/finance/crypto_assets/dwm_online_crypto_asset_safeheron_cost-batch-sql.sql` 的 Flink 作业配置。
- 启用 source 与子计划复用，减少重复源扫描和重复执行计划。
- 将通用、Pipeline、Table 资源及 sink 并行度从 2 调为 1，降低单次运行的并发资源需求。
- 保持 `statistics_time` 月份筛选、账户基础、成本分摊、销售归属及 sink 字段不变。
- 仅修改仓库脚本；不提交或部署作业，不操作数据库。

## 选择方案

在 SQL 头部设置 `parallelism.default`、`pipeline.default-parallelism`、`table.exec.resource.default-parallelism`、`sink.parallelism` 为 `1`；设置 `table.optimizer.reuse-source-enabled` 与 `table.optimizer.reuse-sub-plan-enabled` 为 `true`。这直接针对日志中 slot 需求高和计划复用被关闭的问题。并行度降低可能延长执行时间，但本作业按月回刷且规模有限，优先减少资源峰值。

## 风险与验证

- Flink 优化器可能因复用开关生成不同的执行图；需在 VVP 实际运行后观察 slot 需求和作业状态。
- 并行度为 1 会降低吞吐；若执行耗时不可接受，再结合实际计划与 slot 指标逐步调高。
- 资源配置调整不会修复视图数据缺失或月份参数错误；仍需确认 `start_time/end_time` 覆盖目标 `statistics_time` 月份，且转账视图已包含 Safeheron 出账数据。
- 日志附件只包含启动和资源调度片段，未包含最终失败状态；本次不宣称已确认根因或运行验证结果。

## 验收

- SQL 中四项并行度均为 `1`，source 和子计划复用均启用。
- 月份筛选仍依据 `statistics_time`，分摊逻辑和 sink 定义不变。
- 仅保留本地文件修改；部署与运行由用户执行。
