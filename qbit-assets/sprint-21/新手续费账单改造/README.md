# Sprint-21 新手续费账单改造目录索引

本目录汇总 Sprint-21 期间「新手续费体系月结账单改造」的 4 个核心需求方案文档与分支说明。

---

## 目录一览

| 文件夹 | 需求编号 | 对应 Git 分支 | 一句话定位 | 状态 |
| --- | --- | --- | --- | --- |
| [`PD-3266-monthly-settlement-judgment`](./PD-3266-monthly-settlement-judgment/) | PD-3266 | `jx/26/sprint-21/PD-3266/monthly-settlement-judgment` | **共用底座 & 写入端截断**：新老费率月结数据源分流路由器 + 老月结同步任务按创建时间截断，防止双写老表 | 已提交并合入 3783 / 3675 / 3580 |
| [`PD-3783-minimum-bill-consumption`](./PD-3783-minimum-bill-consumption/) | PD-3783 | `jx/26/sprint-21/PD-3783/minimum-bill-consumption` | **月结费用汇总 & 低消计算**：API 客户与直客月结汇总接入新表，兼容活跃卡/KYC/KYC-PM 新老费率及低消公式 | 开发完成 |
| [`PD-3675-bill-zip`](./PD-3675-bill-zip/) | PD-3675 | `jx/26/sprint-21/PD-3675/bill-zip` | **月账单交易明细 CSV/ZIP 导出**：API 客户月账单明细导出接入新表 `account_fee_transaction`，对齐 14 个月结手续费表头 | 开发完成 |
| [`PD-3580-special-fee-monthly`](./PD-3580-special-fee-monthly/) | PD-3580 | `jx/26/sprint-21/PD-3580/special-fee-monthly` | **无原始订单特殊月结费反写新表 & DeclineFeeMonthly 拆分**：复核后 4 类月结费落 clearing 表、RS 签名费双写、月结拒付费拆分 | 开发完成 |

---

## 各文件夹详细说明

### 1. `PD-3266-monthly-settlement-judgment`（底座 & 老表写入防双写）
- **定位**：整个新手续费账单改造的**前置基础分支**，被 `PD-3783`、`PD-3675`、`PD-3580` 三个下游分支共同依赖。
- **核心内容**：
  - 写入端按费用域独立截断：常规 9 项费用与 Scheme Fee（`SYSTEM_FEE_COLLECT` + RS `syncSchemeFees`）分别按 `quantumCardNonSchemeFeeValues()` / `quantumCardSchemeFeeValues()` 截断老月结区间，统一收口到 `MonthlyFeeSourceRoutingService.truncateStatementMonthMap(...)`（底层 SQL 聚合 `selectEarliestMigrateTimeByAccounts` + 500 条分批）。
  - 共用分流底座：提供 `MonthlyFeeSourceRouter`（入口去重）、`MonthlyFeeSourceRoutingService`（三态分流：整月老 / 月中对半开 / 整月新，排除 Scheme Fee）以及轻量老表探针 `selectRootAccountIdsWithLegacyTransactions`（500 条分批兜底跨月延迟清算）。
  - 枚举对齐：下沉新增枚举 `DeclineFeeMonthly`、`KycVerificationFee`、`KycPmVerificationFee`。
- **文档**：
  - [`PD-3266-开发方案.md`](./PD-3266-monthly-settlement-judgment/PD-3266-开发方案.md)
  - [`PD-3266-开发记录.md`](./PD-3266-monthly-settlement-judgment/PD-3266-开发记录.md)

---

### 2. `PD-3783-minimum-bill-consumption`（月结汇总 & 低消计算）
- **定位**：月结账单**算费主汇总入口**接入新费率体系。
- **核心内容**：
  - 重构 `ApiClientTransactionServiceImpl.getApiClientMonthlySettlementFee`，接入 `MonthlyFeeSourceRoutingService` 三态分流 + 跨月延迟清算老表探针兜底。
  - 渠道扩展统计 `getMonthProviderExtends` 兼容老表与新表合并（恢复 Greenplum 净消费先行隔离 + 专用线程池并发），按单渠道正净消费占比分摊 `TOP_UP_FEE`（含尾差兜底）；保持 15 项 CaaS 低消公式与 7 项实时实收 `*_CLOSED` 口径不变。
  - 活跃卡费（API 客户 & 直客共用 `QuantumCardActiveCardBillServiceImpl`）、三方 KYC 费（`KycVerificationFee`）、KYC-PM 费（`KycPmVerificationFee`）均兼容「优先查新表 `account_fee_item`，未命中兜底老表 `accountFee`」。
