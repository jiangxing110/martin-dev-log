# Safeheron 批处理资源配置调整实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** 降低 Safeheron 金融渠道成本批处理作业申请的 Flink slot 数量。

**Architecture:** 启用 Flink source 与子计划复用，并将相关作业并行度设置为 1。保留 SQL 的统计月份筛选、分摊逻辑和 sink 结构。

**Tech Stack:** Flink SQL / VVP 批处理。

**Spec:** `design-docs/2026-11-30-safeheron-batch-resource-tuning-design.md`

## Global Constraints

- 日期月份仍从 `statistics_time` 推导和筛选。
- 不改成本分摊、账户筛选、销售归属和 sink 字段。
- 只修改指定 SQL；不部署、不提交、不推送。
- 不新增或运行测试；运行效果由用户在 VVP 验证。

## Review Focus

- `start_time/end_time` 仍覆盖目标统计月份；错误参数会导致月份数据漏选。
- 启用计划复用后，SQL 输出逻辑与当前定义保持一致。
- 并行度降低到 1 后，slot 需求下降但执行耗时可能增加。

---

### Task 1: 调整批处理并行度与计划复用

**Files:**
- Modify: `online/batch/total_cost/finance/crypto_assets/dwm_online_crypto_asset_safeheron_cost-batch-sql.sql`

**Interfaces:**
- Consumes: 现有 Safeheron 批处理 SQL 与 VVP Flink 配置。
- Produces: 并行度为 1 且启用 source/sub-plan 复用的同一批处理 SQL。

- [x] 将 `parallelism.default`、`pipeline.default-parallelism`、`table.exec.resource.default-parallelism`、`sink.parallelism` 设置为 `1`。
- [x] 将 `table.optimizer.reuse-source-enabled`、`table.optimizer.reuse-sub-plan-enabled` 设置为 `true`。
- [x] 更新文件头 `Updated Time`，并检查 diff 确认日期筛选和业务 SQL 未改变。

**验证边界：** 本地只做配置与 diff 静态核对；slot 需求、耗时和输出需用户在 VVP 实际运行后确认。
