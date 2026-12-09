# 量子卡交易宽表统一稳定源表实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** 让两小时回刷作业持续读取稳定交易表，并明确批处理窗口仍由调度参数控制。

**Architecture:** 两小时回刷脚本的交易 Source 和全部交易范围过滤统一使用 `public."qbit_card_transaction"`，保留现有连接及 create/update 两小时窗口。批处理脚本已读取同名稳定表，保留 `${start_time}`、`${end_time}` 过滤，仅补充说明以保持两份脚本的源表及窗口约定清楚。

**Tech Stack:** Flink SQL、PostgreSQL JDBC、ADBPG Sink。

**Spec:** `design-docs/2026-12-qbit-transaction-stable-source-design.md`

## Global Constraints

- 统一使用 `public."qbit_card_transaction"`；不再引用 `qbit_card_transaction_2026q3`。
- 批处理窗口仍为 `createTime >= start_time AND createTime < end_time`。
- 两小时回刷窗口继续包含 `createTime` 或 `updateTime` 在当前两小时内的交易。
- 不改变连接凭证、维度关联口径、目标表字段或 sink 写入方式。
- 平台每小时调度由 VVP 外部配置；不部署、不提交、不推送。

## Review Focus

- 交易 Source 与卡、账户、卡组、根账户及销售关系过滤必须引用同一稳定表。
- 回刷 Source 与 Lookup 子查询连接到不同数据库端点；静态改名不能证明远端表存在或两边数据一致。
- 两小时 SQL 的滚动窗口以实际执行时刻为界，延迟执行会使窗口边界偏移。
- 批处理 SQL 使用外部时间参数，未传入目标窗口会导致源记录未被扫描。

---

### Task 1: 统一两小时回刷 SQL 的交易源表

**Files:**
- Modify: `flink/quantum-v2/qbit-card-transaction-widetable/cdc/dwm_online_qbit_card_transaction_widetable-2h-window-batch-cdc-sql.sql`

**Interfaces:**
- Consumes: 现有 PG Test JDBC 交易 Source、ADB PG JDBC 维度过滤及两小时回刷逻辑。
- Produces: 所有交易事实查询使用 `public."qbit_card_transaction"` 的回刷 SQL。

- [x] 将文件头中季度表名替换为稳定表名，并写清平台按小时调度但每次读取最近两小时。
- [x] 将 Source、各维度 `EXISTS`、销售关系 CTE 中全部季度表引用统一替换为 `public."qbit_card_transaction"`。
- [x] 更新文件头 `Updated Time`，不改连接配置及其他 SQL 逻辑。
- [x] 静态检查该文件中季度表名引用为零，并确认稳定表引用覆盖所有预期查询。

### Task 2: 明确批处理 SQL 的稳定源表和参数窗口

**Files:**
- Modify: `flink/quantum-v2/qbit-card-transaction-widetable/batch/dwm_online_qbit_card_transaction_widetable-batch-sql.sql`

**Interfaces:**
- Consumes: 现有参数化批处理 Source 与多 JDBC 维度过滤。
- Produces: 注释明确说明批处理使用稳定源表及外部传入的左闭右开时间窗口；SQL 行为保持不变。

- [x] 在 Source 注释中标明稳定表 `public."qbit_card_transaction"` 和 `${start_time}` / `${end_time}` 参数职责。
- [x] 更新文件头 `Updated Time`，不改 Source 过滤、维度逻辑或 sink。
- [x] 静态检查批处理 Source 与所有关联过滤仍统一引用稳定表，时间条件仍为左闭右开。

## 完成交付

- 对照设计文档检查两个 SQL 文件的变更范围及 diff。
- 记录未验证的远端前置条件：PG Test 与 ADB PG 连接目标均须可读取该稳定表；VVP 小时调度配置须由平台侧确认。
- 本地保留 SQL、设计文档和执行计划修改；不运行测试、不部署、不提交、不推送。
