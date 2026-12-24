# Sprint 22 阶段 5：业务经营指标（TPV）清洗与看板接入开发记录

- Created Time: 2026-12-24 21:09:00
- Updated Time: 2026-12-24 21:18:00
- 对应方案：[业务经营指标清洗与看板接入开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E4%B8%9A%E5%8A%A1%E7%BB%8F%E8%90%A5%E6%8C%87%E6%A0%87%E6%B8%85%E6%B4%97%E4%B8%8E%E7%9C%8B%E6%9D%BF%E6%8E%A5%E5%85%A5%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md)
- 目标仓库：`/Users/martinjiang/IdeaProjects/qbit-assets`（当前开发分支，未执行 commit/push，按要求不编译，待 IDEA 联调与 Code Review）

## 执行步骤与进度

- [x] Step 1：制定单表日粒度业务经营指标清洗方案（`dws.dws_sales_business_metric_daily_p`，精确到 `report_date`，统一收口至 `root_account_id`）
- [x] Step 2：生成建表 DDL、`cdc/`（昨日窗口 + 量子卡 `Pending -> Closed / Failed` 自动回溯 0 值原地覆盖）及 `batch/`（指定区间左闭右开回刷）3 个 SQL 脚本
- [x] Step 3：新增 3 个 TPV 业务量 VO，扩展单一 `@DS("dw")` `DwsSalesPerformanceV2Mapper` 与 XML（新增 3 条按日表聚合查询 SQL）
- [x] Step 4：接入业务趋势页 `POST /api/admin/sale/performance/v2/trends/chart` 的 5 项 TPV 曲线（支持 `company / team / owner` 多线对比，移除过渡字段 `tpvPending`）
- [x] Step 5：接入总览页 `POST /api/admin/sale/performance/v2/overview/business-metrics` 与客户 360 详情页 `POST /api/admin/sale/performance/v2/customers/detail` 底部 4 张业务量卡（复用 `SalesPerformanceSupport#assembleBusinessMetrics` 公共组装器，含 `OnRamp / OffRamp` 环比，实体卡按材质分项 + 已订购单独统计且不做环比，移除过渡字段 `tpvPending`）
- [x] Step 6：同步更新前后端联调文档与 Postman 自测文档

## 变更文件清单

### 数仓 SQL 脚本（3 个新增）
- `sale-report2.0/sql/table-scripts/dws_sales_business_metric_daily_p.sql`
- `sale-report2.0/sql/cdc/dws_online_sales_business_metric-cdc-sql.sql`
- `sale-report2.0/sql/batch/dws_online_sales_business_metric-batch-sql.sql`

### 后端新增 VO（3 个）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceBusinessMetricMonthlyRawVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerBusinessMetricRawVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerBusinessMetricsVO.java`

### 后端增量修改（7 个）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/mapper/dws/DwsSalesPerformanceV2Mapper.java`（新增 `selectBusinessMetricMonthlyRaw`、`selectOwnerBusinessMetricMonthlyRaw`、`selectCustomerBusinessMetricsRaw`）
- `qbit-core/src/main/resources/mapper/dws/DwsSalesPerformanceV2Mapper.xml`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceTrendsChartVO.java`（移除过渡字段 `tpvPending`）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceTrendSeriesVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/salesperformance/SalesPerformanceTrendsServiceImpl.java`（全 3 种对比模式接入 5 项 TPV 真实数据）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerDetailVO.java`（新增 `businessMetrics`，移除过渡字段 `tpvPending`）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/salesperformance/SalesPerformanceCustomerServiceImpl.java`（组装客户 360 底部 4 张业务量卡）
