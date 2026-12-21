# Sprint 22 阶段 2：总览页（Overview）执行计划与开发记录

- Created Time: 2026-12-20 11:07:00
- Updated Time: 2026-12-20 11:30:00
- 对应方案：[销售收入与佣金看板整体开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E9%94%80%E5%94%AE%E6%94%B6%E5%85%A5%E4%B8%8E%E4%BD%A3%E9%87%91%E7%9C%8B%E6%9D%BF%E6%95%B4%E4%BD%93%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md)
- 目标仓库：`/Users/martinjiang/IdeaProjects/qbit-assets`（当前开发分支，未执行 commit/push，待 Code Review）

## 执行步骤与进度

- [x] Step 1：调研 1.0 `SaleCommissionController` / `SaleCommissionRealServiceImpl` 钱包与绩效复用方式、双数据源 `@DS("dw")` 切换机制及行级销售/部门权限校验
- [x] Step 2：新增总览页查询 DTO（1 个）与返回 VO（8 个），均配备完整类/字段级 Javadoc
- [x] Step 3：新增 V2 销售业绩只读 Mapper（3 个）及 XML（2 个），按环境路由数仓 `dw` 与默认数据源，查询 `dws.dws_sales_performance_summary_v2_p` 与 `dws.dws_sales_performance_detail_v2_p`
- [x] Step 4：实现 `SalesPerformanceOverviewService` / `SalesPerformanceOverviewServiceImpl`（复用 1.0 钱包与绩效服务，统一使用 `ExceptionCodeFactory.businessCode` 与既有 `CodeConstant` 错误码并逐处标注中文备注）
- [x] Step 5：新增 `SalesPerformanceOverviewController`（`/api/admin/sale/performance/v2/overview`，提供 `/wallet`、`/payout-forecast`、`/summary` 3 个接口）
- [x] Step 6：按要求跳过命令行编译，交由开发在 IDEA 编译与 Code Review

## 核心设计要点

1. **单人 vs 公司/部门防重复统计**：
   - `dws.dws_sales_performance_summary_v2_p` 将同一笔明细同时展开给 `sale_id` 与 `am_id`，因此 **单人查询** 直查 `summary_v2_p` 命中分区联合索引；**公司全量或部门多人查询** 直查 `detail_v2_p`（`sale_id IN (...) OR am_id IN (...)`），彻底避免同一客户因销售与 AM 同属一部门而被重复统计。
2. **三套口径视图一次返回**：
   - `POST /summary` 单次查出 `NON_API_RECEIVED` / `API_RECEIVABLE` / `API_RECEIVED` 三类原始事实，后端计算 API 回款成本分摊比例（封顶 `[0, 1]`）并一次性组装 `ALL`（应计总额）、`COLLECTED`（已回款部分）、`UNCOLLECTED`（未回款部分）3 组列表返回给前端无刷新秒切 Tab，同时返回收入回款率、次月 20 号逾期判定、预估金融机构成本及负毛利客户数。
3. **1.0 佣金钱包与下次预计发放复用**：
   - `POST /wallet` 独立暴露 V2 接口，底层调用 1.0 `SaleCommissionService#queryWallet` 并反算 `illustrativeCommissionRate = totalCommission ÷ totalGp`；
   - `POST /payout-forecast` 底层调用 1.0 `SaleCommissionService#queryPerformance` 取 `next_payout`，并结合 V2 当月未回款毛利按 `10%` 测算 `Pending collection` 潜在佣金。
4. **行级权限与错误码复用**：
   - 超级管理员/全局权限（财务/BI）支持公司全量、任意部门、任意销售查询；部门主管仅限权限内部门与下属；普通销售/AM 仅限本人，不传筛选条件时自动收口到自身可见范围。
   - 全部复用 1.0 既有 `CodeConstant` 错误码（`CODE_11010101009` 未登录、`CODE_11010101010` 月份早于起始月、`CODE_11010101011` 无部门/销售权限、`CODE_11010101012` / `CODE_11010101013` 月份格式/值无效），无需新增错误码配置。

## 变更文件清单（共 17 个新增文件）

### Mapper & XML（5 个）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/mapper/dws/SalesPerformanceV2Mapper.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/mapper/dws/DwsSalesPerformanceV2Mapper.java`（`@DS("dw")`）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/mapper/dws/DwsLocalSalesPerformanceV2Mapper.java`
- `qbit-core/src/main/resources/mapper/dws/DwsSalesPerformanceV2Mapper.xml`
- `qbit-core/src/main/resources/mapper/dws/DwsLocalSalesPerformanceV2Mapper.xml`

### DTO & VO（9 个）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/salesperformance/SalesPerformanceQueryDTO.java`（统一总览/趋势/客户共用查询 DTO）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceRawSummaryVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceOverviewWalletVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformancePayoutForecastVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceProductItemVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceViewBucketVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCollectionVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceManagementVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceOverviewSummaryVO.java`

### Service & Controller（3 个）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/salesperformance/SalesPerformanceOverviewService.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/salesperformance/SalesPerformanceOverviewServiceImpl.java`
- `qbit-core/src/main/java/com/qbit/admin/analysis/controller/reportform/v2/SalesPerformanceOverviewController.java`
