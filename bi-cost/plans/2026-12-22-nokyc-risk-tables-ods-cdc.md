# NoKYC 风险表 ODS T+1 增量执行计划

**目标：** 为两张 NoKYC 风险源表分别建立独立 T+1 JDBC 增量作业，同步到 ADBPG ODS。

**方案文档：** [NoKYC 风险表同步到 ODS 方案](../design-docs/2026-12-22-nokyc-risk-tables-ods-cdc-design.md)

## 步骤

1. [x] 检查源表 DDL 和仓库现有 CDC/ODS 作业模式。
2. [x] 确认两个目标表按 `id` 做主键且不做日期分区。
3. [x] 新建两张 ADBPG ODS 表 DDL。
4. [x] 为两张源表分别新建 T+1 JDBC 增量 SQL，并保留独立全量 batch SQL。
5. [x] 静态核对字段、主键、sink 目标名和日期窗口条件。
6. [x] 检查空白字符并更新 changelog。

## 安全边界

- 不连接源库或 ADBPG，不执行建表及 Flink 作业。
- 不执行 git commit 或 push。
- 发布前确认 `PG_DECISION_PROD_*` secrets 已配置，数据库为 `qbitpay_prod_decision`。

## 进度

SQL 文件已创建，静态验证通过。未连接数据库或执行建表、部署。

## 验证结果

- [x] 两个 T+1 SQL 均为 JDBC batch source 和 ADBPG upsert sink，可独立调度。
- [x] 名单表按 `updated_at`、免打扰表按 `operated_at` 过滤。
- [x] 日期窗口使用 Asia/Shanghai 昨日零点至作业运行时刻的 epoch 毫秒边界，兼容零点调度。
- [x] 每个 batch SQL 只包含一张表的 JDBC source 和 ADBPG upsert sink。
- [x] batch 作业头部说明 upsert 不会清除源端已删除记录，精确重建前需先清空目标表。
- [x] 源字段与目标字段按列核对，DDL 主键均为 `id`。
- [x] Python 静态断言和空白字符检查通过。
- [x] 未连接数据库，未执行数据库变更。
