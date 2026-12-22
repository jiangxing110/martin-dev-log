# NoKYC 风险表 ODS CDC

## 变更内容

- 新增 `ods_risk_name_list` 和 `ods_risk_no_kyc_alert_suppression` 的 ADBPG ODS 建表脚本。
- 新增 Flink CDC SQL，采用全量初始化和实时增量同步两张源表。
- 补充设计文档和执行计划。

## 发布说明

- 需先在 ADBPG 执行两份 ODS DDL，再部署 Flink CDC 作业。
- 部署前确认源库连接 secret、PostgreSQL publication、复制权限和 replication slot 配置。
- 本次仅新增本地脚本，未执行数据库变更或部署作业。
