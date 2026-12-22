# NoKYC 风险表同步到 ODS 方案

## 摘要

在 `flink/ods/` 增加一个 Flink PostgreSQL CDC 作业，将源库 `public.risk_name_list` 和 `public.risk_no_kyc_alert_suppression` 以全量初始化加实时增量的方式同步到 ADBPG ODS。目标表分别使用源表 `id` 作为主键，不做日期分区，保留毫秒时间戳和 JSONB 原始值。

## 背景

`flink/ods/nokyc` 提供了两张 NoKYC 风险相关源表的 PostgreSQL DDL。仓库已有 PostgreSQL CDC 到 ADBPG ODS 的作业模式，可沿用 `postgres-cdc` 源和 `adbpg` sink。

## 目标

- 全量初始化并持续同步两张源表。
- 以源表主键 `id` 完成 ODS upsert，并同步源端删除。
- 保留源表字段及其语义，不附加日期分区字段。
- 为 ODS 表补充必要的列注释，便于后续消费。

## 范围与约束

- 新增两份 ADBPG ODS 建表 DDL，以及一个包含两组 CDC source/sink 的 Flink SQL 作业。
- 源 schema 和表名按现有 DDL 使用 `public.risk_name_list`、`public.risk_no_kyc_alert_suppression`。
- 复用仓库已有 `PG_TEST_*` 与 `ADB_PG_*` secret 参数约定。部署前需将源连接 secret 指向实际承载 NoKYC 表的库，并确认该库已启用 `pgoutput` publication 和复制权限。
- `risk_name_list.ext` 在 Flink 和 ODS 中按字符串保存 JSON 文本，毫秒时间戳字段按 `BIGINT` 原样保留。
- 两张目标表不分区。源表时间字段是毫秒整数，且表数据会更新，不适合直接套用按创建日期分区的现有交易表模式。
- source 主键和 ODS 主键均为 `id`。免打扰表的 `(account_id, list_item_id)` 唯一约束属于源端业务约束，不作为 ODS 主键。
- 执行 DDL、发布 Flink 作业、数据库连接或回灌不在本地改动范围内。

## 文件设计

- `flink/ods/table-scripts/ods_risk_name_list_ddl.sql`
- `flink/ods/table-scripts/ods_risk_no_kyc_alert_suppression_ddl.sql`
- `flink/ods/ods_online_nokyc_risk_tables-cdc-sql.sql`

Flink 作业启动时执行初始快照，之后捕获 INSERT、UPDATE 和 DELETE。两个 sink 均启用 `writeMode = upsert` 并声明 `id` 主键，以便通过主键应用变更。

## 验收标准

- 两张 ODS DDL 的列与源表字段对应，主键均为 `id`。
- Flink 作业含两张表各自独立的 CDC source、ADBPG sink 和 INSERT 查询。
- CDC startup mode 为 `initial`，并为两张源表设置不同的 replication slot 名称。
- 字段类型、列顺序和目标表名一致，`git diff --check` 通过。
- 不连接数据库，不创建线上表或提交/推送 Git。

## 评审状态

用户已要求完成该同步作业，按此方案实施。本地只准备 SQL 和配套文档，部署由后续发布流程执行。
