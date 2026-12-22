# NoKYC 风险表 ODS CDC 执行计划

**目标：** 将两张 NoKYC 风险源表全量初始化并实时同步到 ADBPG ODS。

**方案文档：** [NoKYC 风险表同步到 ODS 方案](../design-docs/2026-12-22-nokyc-risk-tables-ods-cdc-design.md)

## 步骤

1. [x] 检查源表 DDL 和仓库现有 CDC/ODS 作业模式。
2. [x] 确认两个目标表按 `id` 做主键且不做日期分区。
3. [x] 新建两张 ADBPG ODS 表 DDL。
4. [x] 新建覆盖两张源表的 Flink CDC SQL。
5. [x] 静态核对字段、主键、sink 目标名、slot 名和启动模式。
6. [x] 检查空白字符并更新 changelog。

## 安全边界

- 不连接源库或 ADBPG，不执行建表及 Flink 作业。
- 不执行 git commit 或 push。
- 发布前确认 `PG_TEST_*` secret 实际指向正确的 NoKYC 源库，且 CDC publication/复制权限可用。

## 进度

SQL 文件已创建，静态验证通过。未连接数据库或执行建表、部署。

## 验证结果

- [x] CDC SQL 包含两张表各自的 PostgreSQL CDC source 和 ADBPG upsert sink。
- [x] 两路 INSERT 在同一 `BEGIN STATEMENT SET` 中执行。
- [x] 两个 source 均配置 `initial` 启动模式，slot 名称互不相同。
- [x] 源字段与目标字段按列核对，DDL 主键均为 `id`。
- [x] Python 静态断言和空白字符检查通过。
- [x] 未连接数据库，未执行数据库变更。
