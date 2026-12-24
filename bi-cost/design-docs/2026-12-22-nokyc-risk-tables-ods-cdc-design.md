# NoKYC 风险表 T+1 同步到 ODS 方案

## 摘要

为 `public.risk_name_list` 和 `public.risk_no_kyc_alert_suppression` 配置 T+1 JDBC 增量同步到 ADBPG ODS。目标表分别以源表 `id` 为主键，不做日期分区，保留毫秒时间戳和 JSONB 原始值。两个 `*-cdc-sql.sql` 文件名按现有用户习惯保留，内容使用每日 JDBC batch，不再依赖 PostgreSQL WAL/replication slot。

## 背景

`flink/ods/nokyc` 提供了两张 NoKYC 风险相关源表的 PostgreSQL DDL。用户希望按 T+1 增量方式同步，因此作业使用 JDBC 批读和 ADBPG upsert sink。

## 目标

- 为两张源表分别提供可单独调度的 T+1 JDBC 增量作业。
- 以源表主键 `id` 完成 ODS upsert。
- 变更窗口从 Asia/Shanghai 昨日零点开始，到作业运行时刻结束。
- 保留源表字段及其语义，不附加日期分区字段。
- 为 ODS 表补充必要的列注释，便于后续消费。

## 范围与约束

- 新增两份 ADBPG ODS 建表 DDL，以及两个独立的 T+1 JDBC 增量 SQL，每个作业只同步一张表。
- 源 schema 和表名按现有 DDL 使用 `public.risk_name_list`、`public.risk_no_kyc_alert_suppression`。
- 源连接数据库为 `qbitpay_prod_decision`，host、port、user、password 使用 `PG_DECISION_PROD_HOST`、`PG_DECISION_PROD_PORT`、`PG_DECISION_PROD_USER`、`PG_DECISION_PROD_PASSWORD` secret。目标端继续使用 `ADB_PG_*`。部署前需确认 source secrets 已配置。
- `risk_name_list.ext` 在 Flink 和 ODS 中按字符串保存 JSON 文本，毫秒时间戳字段按 `BIGINT` 原样保留。
- 两张目标表不分区。源表时间字段是毫秒整数，且表数据会更新，不适合直接套用按创建日期分区的现有交易表模式。
- source 主键和 ODS 主键均为 `id`。免打扰表的 `(account_id, list_item_id)` 唯一约束属于源端业务约束，不作为 ODS 主键。
- 名单表使用 `updated_at` 毫秒时间戳过滤昨天零点至运行时刻的变更。
- 免打扰表没有 `updated_at`，按 `operated_at` 过滤新增记录。后续解除或其他字段更新不会因 `released_at` 进入 T+1 增量窗口。
- T+1 upsert 不处理源端物理删除。源表使用软删除状态时，状态字段会按更新时间同步。
- 执行 DDL、发布 Flink 作业、数据库连接或回灌不在本地改动范围内。

## 文件设计

- `flink/ods/table-scripts/ods_risk_name_list_ddl.sql`
- `flink/ods/table-scripts/ods_risk_no_kyc_alert_suppression_ddl.sql`
- `flink/ods/ods_online_risk_name_list-cdc-sql.sql`
- `flink/ods/ods_online_risk_no_kyc_alert_suppression-cdc-sql.sql`
- `flink/ods/batch/ods_online_risk_name_list-batch-sql.sql`
- `flink/ods/batch/ods_online_risk_no_kyc_alert_suppression-batch-sql.sql`

T+1 SQL 从 Asia/Shanghai 昨日零点（含）读取到作业运行时刻（不含），再按 `id` upsert。若作业正好在零点运行，窗口覆盖昨天整天；若零点后启动，则还覆盖当天已发生的变更。免打扰表按操作时间筛选，后续解除更新不会进入此增量窗口。物理删除不会通过增量 upsert 传播。

仓库另保留两份 `flink/ods/batch/` 全量 batch SQL，用于按需补数或全量 upsert。它们不是 T+1 增量作业。

## 验收标准

- 两张 ODS DDL 的列与源表字段对应，主键均为 `id`。
- 两个 T+1 SQL 均使用一张表的 JDBC source、ADBPG sink 和 INSERT 查询。
- 名单表筛选昨天零点至运行时刻的 `updated_at`，免打扰表筛选相同窗口的 `operated_at`。
- T+1 窗口按 Asia/Shanghai 昨日零点和作业当前时刻的 epoch 毫秒边界计算，兼容零点调度。
- 两份全量 batch SQL 仍可单独用于补数。
- 字段类型、列顺序和目标表名一致，`git diff --check` 通过。
- 不连接数据库，不创建线上表或提交/推送 Git。

## 评审状态

用户已要求完成该同步作业，按此方案实施。本地只准备 SQL 和配套文档，部署由后续发布流程执行。
