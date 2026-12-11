# QI Apple Pay 成本接入执行计划

> **实施方式：** 用户已选择直接在当前工作区实施。

**目标：** 将 2026-11 Apple Pay 月度净消费成本及季度活跃卡成本接入 QI DWS 特殊费用行，并为后续月份接通数据库成本来源。

**架构：** `flink/quantum-v2/qi/table-scripts/` 只保留 2026-11 Excel 的精简输入表和 INSERT。新增独立 ApplePay batch 作业：读取 11 月 staging、12 月起的 `apple_pay_cost_monthly` 和当前月份的 `apple_active_card_cost` 查询结果，直接以 `cost_fixed_fee + special_fee_type` upsert 到 QI DWS。现有 QI 日常 batch/CDC 和渠道固定费脚本保持不变；ApplePay 作业在 QI DWS CDC 后运行，以恢复 CDC 清理的特殊费用行。

**技术栈：** PostgreSQL DDL/INSERT、Flink SQL、现有 ADBPG batch/CDC 连接器。

**方案：** [QI Apple Pay 与季度活跃卡成本接入方案](../../qbit-assets/sprint-21/2026-12-10-qi-apple-cost-design.md)

## 全局约束

- 输入表沿用 QI DWS 字段名与类型：`id`、`report_date`、`account_id`、`version`、`remarks`、`create_time`、`update_time`、`delete_time`、`sale_id`、`am_id`、`cost_fixed_fee`、`special_fee_type`。
- `report_date` 采用月份首日；2026-11 使用 `2026-11-01`。
- 2026-11 Apple Pay 成本取 Excel 本月值与历史值之和；后续月份只取报告月份成本。
- 季度活跃卡成本按现有查询结果落行，无结果时不落行，不拆分季度金额。
- Excel 仅用于 2026-11 staging；2026-12 起 Apple Pay 月度成本和季度活跃卡成本由独立 ApplePay batch 直接读取来源并写入 DWS。
- `apple_active_card_cost` 查询没有报告月份，返回结果时记入作业运行时的当前月份；无结果时不生成成本行，不复制到历史月份。
- 特殊类型为 `APPLE_PAY_NET_CONSUMPTION_COST` 和 `APPLE_ACTIVE_CARD_COST`。
- Excel 的 `bd` 是姓名，不能当作 `sale_id`；销售和 AM 通过账户销售关系查询映射。“吴羽君”按用户指定的 `sale_id` `2edb03a1-06fa-43e1-8e36-48d144b093f6` 匹配。
- 销售姓名通过 `public."user".nickname` 映射 `id`；`bd = '未分配'` 或未唯一匹配时以 NULL `sale_id` 保留，不丢成本金额。“吴羽君”按用户明确指定的 ID 处理。
- 不运行数据库 DDL/INSERT，不部署作业，不提交或推送 Git。
- 按用户要求不新增或运行测试；仅做 SQL 静态审阅和差异检查。

## 重点检查项

- Excel 中 Apple Pay 本月/历史金额合并时，空值处理为 0，且 11 月不与 `apple_pay_cost_monthly` 重复计入。
- 账户销售关系在报告期间内缺失或多条时，INSERT 映射不能造成丢行或成本复制。
- 活跃卡来源查询没有账户结果时不得伪造零金额成本行。
- batch/CDC 重跑需通过确定性 `id + report_date` upsert 覆盖，不累计重复行。
- 现有用户指定 batch 文件不修改；ApplePay 作业写入的特殊费用只使用 `cost_fixed_fee`，不填写净消费/返现基数。

## 任务

### Task 1：新增 QI Apple 成本输入表和 2026-11 INSERT

**文件：**
- 新增 `flink/quantum-v2/qi/table-scripts/ods_qi_apple_cost_history.sql`
- 新增 `flink/quantum-v2/qi/table-scripts/insert_ods_qi_apple_cost_history_2026-11.sql`

