# 量子卡交易宽表统一稳定源表方案

## 目标

避免两小时增量回刷作业固定读取 `qbit_card_transaction_2026q3`，导致季度切换后无法同步当前交易。两份 SQL 的交易事实来源统一使用 `public."qbit_card_transaction"`。

## 范围

- 检查并修改 `flink/quantum-v2/qbit-card-transaction-widetable/cdc/dwm_online_qbit_card_transaction_widetable-2h-window-batch-cdc-sql.sql` 中交易 Source 及所有依赖交易筛选的子查询，将季度表名统一为稳定表名。
- 检查 `flink/quantum-v2/qbit-card-transaction-widetable/batch/dwm_online_qbit_card_transaction_widetable-batch-sql.sql`；该文件当前已使用 `public."qbit_card_transaction"`，保留其 `${start_time}`、`${end_time}` 左闭右开窗口，不改为运行时动态窗口。
- 将回刷脚本头部口径更新为稳定源表，并注明每小时调度由平台任务配置负责；SQL 本身仍读取执行时刻前两小时。
- 不修改数据库连接凭证、维度逻辑、目标表结构、写入列和字段口径；不部署任务。

## 选择方案

采用稳定源表方案：回刷脚本中所有 `public."qbit_card_transaction_2026q3"` 引用统一改为 `public."qbit_card_transaction"`。批处理脚本已使用稳定表，只需确认并保留其参数化时间窗口。季度表动态拼接或建立联合视图作为备选；当前仓库的批处理脚本已表明稳定表是现有做法，继续使用它改动更少。

## 前置假设与风险

- `public."qbit_card_transaction"` 在回刷脚本现有连接所指向的数据库中可查询，并覆盖需要同步的当前交易。批处理脚本已使用该表，但回刷脚本的交易 Source 与维度子查询使用不同连接配置，需分别确认该表在两个连接目标上均存在且数据口径一致。
- 平台任务需另行配置为每小时触发；本地 SQL 文件不能控制平台调度频率。
- `CURRENT_TIMESTAMP` 窗口随任务实际执行时刻滚动。晚于整点运行时，窗口也随之偏移；本次不把它改为整点固定窗口。
- 本地静态检查只能确认季度表引用已清除、稳定表引用一致和批处理参数窗口未变，不能证明远端连接可查或运行结果已写入。

## 验收

- 两小时回刷脚本不再引用 `qbit_card_transaction_2026q3`；交易 Source 及其 `EXISTS` / 销售关系查询统一使用 `public."qbit_card_transaction"`。
- 批处理脚本继续按 `${start_time}`、`${end_time}` 读取稳定源表，且所有相关维度筛选使用同一交易表。
- 文档明确平台每小时调度是外部配置；保留本地改动，不部署、不提交、不推送。
