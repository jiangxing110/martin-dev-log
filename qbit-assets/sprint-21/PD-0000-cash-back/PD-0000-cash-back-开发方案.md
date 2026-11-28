# RS 返现交易 Scheme Fee 查询与返现账单明细 ZIP 新老费率兼容开发方案

## 1. 目标

面向新费率体系（`account_fee_item` + `account_fee_transaction`）切换，针对 **`@XxlJob("cash_back")` 返现定时任务** 中的 **QI / BZ RS 毛利返现 Scheme Fee 查询**，以及 **返现账单明细 ZIP 导出（RS 交易明细 CSV）**，统一接入与 PD-3783 / PD-3675 一致的 `MonthlyFeeSourceRouter` 三态路由与 `migrateTime` 时间截断机制：

- 基于 `account_fee_item` 在返现自然月内的实际生效时刻，自动将目标账户分流为 **整月老费率 / 整月新费率 / 月中对半开** 三态；
- 同步兼容老表 `api_client_transaction` 与新表 `account_fee_transaction` 中的 8 项 RS Scheme Fee，按 `migrateTime` 严格截断查询时间窗口，确保 **RS 返现金额计算（`CashBackJob`）** 与 **返现账单明细 ZIP（`QuantumCardRevenueSharingCashbackCsvHandler`）** 口径 100% 一致，不漏算、不双算。

核心边界：
- **普通 NR 消费返现 / 开卡返现 / 全球账户返现 / 加密资产返现**：交易额与开卡统计来源为原始业务表（`qbit_card_transaction` 等），不依赖 `api_client_transaction`，本次不改动。
- **`qbit_card_transaction.specialSourceData` 历史 Scheme Fee**：属于更早期的历史存储字段，继续保留原有查询逻辑不动。
- **返现账单 ZIP 中的其他 CSV（普通消费返现、开卡返现、加密返现等）**：不受本次影响，仅改造 RS 毛利返现明细处理器 `QuantumCardRevenueSharingCashbackCsvHandler`。

---

## 2. 现状与问题分析

### 2.1 涉及的两条核心链路

```text
链路 A：RS 返现金额计算（定时任务）
  CashBackJob.handler (@XxlJob("cash_back"))
    └─ listCashbackBonuses (QI RS / BZ RS)
         └─ QuantumAccountTransferServiceImpl.getRsSchemeFee(accountId, providers, startTime, endTime, country)
              ├─ odsQbitCardTransactionMapper.getRsSchemeFeeFromCardTransaction        (历史 specialSourceData，保留)
              └─ odsQbitCardTransactionMapper.getRsSchemeFeeFromApiClientTransaction   (仅查老表 api_client_transaction)

链路 B：返现账单明细 ZIP 导出
  CashBackBonusServiceImpl.initCashBackDetailFile -> appendCashbackDetailFiles
    └─ QuantumCardRevenueSharingCashbackCsvHandler.exportUrl(query)
         ├─ quantumAccountSlaveMapper.selectRevenueSharingCardTransactionDetail*       (卡消费 + 历史 specialSourceData，保留)
         └─ quantumAccountSlaveMapper.selectRevenueSharingApiFeeDetail*                (仅查老表 api_client_transaction)
```

### 2.2 现存问题

1. **未读取新表 `account_fee_transaction` 的 RS Scheme Fee**
   - 客户切换至新费率体系后（PD-3266 截断老月结同步），RS Scheme Fee 改为写入 `account_fee_transaction`（对应 `FeeTemplateNameEnum` 中已定义的 8 个枚举），老表 `api_client_transaction` 不再新增；
   - 当前链路 A（`getRsSchemeFee`）和链路 B（`QuantumCardRevenueSharingCashbackCsvHandler`）均只查老表 `api_client_transaction`，导致整月新费率与月中对半开客户：
     - **返现计算少扣 Scheme Fee**（`rsProfitAmount = channelCashBackAmount - schemeFee` 虚高，导致多发返现）；
     - **返现账单明细 ZIP 缺少新表 Scheme Fee 明细行**，与实际成本对不上。