**交付：**
- DDL 按目标 QI DWS 的字段类型和主键结构建立输入表，只保留方案确认的成本行字段与元数据。
- INSERT 使用 Excel 中 `account_id`、Apple Pay 本月/历史值及活跃卡成本；Apple Pay 合并后写一种类型，活跃卡有值才写对应类型。
- 通过 `public."user".nickname` 将 `bd` 映射为 `sale_id`，`am_id` 通过 QI 账户销售关系映射；姓名仅作核对信息，不落表。
- ID 按报告日期、账户、销售、AM、特殊费用类型生成确定性值。

**静态检查：** INSERT 列清单与 DDL 一致；检查重复逻辑键、未映射账户、空值金额处理和类型值。

### Task 2：新增独立 ApplePay 成本 batch

**文件：**
- 新增 `flink/quantum-v2/qi/batch/dws_online_qi_apple_pay_cost_v2-batch-sql.sql`

**交付：**
- 独立作业读取 2026-11 Excel staging、2026-12 起 Apple Pay 月度来源，以及当前月份的季度活跃卡查询结果。
- 独立作业支持 `start_time` / `end_time` 参数，日期格式为 `YYYY-MM-DD`（例如 `2026-12-01`），左闭右开，并按参数覆盖的月份过滤历史、月度和当前月活跃卡来源。
- JDBC 查询不再使用相关 `LATERAL` 去选销售关系，改为 `LEFT JOIN + ROW_NUMBER`，规避 ADBPG 报 `bad levelsup for CTE`。
- 作业使用稳定 `id + report_date` 和 DWS upsert 写入特殊成本行；季度活跃卡结果只落当前月份。
- 现有 QI 日常 batch/CDC 不修改；CDC 执行后运行 ApplePay 作业，写回被 CDC 清理的特殊费用行。

**静态检查：** 独立 ApplePay 作业的 sink 列与目标字段一致；特殊行 ID 具备重跑稳定性。

### Task 3：更新成本明细展示

**文件：**
- 按实际输出修改 `online/check/v2/查询_QI当月成本明细.sql`
- 按实际输出修改 `online/check/v2/查询_QI当月成本明细_销售维度.sql`
- 修改 `online/check/v2/query_qi_card_cost_detail_v2.sql` 和 `online/check/v2/query_qi_card_cost_detail_v3.sql`

**交付：**
- 成本明细分别输出 Apple Pay 月度净消费成本和季度活跃卡成本，不将它们合并进渠道固定费。

**静态检查：** 所有新增类型都进入专用成本展示；按用户要求，现有渠道固定费脚本保持不变。

### Task 4：更新执行计划与交付记录

**文件：**
- 更新本计划步骤状态。
- 上线前只保留发布日志待办；本地文件修改不标记为已上线。

**静态检查：** 查看 `git diff --check` 和完整差异；确认只修改计划范围内文件，未运行 SQL 作业或数据库写入。

## 进度

- [x] 方案获用户确认。
- [x] 按用户指定路径确定输入表与 INSERT SQL 的目录。
- [x] 完成输入表 DDL 与 2026-11 Excel INSERT；移除 2026-12 staging INSERT。
- [x] 新增独立 ApplePay batch，直接读取月度 Apple Pay / 当前季度活跃卡来源并 upsert 特殊费用行。
- [x] 保持现有 QI 日常 batch/CDC 和渠道固定费 batch/CDC 文件不变；四份成本明细展示两项 Apple 特殊成本。
- [x] 完成独立 ApplePay batch 的静态检查并同步设计文档；现有四个日常 batch/CDC SQL 与 HEAD 一致。

**交付说明：** 11 月 INSERT 会按 `public."user".nickname` 唯一匹配；未匹配/未分配保留 NULL `sale_id`，不丢成本金额；“吴羽君”按用户指定 ID 匹配。独立 ApplePay 作业应在会清理特殊行的 QI DWS CDC 后运行。未运行数据库 DDL/INSERT、Flink 作业或测试，也未创建上线 changelog。
