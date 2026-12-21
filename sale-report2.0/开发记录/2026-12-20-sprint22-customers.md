# Sprint 22 阶段 4：客户页（Customers）执行计划与开发记录

- Created Time: 2026-12-20 11:18:00
- Updated Time: 2026-12-20 11:34:00
- 对应方案：[销售收入与佣金看板整体开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E9%94%80%E5%94%AE%E6%94%B6%E5%85%A5%E4%B8%8E%E4%BD%A3%E9%87%91%E7%9C%8B%E6%9D%BF%E6%95%B4%E4%BD%93%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md)
- 目标仓库：`/Users/martinjiang/IdeaProjects/qbit-assets`（当前开发分支，未执行 commit/push，待 Code Review）

## 执行步骤与进度

- [x] Step 1：新增客户页 DTO（3 个）、VO（6 个）与异步导出 BO（`SalesCustomerPortfolioExportBO`）
- [x] Step 2：扩展 `SalesPerformanceV2Mapper` 及 `DwsSalesPerformanceV2Mapper.xml` / `DwsLocalSalesPerformanceV2Mapper.xml`，支持客户组合当月/上月聚合、批量近 6 个月毛利缩略图聚合、客户 360 详情（近 12 个月趋势 + 产品贡献 + YTD）
- [x] Step 3：新增 `ExportEnum.SALES_CUSTOMER_PORTFOLIO` 与 `SalesCustomerPortfolioExportHandler`
- [x] Step 4：实现 `SalesPerformanceCustomerService` / `SalesPerformanceCustomerServiceImpl` 与 `SalesPerformanceCustomerController`（`/api/admin/sale/performance/v2/customers`：`/page`、`/export`、`/sparklines`、`/detail`）
- [x] Step 5：按要求跳过命令行编译，交由开发在 IDEA 编译与 Code Review

## 核心设计要点

1. **客户组合分页 + 顶部统计卡合并返回**：
   - `POST /page` 一次查出 `dws.dws_sales_performance_detail_v2_p` 当月与上月明细，合并返回顶部汇总统计（总活跃客户数、总毛利、增长/下降/负毛利/逾期客户数）与标准 `IPage<SalesPerformanceCustomerItemVO>`（默认 20 条/页）。
   - 支持 `filterType`（`ALL / GROWING / DECLINING / NEGATIVE_GP / OVERDUE`）与 `keyword`（匹配客户 ID、实名中文/英文名、`displayId`）；通过 `IAccount` 复用 `AccountService#relation` 批量回填客户账户。
2. **批量毛利趋势缩略图防 N+1**：
   - `POST /sparklines` 接收当前页 `rootAccountIds`（最多 100 个），单条 SQL 批量拉取近 6 个月（不早于 `2026-01`）应计毛利，空月份自动补 0。
3. **客户 360 详情与 TPV 预留**：
   - `POST /detail` 单条 SQL 拉取单客户近 12 个月多产品聚合行，组装本期/上期/YTD 毛利、毛利环比、近 12 月毛利趋势、当期产品贡献明细表及回款/20 号逾期状态；同时返回 `unbilledUnsupported = true` 与 `tpvPending = true`（底部四张业务量卡待阶段 5 接入 TPV 底表）。
4. **异步导出与权限/错误码复用**：
   - 注册 `ExportEnum.SALES_CUSTOMER_PORTFOLIO`，导出模型置于 `domain.bo.salesperformance.SalesCustomerPortfolioExportBO`，复用 `AbstractReportHandler` + `ExportService`。
   - 全部复用既有 `CodeConstant`（`CODE_11010101009` ~ `CODE_11010101013`），无需新增错误码配置。
5. **环比（MoM）默认口径与待产品经理确认项**：
   - 客户组合列表、客户 360 详情的毛利环比及 `GROWING / DECLINING` 筛选当前按 `(本期应计整月 - 上期应计整月) ÷ 上期应计整月` 计算，`上期 <= 0` 返回 `null`；上期为负/为 0 归类及进行中当月环比边界已同步写入总体方案第四节，待与产品经理确认。

## 变更文件清单（共 14 个新增文件 + 4 处增量）

### DTO、VO & BO（10 个新增）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/salesperformance/SalesPerformanceQueryDTO.java`（复用总览/趋势/客户统一查询 DTO）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerRawVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerMonthlyRawVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerItemVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerPageVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerSparklineVO.java`（趋势点列表复用既有 `List<TrendVO>`）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceCustomerDetailVO.java`（近 12 个月趋势复用既有 `List<TrendVO>`）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/bo/salesperformance/SalesCustomerPortfolioExportBO.java`

### Service、ExportHandler & Controller（4 个新增）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/salesperformance/SalesPerformanceCustomerService.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/salesperformance/SalesPerformanceCustomerServiceImpl.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/salesperformance/SalesCustomerPortfolioExportHandler.java`
- `qbit-core/src/main/java/com/qbit/admin/analysis/controller/reportform/v2/SalesPerformanceCustomerController.java`

### 增量修改（4 处）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/mapper/dws/SalesPerformanceV2Mapper.java`（新增 3 个客户组合/缩略图/360 详情查询方法）
- `qbit-core/src/main/resources/mapper/dws/DwsSalesPerformanceV2Mapper.xml`
- `qbit-core/src/main/resources/mapper/dws/DwsLocalSalesPerformanceV2Mapper.xml`
- `qbit-core/src/main/java/com/qbit/common_all/assets/enums/ExportEnum.java`（新增 `SALES_CUSTOMER_PORTFOLIO`）