2. **未接入 `MonthlyFeeSourceRouter` 做三态分流与 `migrateTime` 截断**
   - 若简单同时查老表和新表整月相加，整月老/整月新客户会多扫无用表，且月中对半开客户一旦存在边界残留流水会导致 Scheme Fee 双重扣减或重复导出。
3. **细节隐患**
   - `QuantumAccountTransferServiceImpl.getRsSchemeFee` 中 `CompletableFuture.allOf(...)` 未调用 `.join()`，且 `InterruptedException` 分支未恢复中断标记；
   - `CashBackJob` 对 QI RS 传入 `country = "NON_HK"`、对 BZ RS 传入 `country = null`，需确认新表 SQL 与老表在 `providers`、`status`、`direction = 'credit'` 上的口径严格一致。

---

## 3. 新老表 RS Scheme Fee 枚举映射

`FeeTemplateNameEnum` 已完整定义 8 个卡组费（RS Scheme Fee）枚举，按是否依赖交易完成状态分为两组，与老表 `api_client_transaction` 口径一一对应：

| 分组 | 新表 `account_fee_transaction.fee_name` | 老表 `api_client_transaction.fees[].type` | 计入条件 |
| --- | --- | --- | --- |
| **生成即计入（不依赖交易状态）** | `SchemeAuthFee`<br>`SchemeVRMFee`<br>`SchemeVerificationFee` | `issuerTransactionAuthIntFee` / `DomFee`<br>`visaRiskManagerIntFee` / `DomFee`<br>`schemeVerificationIntFee` / `DomFee` | 费用已生成即计入（不强依赖原始交易 `Closed`） |
| **交易完成计入** | `SchemeServiceFee`<br>`SchemeSettlementFee`<br>`SchemeRefundFee`<br>`SchemeReversalFee`<br>`SchemeFeeSignature` | `issuerCardServiceIntFee` / `DomFee`<br>`issuerTransactionSettlementIntFee` / `DomFee`<br>`schemeRefundFee`<br>`schemeReversalFee`<br>`schemeSignatureFee` | 仅 `Closed` 计入（`SchemeFeeSignature` 无卡交易 ID，按 `aft.create_time` 归属账期） |

> 在 `FeeTemplateNameEnum` 中建议新增静态分组方法 `rsSchemeAlwaysCountValues()`（3 项）与 `rsSchemeClosedOnlyValues()`（5 项）、`rsSchemeAllValues()`（全部 8 项），供两条链路与 SQL 统一复用。

---

## 4. 实施方案

### 任务一：改造 `QuantumAccountTransferServiceImpl.getRsSchemeFee`（链路 A）

1. **接入 `MonthlyFeeSourceRouter` 三态路由**
   - 注入 `AccountFeeItemMapper` 与 `AccountFeeTransactionMapper`；
   - 由 `startTime` 计算自然月 `[monthStart, nextMonthStart)`，查询根账户 `accountId` 有效的量子卡 `account_fee_item`，调用 `MonthlyFeeSourceRouter.route(List.of(accountId), feeItems, monthStart, nextMonthStart)` 得到 `routingPlan`：

| 分流结果 | `qbit_card_transaction`（历史） | 老表 `api_client_transaction` | 新表 `account_fee_transaction` |
| --- | --- | --- | --- |
| **整月老费率** | 查 `[startTime, endTime]` | 查整月 `[startTime, endTime]` | **不查** |
| **整月新费率** | 查 `[startTime, endTime]` | **不查** | 查整月 `[monthStart, nextMonthStart)` |
| **月中对半开** | 查 `[startTime, endTime]` | 查整月 `[startTime, endTime]`（不按 `complete_time` 截断，由写入端按交易创建时间控边界，避免漏掉迁移前 Pending / 迁移后 Closed 交易） | 查整月 `[monthStart, nextMonthStart)` |

