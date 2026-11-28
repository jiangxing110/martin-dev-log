# `getApiClientMonthlySettlementFee` 整体改造开发方案

## 1. 背景与现状问题

`ApiClientTransactionServiceImpl.getApiClientMonthlySettlementFee(QueryFilterDTO filter)` 是 API 月结账单（正式账单与当月滚动临时表）的核心费用聚合入口，改造前存在以下问题：

1. **方法过长、职责耦合严重（~180 行）**
   - 数据源分流、并发拉数、7 项实收（`*_CLOSED`）、2 项 KYC、营收补差、双源合并归一、渠道扩展明细与活跃卡月费重算全部堆在一个方法里，难以维护和定位问题。
2. **渠道扩展统计未兼容新表且未按 `migrateTime` 截断**
   - `getMonthProviderExtends` 只查老表 `api_client_transaction`，切入新费率后缺失新表交易扩展统计；
   - 月中对半开账户若不按 `migrateTime` 截断老表与新表查询时间，容易在切换边界产生重复累加。
3. **三方身份验证与 KYC-PM 托管验证未切新费率表**
   - `identityVerificationMap` 与 `kycPmVerificationMap` 写死查老表 `accountFee`，且绑定在 `if (incomeVO != null)` 分支中，纯新客无旧实收记录时会漏算 KYC 费用。
4. **`buildExtendData` 存在历史坏味道与 `TOP_UP_FEE` 清零隐患**
   - `TOP_UP_FEE` 分支重复读取 `extendVO.getConsumeAmount()` 导致恒返回 0，切新费率后会在 `reconcileProviderFeeSummaries` 中将新表 `AccountDeposit` 真实月结充值费覆盖清零；
   - `INACTIVE_CARD_MANAGEMENT_FEE` 存在 `if (inactiveCard == 0)` 死逻辑；
   - 渠道遍历硬编码在 `QbitCardOnlineProviderEnum.getOnlineValues()` 中。

## 2. 改造目标

1. **直接在 `getApiClientMonthlySettlementFee(QueryFilterDTO filter)` 原入口收口重构**（不保留 V2 并存方法，不改动 `ApiClientTransactionService` 接口及 `ApiClientBillServiceImpl` / `ApiClientBillStatementTempServiceImpl` 调用方），拆分为清晰的 **4 阶段流水线**。
2. **三态分流 + 写入端边界闭环**：通过 `MonthlyFeeSourceRouter` 自动区分整月老 / 整月新 / 月中对半开；写入端（PD-3266）按交易创建时间严格控制边界，读取端不按 `complete_time` 截断老表（月中对半开老表与新表均查整月），避免漏掉迁移前 `Pending`、迁移后 `Closed` 的延迟清算交易。
3. **渠道扩展统计 `getMonthProviderExtends` 双源兼容与三步拆分**：新增 4 个新表 SQL，拆分为 `loadProviderExtendSources`、`mergeProviderExtendSources`、`fillAccountNetConsumeTotal`，老表 5 项 + 新表 4 项 + 活跃卡 1 项并发拉取并按 `(accountId, provider)` 累加合并。
4. **KYC 费用按 `routingPlan` 分流**：整月老查老表 `accountFee`；整月新与月中对半开按新费率优先查 `account_fee_item`（加 `createTime < nextMonthStart`，不拆半月调用次数），未命中兜底老表，且与 `incomeVO != null` 解耦。
5. **`TOP_UP_FEE` 按单渠道正净消费占比分摊**：总额取新表 `AccountDeposit` 汇总，按各渠道 `consumeAmount - refundAmount - reversalAmount > 0` 占比分摊并做尾差兜底。

## 3. 架构设计（4 阶段流水线）