- **文档**：
  - [`PD-3783-开发方案.md`](./PD-3783-minimum-bill-consumption/PD-3783-开发方案.md)
  - [`PD-3783-开发记录.md`](./PD-3783-minimum-bill-consumption/PD-3783-开发记录.md)
  - [`getApiClientMonthlySettlementFee.md`](./PD-3783-minimum-bill-consumption/getApiClientMonthlySettlementFee.md)
  - `新低效需求分析/`

---

### 3. `PD-3675-bill-zip`（API 客户月账单明细 CSV/ZIP）
- **定位**：月账单**交易明细导出**接入新费率表。
- **核心内容**：
  - 仅改造 API 客户月账单交易明细导出（`QbitCardTransactionStatisticServiceImpl.getCardTransactionStatistics`，直客保持不动）。
  - 复用 `MonthlyFeeSourceRoutingService.resolveSingleAccountPlan` 三态分流 + 跨月延迟清算老表探针兜底；新表按自然月左闭右开 `[monthStart, nextMonthStart)` 查询。
  - 新表数据按交易聚合对齐 14 个月结手续费表头（处理 `CREDIT` 负号、未发生列补 `"0"`），分批回查 ODS 业务表补齐订单上下文，并将 `CARD_TX` 的 `qbit_card_transaction.id` 加入去重集合避免与老表重复。
- **文档**：
  - [`PD-3675-开发方案.md`](./PD-3675-bill-zip/PD-3675-开发方案.md)
  - [`PD-3675-开发记录.md`](./PD-3675-bill-zip/PD-3675-开发记录.md)

---

### 4. `PD-3580-special-fee-monthly`（无原始订单月结费落新表 & 拒付费拆分）
- **定位**：解决**无单笔实时原始订单**的月结费用反写新 clearing 表，以及拆分实时/月结拒付费。
- **核心内容**：
  - **4 类月结费复核后落新表**：活跃卡费（API & 直客）、KYC 费、KYC-PM 费、交易失败月结费，在账单复核通过后（API 客户人工复核 `updateBillCheckStatus -> Done` / 直客自动复核通过；临时账单不落库）由 `MonthlySpecialFeeClearingService` 幂等写入 `account_fee_transaction`；**走老费率绝不落新表**。
  - **防自读翻倍**：`FeeTemplateNameEnum.quantumCardWithoutOriginValues()` 排除这 5 类后算反写费用，防止重跑账单重复累加。
  - **`DeclineFeeMonthly` 拆分**：`DeclineFee` 保留直客实时计费，`DeclineFeeMonthly` 专用于 API 客户月结拒付费；正式账单与临时账单 `rejectPayFine` 原地优先调用 `accountFeeItemService.getRate(..., DeclineFeeMonthly, ...)`，未命中回退老表 `AccountFee`。
  - **RS 签名费双写**：`@XxlJob("schemeSignatureFeeJob")`（`syncSignatureFee`）命中新表 `SchemeFeeSignature` 时按新单价算费，并**同时双写** `account_fee_transaction` 与老表 `api_client_transaction`（因返现尚未切新表）。
- **文档**：
  - [`PD-3580-开发方案.md`](./PD-3580-special-fee-monthly/PD-3580-开发方案.md)
  - [`PD-3580-开发记录.md`](./PD-3580-special-fee-monthly/PD-3580-开发记录.md)

---

## 分支依赖关系

```text
develop
 └── jx/26/sprint-21/PD-3266/monthly-settlement-judgment   （共用底座 & 写入截断，须最先合入）
      ├── jx/26/sprint-21/PD-3783/minimum-bill-consumption （月结汇总 & 低消）
      ├── jx/26/sprint-21/PD-3675/bill-zip                 （月账单交易明细 CSV/ZIP）
      └── jx/26/sprint-21/PD-3580/special-fee-monthly      （特殊月结费落新表 & DeclineFeeMonthly）
```