> **写入端与跨月延迟清算配合**：
> 1. `RevenueSharingSchemeFeeServiceImpl.syncSchemeFees`（`RevenueSharingSchemeFeeJob`）已接入 `LegacyMonthlySyncAccountFilter.truncateStatementMonthMap`（与 PD-3266 同口径），按 `transaction.getTransactionTime()` 截断，确保切入新费率后创建的交易不再写入老表 `api_client_transaction`；
> 2. 读取端对判为 `newFeeOnly` 的账户复用轻量老表探针 `selectRootAccountIdsWithLegacyTransactions`（命中则通过 `promoteNewFeeAccountsWithLegacyResidual` 自动升为双查），100% 兜住跨月超长延迟清算的老交易。

2. **新增新表汇总 SQL：`AccountFeeTransactionMapper.selectRsSchemeFee`**
   - 过滤条件：
     - `aft.delete_time IS NULL`；
     - `aft.fee_name IN (8 个 Scheme*Fee)`，按上述 3 项生成即计入 + 5 项 `Closed` 计入区分状态；
     - 金额按 `CASE WHEN COALESCE(aft.direction, 'debit') = 'credit' THEN -COALESCE(aft.fee, 0) ELSE COALESCE(aft.fee, 0) END` 累加；
     - 关联 `qbitCard qc` 按 `providers` 过滤（对无 `business_id` 的签名费保留与老表一致的兜底策略）；
     - 关联 `account` / `api_account_relation` 覆盖主账户与全部子账户（与老表 `EXISTS` 口径一致）；
     - 时间范围严格左闭右开 `[startTime, endTime)`（有卡交易关联的优先按卡交易完成时间、无关联的签名费按 `aft.create_time`，并与 `getRsSchemeFeeFromCardTransaction` 保持一致口径）。
3. **并发等待规范化**
   - 将三路异步任务（历史 `cardTransaction` + 老表条件路 + 新表条件路）统一改为 `CompletableFuture.allOf(...).join()` + `catch (CompletionException e)`，移除缺失 `.join()` 与中断处理隐患。

### 任务二：改造 `QuantumCardRevenueSharingCashbackCsvHandler`（链路 B：返现账单明细 ZIP）

1. **接入 `MonthlyFeeSourceRouter` 三态路由与时间截断**
   - 注入 `AccountFeeItemMapper` 与 `AccountFeeTransactionMapper`；
   - 在 `exportUrl(CashbackDetailDTO query)` 中，由 `query.getCashMonth()` 计算自然月 `[monthStart, nextMonthStart)`，对 `query.getAccountId()` 计算 `routingPlan`：
     - **整月老费率**：`cardTx` + 老表 `selectRevenueSharingApiFeeDetail*`（整月），**不查新表**；
     - **整月新费率**：`cardTx` + 新表 `selectRevenueSharingAccountFeeDetail*`（整月 `[monthStart, nextMonthStart)`），**不查老表**；
     - **月中对半开**：`cardTx` + 老表（新增可选参数 `legacyEndTime`，严格 `< migrateTime`）+ 新表（`[migrateTime, nextMonthStart)`）。
2. **新增新表明细与计数 SQL：`selectRevenueSharingAccountFeeDetail` / `selectRevenueSharingAccountFeeDetailCount`**
   - 与老表 `selectRevenueSharingApiFeeDetail` 输出完全相同的 `QuantumAccountTransactionDetailVO` 结构：
     - `completeTime`、`accountId`、`transactionId`、`qbitCardTransactionId`（签名费等无卡交易 ID 时回填 `00000000-0000-0000-0000-000000000000` 兼容现有 `enrichRows`）；
     - `fee` = `SUM(CASE WHEN direction = 'credit' THEN -fee ELSE fee END)`，按 `(transaction_id, account_id)` 聚合，`HAVING SUM(...) != 0`；
     - `transactionCurrency = 'USD'`、`type = 'System_Fee'`、`status = 'Closed'`；
     - 保留与 `qbit_card_transaction.specialSourceData` 的 `NOT EXISTS` 互斥防重条件，避免同一笔交易既出卡交易行又出新表费用行。
