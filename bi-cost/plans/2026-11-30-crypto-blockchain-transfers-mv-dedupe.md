# Crypto Blockchain Transfers MV 去重实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 修改增量物化视图定义，使每个交易 `trade_id` 只关联到一条最新交易记录，避免重复输出 transfer `id`。

**Architecture:** 先使用不带 `CASCADE` 的 `DROP MATERIALIZED VIEW IF EXISTS` 删除旧视图，再创建物化视图。将 `ods_crypto_assets_transactions` 关联替换为按 `trade_id` 排名的 `FROM` 子查询，使用 `ROW_NUMBER()` 只保留最新一条。移除 ADBPG IMV 不支持的显式唯一索引，保留其他输出、底表、过滤条件和分布键。

**Tech Stack:** AnalyticDB for PostgreSQL SQL；增量物化视图。

**Spec:** `design-docs/2026-11-30-crypto-blockchain-transfers-mv-dedupe-design.md`

## Global Constraints

- 最新排序为 `update_time DESC NULLS LAST, create_time DESC NULLS LAST, dt DESC, id DESC`。
- 保留现有物化视图输出、方向筛选条件和 `DISTRIBUTED BY (id)`；不创建 IMV 不支持的唯一索引。
- 新视图由执行 DDL 的角色持有；不执行 `ALTER ... OWNER TO qbit_admin`。
- 只修改指定的 Flink DDL；不操作线上数据库，不执行刷新、删除或重建。
- 不新增或运行测试；由 DBA 在目标实例验证 DDL 创建成功，并验证交易关联没有造成重复 transfer ID。
- 不执行 git commit 或 push。
- 重建脚本若执行失败，旧视图不会自动恢复；由 DBA 在确认依赖关系、DDL 可执行和维护窗口后执行。
- `DROP` 会移除视图对象级授权；部署前记录现有 ACL，重建后恢复实际消费者需要的权限。
- 如需 `qbit_admin` 持有视图，需以 `qbit_admin` 登录，或由其成员先执行 `SET ROLE qbit_admin` 再执行 DDL；当前脚本不再更改 owner。

## Review Focus

- 同一 `trade_id` 的 `update_time` 不同：必须只选择更新时间最新的记录。
- 最新时间相同：必须通过 `create_time`、`dt`、`id` 得到稳定且唯一的顺序。
- `delete_time` 非空：去重候选集排除已删除交易记录。
- 没有匹配交易记录：保留原 `LEFT JOIN` 语义，不丢失转账行。
- 余额表若对同一个 `balance_id` 有多条匹配，仍可能造成 transfer `id` 重复；本次排序只解决交易表放大。

---

### Task 1: 按 trade_id 取最新交易记录

**Files:**
- Modify: `flink/ods/table-scripts/adbpg_mv_crypto_blockchain_transfers.sql`

**Interfaces:**
- Consumes: `ods.ods_crypto_assets_transactions` 字段 `trade_id, source_address, destination_address, transaction_hash, create_time, platform, update_time, dt, id, delete_time`。
- Produces: 仍以 `trade_id` 关联的一行交易子查询，供物化视图投影地址、交易哈希、第三方时间及平台。

- [x] 在创建语句前加入 `DROP MATERIALIZED VIEW IF EXISTS`，不使用 `CASCADE`。
- [x] 将原交易表 `LEFT JOIN` 替换为 `trade_id` 分区排名子查询，使用 Global Constraints 中的排序键，仅保留 `rn = 1` 且 `delete_time IS NULL` 的记录。
- [x] 检查目标视图其他字段、过滤条件和分布键未改变，移除不受支持的唯一索引 DDL，并检查 `git diff --check`。
- [x] 将目标 SQL 文件头 `Updated Time` 更新为 `YYYY-MM-DD HH:mm:ss` 格式。

**验证边界：** 本任务只修改和静态检查仓库 SQL；增量物化视图语法与输出需在目标 ADB PostgreSQL 实例由用户/DBA 验证。