```text
getApiClientMonthlySettlementFee(filter)
  ├─ 阶段 1：三态数据源分流（resolveMonthlyFeeRoutingPlan -> MonthlyFeeSourceRouter.RoutingPlan）
  │    └─ 基于 account_fee_item 生效时间将账户分为：整月老 / 整月新 / 月中对半开（含 splitMigrateTimeMap）
  ├─ 阶段 2：并发加载月结上下文（loadMonthlySettlementContext -> MonthlySettlementContext）
  │    ├─ 独立执行 getMonthProviderExtends(filter, routingPlan)
  │    │    ├─ loadProviderExtendSources：老表 5 项切片 + 新表 4 项切片 + 全量活跃卡 1 项并发拉取（.join()）
  │    │    ├─ mergeProviderExtendSources：按 (accountId, provider) 累加合并双源扩展指标
  │    │    └─ fillAccountNetConsumeTotal：回填账户总净消费（老表净消费 + 新表各渠道净消费）
  │    └─ 6 路 CompletableFuture 并发拉取（每路传独立 QueryFilterDTO 副本，统一 .join() + CompletionException）：
  │         1. 月结总费用（getApiClientMonthFees：按 legacySlices / newFeeSlices 时间切片查询）
  │         2. 渠道维度明细（getMonthProvider：按 legacySlices / newFeeSlices 时间切片查询）
  │         3. 实时实收 7 项（qbitAccountIncomeMap，保持原逻辑）
  │         4. 三方身份验证费（identityVerificationMap：按 routingPlan 优先新表 KycVerificationFee，兜底老表）
  │         5. KYC-PM 托管验证费（kycPmVerificationMap：按 routingPlan 优先新表 KycPmVerificationFee，兜底老表）
  │         6. 营收补差（revenueAdjustmentBillService）
  ├─ 阶段 3：逐账户组装费用明细（assembleAccountMonthlyFees）
  │    ├─ 3.1 appendClosedAndKycFees：7 项实收 + 2 项 KYC（解耦 incomeVO != null）
  │    ├─ 3.2 assembleCoreMonthFees：补差、默认占位、normalizeProviderFees（双源累加不覆盖）
  │    └─ 3.3 appendProviderExtendAndActiveCardFees：
  │           ├─ 有渠道费 & 有扩展统计 → mergeMonthProviderFees + buildExtendData（含 TOP_UP_FEE 净消费占比分摊）+ removeOverlappingProviderDetails + addMonthlyCardSummary
  │           ├─ 无渠道费 & 有扩展统计 → appendActiveCardOnlyFees（独立计算活跃卡月费并更新汇总）
  │           └─ 两者均无 → 写入默认零值活跃卡占位行
  └─ 阶段 4：统一汇总对账（reconcileProviderFeeSummaries）
```

## 4. 详细改造点

### 任务一：三态路由分流（`MonthlyFeeSourceRouter`）

1. `RoutingPlan` 输出 `legacyOnlyAccountIds`、`newFeeOnlyAccountIds`、`splitAccountIds`，并提供 `legacyQueryAccountIds()`（整月老 ∪ 月中对半开）、`newFeeQueryAccountIds()`（整月新 ∪ 月中对半开）以及 `promoteNewFeeAccountsWithLegacyResidual(...)`。
2. 老表 `api_client_transaction` 查的是清算完成时间 `complete_time`，新老费率边界由写入端（PD-3266）按交易创建时间截断；因此读取端不做 `complete_time < migrateTime` 截断，月中对半开账户老表与新表均查整月后合并相加。
3. 针对「交易时间与完成时间跨月间隔很久」的延迟清算交易：对初步判为 `newFeeOnly` 的账户执行轻量老表探针 `selectRootAccountIdsWithLegacyTransactions`，命中则自动升为 `split` 双查，未命中则跳过全部重型老表查询，100% 不漏单。

### 任务二：`getMonthProviderExtends` 双源兼容与三步重构

1. 在 `AccountFeeTransactionMapper` / `AccountFeeTransactionMapper.xml` 新增 4 个新表月结扩展统计查询：`selectMonthlyConventionalExtends`、`selectMonthlyOpenCardExtends`、`selectMonthlyAuthorizationFeeSegments`、`selectMonthlyCardProductionStats`。
2. `getMonthProviderExtends` 精简为三步：
   - `loadProviderExtendSources`：通过 `supplyAsyncIfNotEmpty` 对空切片直接短路；老表 5 项（含原先同步执行的分段净消费查询 `getPurchaseNetStatisticByTimeChunks`）、新表 4 项、全量活跃卡 1 项全部异步并发执行，统一 `allOf(...).join()` 等待并捕获 `CompletionException`；
   - `mergeProviderExtendSources`：通过统一辅助方法 `getOrCreateExtendVO` 收口 5 处合并初始化，累加常规交易、开卡、活跃卡、授权分段（同 `rangeLabel` 相加）、实体卡制卡（同 `cardType` 相加）；
   - `fillAccountNetConsumeTotal`：通过 `accumulateNetConsume` 汇总老表净消费与新表各渠道净消费，回填各渠道 `netConsumeAmountTotal`。

### 任务三：KYC 费用按 `routingPlan` 优先切新表 `account_fee_item`

