# Crypto Blockchain Transfers 物化视图去重方案

## 目标

修复 `ods.view_crypto_assets_blockchain_transfers` 重建及 Safeheron 读取问题。已发现两个独立问题：某个 `trade_id` 在交易表匹配两行，会放大同一转账的输出；此外，ADBPG IMV 不支持对该视图创建唯一索引。新定义按 `trade_id` 取最新有效交易，并移除唯一索引 DDL。

## 范围

- 修改 `flink/ods/table-scripts/adbpg_mv_crypto_blockchain_transfers.sql` 中交易表关联。
- 在创建前删除同名旧物化视图，再创建新视图；使用 `IF EXISTS`，不使用 `CASCADE`。
- 每个 `trade_id` 仅选一条交易记录：按 `update_time DESC NULLS LAST`，再按 `create_time DESC NULLS LAST`、`dt DESC`、`id DESC` 做确定性排序。
- 保留物化视图的既有输出列、过滤条件和分布键；移除 ADBPG IMV 不支持的显式唯一索引。
- 不在 DDL 中变更对象所有者；新视图由执行 DDL 的数据库角色持有。
- 仅修改仓库脚本；不连接或操作线上数据库，不执行视图重建。

## 已选方案与备选

1. **交易记录按 trade_id 取最新一条（选定）**：在交易表子查询中使用 `ROW_NUMBER()`，过滤 `rn = 1` 后再关联。符合用户“取最新”的决定，保留物化视图所需的一行一转账结构。
2. **在上游清理重复交易记录**：从根源保证 `trade_id` 唯一，但会改变上游 ODS 数据治理，超出本次文件修改范围。
3. **保留显式唯一索引**：目标 ADBPG IMV 不支持唯一索引，执行时报错；移除该索引 DDL，并通过交易去重保证 `trade_id` 关联不会放大转账行。

## 约束与风险

- `update_time` 被定义为“最新”的主排序依据；需要检查同一 `trade_id` 的实际重复行，确认该业务口径合适。
- 用户提供的报错只定位到一个重复 ID。重建前仍需检查其他 `trade_id`，以及 `ods_balance.id` 关联是否也会放大行数。
- ADB PostgreSQL 实时物化视图对查询语法有限制；官方文档说明支持大部分窗口函数及 `FROM` 子查询。仍需在目标实例验证修改后的 DDL。
- 部署重建可能受视图依赖关系影响；由用户/DBA 在确认依赖和回滚方案后执行。
- 删除后若新视图创建失败，旧视图不会自动恢复；部署前需验证新定义，并安排可接受的维护窗口。
- 删除会移除旧视图的对象级授权。仓库未找到该视图的 `GRANT` 清单；部署前需查询并在重建后恢复所需权限。
- 新视图默认由执行 DDL 的当前角色持有。若必须由 `qbit_admin` 持有，需以 `qbit_admin` 登录，或由其成员先执行 `SET ROLE qbit_admin` 再创建；仅有成员身份不会自动转移所有权。

## 验收

- 每个 `trade_id` 只关联一条交易记录，避免该关联放大 transfer 行数。
- 报错中的 transfer ID 只关联到最新的一条有效交易记录。
- 物化视图的列、筛选逻辑和分布键保持兼容，DDL 不创建不受支持的唯一索引。
- 修改仅提交为本地工作区变更；数据库重建与 Safeheron 成本作业回刷由用户/DBA 执行。

## 未包含

- 更新 `online/table/ods/adbpg_mv_crypto_blockchain_transfers.sql` 的镜像 DDL。
- 修改 Safeheron 批处理作业、重建线上物化视图或回刷成本数据。
- 处理全量重复数据或改动其他上游表的唯一性约束。