3. **复用现有分页、排序与补全链路**
   - `getFileAndCount` 汇总 `cardCount + legacyApiFeeCount + newAccountFeeCount`；
   - `loadAllRows` 分别加载三路数据后按 `completeTime DESC` 排序，直接交由现有 `enrichRows(allRows)` 批量补齐账户名称、卡号后四位、BIN、持卡人、Budget 及 `transactionDisplayId`，再切片生成 CSV 并由 `CashBackBonusServiceImpl.initCashBackDetailFile` 打包为 ZIP。

---

## 5. 涉及文件

| 文件 | 计划变更 |
| --- | --- |
| `qbit-core/src/main/java/com/qbit/common/enums/FeeTemplateNameEnum.java` | 新增 RS Scheme Fee 分组方法（`rsSchemeAlwaysCountValues`、`rsSchemeClosedOnlyValues`、`rsSchemeAllValues`） |
| `qbit-core/src/main/java/com/qbit/core/mapper/account/AccountFeeTransactionMapper.java` | 新增 `selectRsSchemeFee`、`selectRevenueSharingAccountFeeDetail`、`selectRevenueSharingAccountFeeDetailCount` |
| `qbit-core/src/main/resources/mapper/AccountFeeTransactionMapper.xml` | 新增上述 3 个 RS Scheme Fee 新表 SQL |
| `qbit-core/src/main/resources/mapper/slave/QuantumAccountSlaveMapper.xml` | `revenueSharingApiFeeCommon` 支持可选截止时间 `legacyEndTime`（用于月中对半开截断 `< migrateTime`） |
| `qbit-core/src/main/java/com/qbit/common_all/quantum/account/service/impl/QuantumAccountTransferServiceImpl.java` | `getRsSchemeFee` 接入 `MonthlyFeeSourceRouter` 三态分流与时间截断，规范化并发 `.join()` 异常处理 |
| `qbit-core/src/main/java/com/qbit/common_all/assets/service/report/csv/QuantumCardRevenueSharingCashbackCsvHandler.java` | 接入 `MonthlyFeeSourceRouter` 三态分流与时间截断，合并老表与新表 RS 费用明细 |
| `qbit-core/src/test/java/com/qbit/common_all/quantum/account/service/impl/QuantumAccountTransferServiceRsSchemeFeeTest.java` | 新增单测：覆盖三态分流下 `getRsSchemeFee` 的老/新表路由与月中对半开时间截断 |

---

## 6. 验证方案

- **单元测试**：
  - 验证 `FeeTemplateNameEnum` 的 RS Scheme Fee 分组覆盖全部 8 项枚举且不重不漏；
  - 验证 `getRsSchemeFee` 在整月老（不查新表）、整月新（不查老表）、月中对半开（老表 `[startTime, migrateTime - 1s]` + 新表 `[migrateTime, nextMonthStart)`）3 种场景下的路由与金额累加结果；
  - 验证 `QuantumCardRevenueSharingCashbackCsvHandler` 在 3 种场景下的计数、分页加载与 `EMPTY_TRANSACTION_ID` 签名费补全逻辑。
- **测试环境验收**：
  - 分别对 **整月老 / 整月新 / 月中对半开** 的 QI RS、BZ RS 客户执行 `@XxlJob("cash_back")` 定时任务与返现明细 ZIP 下载；
  - 核对 `CashBackBonus.schemeFee`（定时任务计算值）与返现明细 ZIP 中 RS CSV 全部 `fee` 列之和 100% 一致；
  - 抽查月中对半开客户的 ZIP 明细，确认迁移前走老表、迁移后走新表，无重复行、无漏单。