1. `FeeTemplateNameEnum` 补齐 `KycVerificationFee`、`KycPmVerificationFee`、`DeclineFeeMonthly`。
2. 按 `routingPlan` 分流：
   - `legacyOnlyAccountIds` 直接查老表 `accountFee`；
   - `newFeeQueryAccountIds`（整月新 + 月中对半开，不拆半月调用次数，统一按新费率取）优先查 `account_fee_item`（过滤 `delete_time IS NULL`、`effective_time < nextMonthStart`、`create_time < nextMonthStart`、`expiration_time IS NULL OR expiration_time > monthStart`，按 `effective_time DESC, create_time DESC` 取最新 `rateValue`），未命中账户自动兜底老表 `accountFee`。
3. 抽取包级静态方法 `resolveKycUnitPriceMap` 便于单测验证；输出条件与 `incomeVO != null` 解耦。

### 任务四：`buildExtendData` 中 `TOP_UP_FEE` 按单渠道净消费占比分摊与死分支清理

1. **`TOP_UP_FEE` 分摊规则（`allocateTopUpFeeByNetConsume`）**：
   - 总额 `totalTopUpFee` 取自新表 `account_fee_transaction(monthly)` 的 `AccountDeposit` 汇总；
   - 单渠道净消费由 `resolveProviderNetConsume(extendVO) = consumeAmount - refundAmount - reversalAmount` 计算（不使用账户级的 `netConsumeAmountTotal`）；
   - 筛选净消费 `> 0` 的渠道并计算 `totalPositiveNetConsume`：
     - 若 `totalTopUpFee > 0` 且 `totalPositiveNetConsume > 0`：前 `N - 1` 个正净消费渠道按 `totalTopUpFee * providerNetConsume / totalPositiveNetConsume`（`RoundingMode.DOWN` 保留 2 位）分摊，最后一个正净消费渠道采用**尾差兜底**（`totalTopUpFee - 前 N-1 项之和`）；
     - 若 `totalTopUpFee > 0` 但无正净消费渠道：不生成 0 值渠道明细，保留账户级汇总行，防止 `reconcileProviderFeeSummaries` 将其清零。
2. **清理 `INACTIVE_CARD_MANAGEMENT_FEE` 死分支**：移除 `if (inactiveCard == 0)` 无效费率查询，保留扩展字段与 0 值占位。
3. **兼容新渠道扩展**：使用 `LinkedHashSet` 合并 `QbitCardOnlineProviderEnum.getOnlineValues()` 与 `extendMap.keySet()`。

## 5. 涉及文件

| 文件 | 变更内容 |
| --- | --- |
| `qbit-core/src/main/java/com/qbit/common/enums/FeeTemplateNameEnum.java` | 补齐 `KycVerificationFee`、`KycPmVerificationFee`、`DeclineFeeMonthly` |
| `qbit-core/src/main/java/com/qbit/openapi/service/MonthlyFeeSourceRouter.java` | 三态路由器，新增 `splitMigrateTimeMap`、`TimeWindowSlice`、`legacySlices`、`newFeeSlices` |
| `qbit-core/src/main/java/com/qbit/core/mapper/account/AccountFeeTransactionMapper.java` | 新增 4 个新表月结扩展统计查询方法 |
| `qbit-core/src/main/resources/mapper/AccountFeeTransactionMapper.xml` | 新增 4 个新表月结扩展统计 SQL |
| `qbit-core/src/main/java/com/qbit/openapi/service/impl/ApiClientTransactionServiceImpl.java` | 在 `getApiClientMonthlySettlementFee` 上收口 4 阶段重构、时间切片查询、扩展统计双源合并、KYC 分流与 `TOP_UP_FEE` 分摊 |
| `qbit-core/src/test/java/com/qbit/openapi/service/MonthlyFeeSourceRouterTest.java` | 覆盖三态分流与 `legacySlices` / `newFeeSlices` 时间切片断言 |
| `qbit-core/src/test/java/com/qbit/openapi/service/impl/ApiClientTransactionDualSourceMergeTest.java` | 覆盖双源合并防覆盖/防翻倍、`resolveKycUnitPriceMap`、`allocateTopUpFeeByNetConsume`、扩展统计合并与 `buildLegacySliceFilter` 截断断言 |

## 6. 验证方案

- **单元测试**：
  - `MonthlyFeeSourceRouterTest`：验证三态分流边界与时间切片；
  - `ApiClientTransactionDualSourceMergeTest`：验证双源合并、KYC 单价解析、`TOP_UP_FEE` 单渠道净消费占比与尾差兜底、扩展统计双源相加、老表闭区间时间截断。
- **回归对比**：
  - 老客户（未迁新费率）：所有月结费用项、实收 7 项、KYC 费用、活跃卡费、CaaS 低消金额与改造前逐项一致；
  - 新费率与月中对半开客户：`TOP_UP_FEE`、KYC 费用、渠道扩展统计与月结费用按时间切片准确出账，不重算、不漏算、不清零。
