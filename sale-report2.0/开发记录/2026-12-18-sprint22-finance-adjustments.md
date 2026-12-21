# Sprint 22 阶段 1：财务调整（Finance Adjustments）执行计划与开发记录

- Created Time: 2026-12-18 17:19:00
- Updated Time: 2026-12-20 11:49:00
- 对应方案：[销售收入与佣金看板整体开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E9%94%80%E5%94%AE%E6%94%B6%E5%85%A5%E4%B8%8E%E4%BD%A3%E9%87%91%E7%9C%8B%E6%9D%BF%E6%95%B4%E4%BD%93%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md)
- 目标仓库：`/Users/martinjiang/IdeaProjects/qbit-assets`（当前开发分支，未执行 commit/push，待 Code Review）

## 执行步骤与进度

- [x] Step 1：调研 `qbit-assets` 现有代码规范（含 `NaturalPersonBlacklistAdminController` 导入与异步导出模式、`AdminTopMerchantController` 分页模式及 `BaseV4` 基类）
- [x] Step 2：新增实体 `QbitFinanceAdjustment`（`extends BaseV4 implements Serializable`）、4 个枚举与 Mapper / XML（读写业务库 `public.qbit_finance_adjustment`，DDL 已补齐 `remarks` 列对齐 `BaseV4`）
- [x] Step 3：新增 6 个 DTO、6 个 VO 与 1 个导出 BO（`domain.bo.financeadjustment.FinanceAdjustmentExportBO`）
- [x] Step 4：实现 `FinanceAdjustmentService` / `FinanceAdjustmentServiceImpl` 与 `FinanceAdjustmentExportHandler`（注册 `ExportEnum.FINANCE_ADJUSTMENT`，统一使用 `ExceptionCodeFactory.businessCode` + `CodeConstant` `11010101061`~`11010101072`）
- [x] Step 5：新增 `FinanceAdjustmentController`（`/api/admin/sale/finance-adjustment`，8 个端点：`/page` 合并返回顶部汇总 + 标准 `IPage`、`GET /{id}`、`/create`、`/update`、`/imports/check` 文件与 OSS URL 双模式、`/imports/confirm`、`/export`）
- [x] Step 6：完成 Code Review 细节优化（去除 `Sales` 类名前缀、详情 ID 必填移入 DTO、全套类/方法/字段 Javadoc 与 33 处异常抛出点备注），按要求跳过命令行编译，交由开发在 IDEA 编译与评审

## Code Review 调整记录

1. **命名规范化**：去掉 `Sales` 前缀，统一命名为 `FinanceAdjustment*` 与 `ExportEnum.FINANCE_ADJUSTMENT`；导出行类重命名并迁移至 `domain.bo.financeadjustment.FinanceAdjustmentExportBO`。
2. **分页与顶部汇总合并**：`FinanceAdjustmentQueryDTO` 继承 `CommonBasePage`，`POST /page` 合并返回 `FinanceAdjustmentPageVO`（顶部 3 张影响汇总卡 `impact` + 标准 `IPage<FinanceAdjustmentVO> page`）。
3. **详情查询简化**：单主键详情查询保持 `GET /{id}`（`@PathVariable("id") Long id`），不额外建单字段 DTO。
4. **错误码标准化**：参考自然人黑名单模式，将全部 `CustomException` 替换为 `ExceptionCodeFactory.businessCode(CodeConstant.CODE_xxx, HttpStatus.xxx)`，并在每处抛出点上方补充中文错误备注。
5. **实体继承基类**：`QbitFinanceAdjustment` 改为 `extends BaseV4 implements Serializable`，复用 `id / remarks / createTime / updateTime / deleteTime / version`；Service 适配 `Date` 时间类型，业务表 DDL [qbit_finance_adjustment.sql](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/sql/table-scripts/qbit_finance_adjustment.sql) 同步补充 `remarks` 列。
6. **Javadoc 全覆盖**：补全全部 25 个文件（Controller / Service / ServiceImpl / ExportHandler / Mapper / XML / Entity / Enums / DTOs / VOs / BO）的类、方法、常量、字段级 Javadoc 及核心流程注释。

