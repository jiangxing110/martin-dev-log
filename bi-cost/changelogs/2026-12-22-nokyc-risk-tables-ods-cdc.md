# NoKYC 风险表 ODS CDC

## 变更内容

- 新增 `ods_risk_name_list` 和 `ods_risk_no_kyc_alert_suppression` 的 ADBPG ODS 建表脚本。
- 将两个 `*-cdc-sql.sql` 改为每日 T+1 JDBC 增量同步，不再读取 PostgreSQL WAL。
- `risk_name_list` 按 `updated_at` 筛选，免打扰表按 `operated_at` 筛选新增记录。
- 两张表的窗口上界调整为作业运行时刻，零点执行时完整覆盖昨天。
- 新增两个独立的 JDBC batch SQL，分别全量读取一张源表并按主键 upsert 到 ODS。
- 补充设计文档和执行计划。

## 发布说明

- 需先在 ADBPG 执行两份 ODS DDL，再部署两个 T+1 增量作业并在调度平台配置每日执行。
- 源库连接使用 `PG_DECISION_PROD_*` secret 引用，数据库为 `qbitpay_prod_decision`。
- batch 作业只 upsert，不删除 ODS 中源端已删除的记录。精确全量重建前需先清空目标表。
- 本次仅新增本地脚本，未执行数据库变更或部署作业。
