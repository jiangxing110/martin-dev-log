# NoKYC 风险表同步到 ODS 方案

## 摘要

在 `flink/ods/` 增加两个独立的 Flink PostgreSQL CDC 作业和两个独立的 JDBC batch 作业，分别同步源库 `public.risk_name_list` 和 `public.risk_no_kyc_alert_suppression` 到 ADBPG ODS。目标表分别使用源表 `id` 作为主键，不做日期分区，保留毫秒时间戳和 JSONB 原始值。

## 背景

`flink/ods/nokyc` 提供了两张 NoKYC 风险相关源表的 PostgreSQL DDL。仓库已有 PostgreSQL CDC 到 ADBPG ODS 的作业模式，可沿用 `postgres-cdc` 源和 `adbpg` sink。

## 目标

- 全量初始化并持续同步两张源表。
- 为两张源表分别提供可单独运行的 JDBC batch 全量读取作业。
- 以源表主键 `id` 完成 ODS upsert，并同步源端删除。
- 保留源表字段及其语义，不附加日期分区字段。
- 为 ODS 表补充必要的列注释，便于后续消费。

## 范围与约束

- 新增两份 ADBPG ODS 建表 DDL，以及两个独立的 Flink SQL CDC 作业，每个作业只同步一张表。
- 源 schema 和表名按现有 DDL 使用 `public.risk_name_list`、`public.risk_no_kyc_alert_suppression`。
- 源连接数据库为 `qbitpay_prod_decision`，host、port、user、password 使用 `PG_DECISION_PROD_HOST`、`PG_DECISION_PROD_PORT`、`PG_DECISION_PROD_USER`、`PG_DECISION_PROD_PASSWORD` secret。目标端继续使用 `ADB_PG_*`。部署前需确认 source secrets 已配置，并确认源库已启用 `pgoutput` publication 和复制权限。
- `risk_name_list.ext` 在 Flink 和 ODS 中按字符串保存 JSON 文本，毫秒时间戳字段按 `BIGINT` 原样保留。
- 两张目标表不分区。源表时间字段是毫秒整数，且表数据会更新，不适合直接套用按创建日期分区的现有交易表模式。
- source 主键和 ODS 主键均为 `id`。免打扰表的 `(account_id, list_item_id)` 唯一约束属于源端业务约束，不作为 ODS 主键。
- 执行 DDL、发布 Flink 作业、数据库连接或回灌不在本地改动范围内。

## 文件设计

- `flink/ods/table-scripts/ods_risk_name_list_ddl.sql`
- `flink/ods/table-scripts/ods_risk_no_kyc_alert_suppression_ddl.sql`
- `flink/ods/ods_online_risk_name_list-cdc-sql.sql`
- `flink/ods/ods_online_risk_no_kyc_alert_suppression-cdc-sql.sql`
- `flink/ods/batch/ods_online_risk_name_list-batch-sql.sql`
- `flink/ods/batch/ods_online_risk_no_kyc_alert_suppression-batch-sql.sql`

每个 Flink 作业启动时执行对应源表的初始快照，之后捕获 INSERT、UPDATE 和 DELETE。两个 sink 均启用 `writeMode = upsert` 并声明 `id` 主键，以便通过主键应用变更。两个作业使用不同的 replication slot，可独立部署和运维。

Batch 作业按需或周期运行，通过 JDBC 全量读取源表并按 `id` upsert 到 ODS。由于 upsert 不会清除源端已删除且仍留在 ODS 的行，精确全量重建前需要先清空对应 ODS 表；日常删除同步由 CDC 作业负责。Batch 与 CDC 同时运行时应避免在全量读取期间并发修改目标表，首次上线优先使用 CDC 自带的 initial 快照。

## 验收标准

- 两张 ODS DDL 的列与源表字段对应，主键均为 `id`。
- 每个 Flink 作业含一张表的 CDC source、ADBPG sink 和 INSERT 查询。
- 每个 batch SQL 含一张表的 JDBC source、ADBPG sink 和 INSERT 查询。
- CDC startup mode 为 `initial`，两个作业使用不同的 replication slot 名称。
- 字段类型、列顺序和目标表名一致，`git diff --check` 通过。
- 不连接数据库，不创建线上表或提交/推送 Git。

## 评审状态

用户已要求完成该同步作业，按此方案实施。本地只准备 SQL 和配套文档，部署由后续发布流程执行。