## 变更文件清单（共 24 个新增文件 + 2 处增量）

### Entity & Enums
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/entity/financeadjustment/QbitFinanceAdjustment.java`（`extends BaseV4 implements Serializable`）
- `qbit-core/src/main/java/com/qbit/common_all/analysis/enums/financeadjustment/FinanceAdjustmentTypeEnum.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/enums/financeadjustment/FinanceAdjustmentProductEnum.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/enums/financeadjustment/FinanceAdjustmentChannelEnum.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/enums/financeadjustment/FinanceAdjustmentCollectionStatusEnum.java`

### Mapper & XML
- `qbit-core/src/main/java/com/qbit/common_all/analysis/mapper/financeadjustment/QbitFinanceAdjustmentMapper.java`
- `qbit-core/src/main/resources/mapper/financeadjustment/QbitFinanceAdjustmentMapper.xml`

### DTO、VO & BO
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/financeadjustment/FinanceAdjustmentQueryDTO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/financeadjustment/FinanceAdjustmentCreateDTO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/financeadjustment/FinanceAdjustmentUpdateDTO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/financeadjustment/FinanceAdjustmentExcelRowDTO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/financeadjustment/FinanceAdjustmentImportUrlDTO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/dto/financeadjustment/FinanceAdjustmentImportConfirmDTO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/financeadjustment/FinanceAdjustmentVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/financeadjustment/FinanceAdjustmentImpactVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/financeadjustment/FinanceAdjustmentPageVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/financeadjustment/FinanceAdjustmentExcelPreviewRowVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/financeadjustment/FinanceAdjustmentExcelPreviewVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/vo/financeadjustment/FinanceAdjustmentImportResultVO.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/domain/bo/financeadjustment/FinanceAdjustmentExportBO.java`

### Service、ExportHandler、Controller、ExportEnum & CodeConstant
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/financeadjustment/FinanceAdjustmentService.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/financeadjustment/FinanceAdjustmentServiceImpl.java`
- `qbit-core/src/main/java/com/qbit/common_all/analysis/service/impl/financeadjustment/FinanceAdjustmentExportHandler.java`
- `qbit-core/src/main/java/com/qbit/admin/analysis/controller/reportform/v2/FinanceAdjustmentController.java`
- `qbit-core/src/main/java/com/qbit/common_all/assets/enums/ExportEnum.java`（新增 `FINANCE_ADJUSTMENT`）
- `qbit-core/src/main/java/com/qbit/common/utils/CodeConstant.java`（新增 `CODE_11010101061` ~ `CODE_11010101072`）

## 新增业务错误码清单（上线前同步配置国际化文案）

| 常量名 | 错误码 | HTTP 状态 | 说明 |
| --- | --- | --- | --- |
| `CODE_11010101061` | `11010101061` | `404` | 财务调整记录不存在 |
| `CODE_11010101062` | `11010101062` | `409` | 财务调整记录已被其他用户修改，请刷新后重试（乐观锁冲突） |
| `CODE_11010101063` | `11010101063` | `400` | 财务调整产品编码无效 |
| `CODE_11010101064` | `11010101064` | `400` | 财务调整渠道参数无效（Card 必填且仅支持 IQ/BB/BZ，非 Card 不可填写） |
| `CODE_11010101065` | `11010101065` | `400` | 财务调整类型无效 |
| `CODE_11010101066` | `11010101066` | `400` | 财务调整回款状态无效 |
| `CODE_11010101067` | `11010101067` | `400` | 财务调整关联客户不存在 |
| `CODE_11010101068` | `11010101068` | `400` | 财务调整关联销售或 AM 用户不存在 |
| `CODE_11010101069` | `11010101069` | `400` | 财务调整来源编号已存在，不能重复提交 |
| `CODE_11010101070` | `11010101070` | `400` | 财务调整导入文件无效（格式、大小、OSS 链接或数据行数不符合要求） |
| `CODE_11010101071` | `11010101071` | `400` | 财务调整导入确认参数无效（`fileUrl` 与 `rows` 须二选一） |
| `CODE_11010101072` | `11010101072` | `400` | 财务调整导入校验未通过，请先修正错误行后再导入 |
