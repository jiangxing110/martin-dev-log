# Sprint 22 阶段 3：业务趋势页（Performance Trends）执行计划与开发记录

- Created Time: 2026-12-20 11:14:00
- Updated Time: 2026-12-20 11:41:00
- 对应方案：[销售收入与佣金看板整体开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E9%94%80%E5%94%AE%E6%94%B6%E5%85%A5%E4%B8%8E%E4%BD%A3%E9%87%91%E7%9C%8B%E6%9D%BF%E6%95%B4%E4%BD%93%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md)
- 目标仓库：`/Users/martinjiang/IdeaProjects/qbit-assets`（当前开发分支，未执行 commit/push，待 Code Review）

## 执行步骤与进度

- [x] Step 1：新增趋势指标枚举 `SalesPerformanceTrendMetricEnum`（`gp / r / e` 已就绪，5 项 TPV 指标预留）、趋势与排名 DTO/VO 及 `SalesOwnerRankExportBO`
- [x] Step 2：扩展 `SalesPerformanceV2Mapper` 及 `DwsSalesPerformanceV2Mapper.xml` / `DwsLocalSalesPerformanceV2Mapper.xml`，支持 2026-01 起近 12 个月月度聚合（单人查汇总表、公司/部门查明细表防重复）与销售负责人当月/上月排名聚合
- [x] Step 3：新增 `ExportEnum.SALES_OWNER_RANK` 与 `SalesOwnerRankExportHandler`（复用 `AbstractReportHandler` + `ExportService`）
- [x] Step 4：实现 `SalesPerformanceTrendsService` / `SalesPerformanceTrendsServiceImpl` 与 `SalesPerformanceTrendsController`（`/api/admin/sale/performance/v2/trends`：`/chart`、`/owner-rank`、`/owner-rank/export`）
- [x] Step 5：按要求跳过命令行编译，交由开发在 IDEA 编译与 Code Review

## 核心设计要点

1. **趋势图时间轴、全 8 项指标一次返回与多线对比**：
   - 固定以 `settlementMonth` 为截止月，最多向前追溯 12 个自然月且不早于 `2026-01`，空数据月份自动补 0 保证折线连续。
   - `POST /chart` 通过 `SalesPerformanceTrendSeriesVO` 一次性返回全部 8 个指标的 `List<TrendVO>`（`gp / r / e` 接入 V2 真实数据；`spend / crypto / payin / payout / physical` 5 项 TPV 指标在阶段 5 接入底表前返回 0 占位并标 `tpvPending = true`），前端切换指标下拉框无需二次请求。
   - 同步支持 `company`（单线）、`team`（按团队多线对比）与 `owner`（按销售负责人多线对比）。
2. **销售负责人业绩排名与动态部门回填**：
   - 一次查询 `dws.dws_sales_performance_summary_v2_p` 当月与上月数据，按本期毛利润倒序排列，计算毛利环比、综合毛利率与未回款毛利（按 API 未回款收入占比分摊成本）。
   - 遵循 `CommonBasePage + IPage` 分页规范；销售姓名与所属团队动态回填自当前组织架构，不依赖历史冗余 `department_id`。
3. **异步导出与权限/错误码复用**：
   - 注册 `ExportEnum.SALES_OWNER_RANK`，导出模型置于 `domain.bo.salesperformance.SalesOwnerRankExportBO`，复用 `AbstractReportHandler` + `ExportService`。
   - 复用既有 `CodeConstant`（`CODE_11010100522`、`CODE_11010101009` ~ `CODE_11010101013`），无需新增错误码配置。
4. **环比（MoM）默认口径与待产品经理确认项**：
   - 当前按 `(本期应计整月 - 上期应计整月) ÷ 上期应计整月` 计算（4 位小数），当 `上期 <= 0` 时返回 `null`；上期为负/为 0 及进行中当月环比边界已同步写入总体方案第四节，待与产品经理确认后按需微调。

## 变更文件清单（共 13 个新增文件 + 4 处增量）

### Enum、DTO、VO & BO（9 个新增）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/enums/salesperformance/SalesPerformanceTrendMetricEnum.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/salesperformance/SalesPerformanceQueryDTO.java`（复用总览/趋势/客户统一查询 DTO）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceMonthlyRawVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceOwnerRawVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceTrendSeriesVO.java`（单条曲线一次性返回全部 8 项指标 `List<SaleTrendVO>`）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceTrendsChartVO.java`（含 `List<SalesPerformanceTrendSeriesVO> series`）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/salesperformance/SalesPerformanceOwnerRankVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/bo/salesperformance/SalesOwnerRankExportBO.java`

### Service、ExportHandler & Controller（4 个新增）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/salesperformance/SalesPerformanceTrendsService.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/salesperformance/SalesPerformanceTrendsServiceImpl.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/salesperformance/SalesOwnerRankExportHandler.java`
- `qbit-core/src/main/java/com/qbit/admin/analysis/controller/reportform/v2/SalesPerformanceTrendsController.java`

### 增量修改（4 处）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/mapper/dws/SalesPerformanceV2Mapper.java`（新增 3 个月度趋势与销售排名查询方法）
- `qbit-core/src/main/resources/mapper/dws/DwsSalesPerformanceV2Mapper.xml`
- `qbit-core/src/main/resources/mapper/dws/DwsLocalSalesPerformanceV2Mapper.xml`
- `qbit-core/src/main/java/com/qbit/common_all/assets/enums/ExportEnum.java`（新增 `SALES_OWNER_RANK`）
