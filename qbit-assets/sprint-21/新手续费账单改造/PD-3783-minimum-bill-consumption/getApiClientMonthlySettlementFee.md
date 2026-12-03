# `getApiClientMonthlySettlementFee` 整体改造开发方案

## 1. 背景与现状问题

`ApiClientTransactionServiceImpl.getApiClientMonthlySettlementFee(QueryFilterDTO filter)` 是 API 月结账单（正式账单与当月滚动临时表）的核心费用聚合入口，改造前存在以下问题：

1. **方法过长、职责耦合严重（~180 行）**
   - 数据源分流、并发拉数、7 项实收（`*_CLOSED`）、2 项 KYC、营收补差、双源合并归一、渠道扩展明细与活跃卡月费重算全部堆在一个方法里，难以维护和定位问题。
2. **渠道扩展统计未兼容新表**
   - `getMonthProviderExtends` 只查老表 `api_client_transaction`，切入新费率后缺失新表交易扩展统计。
3. **三方身份验证、KYC-PM 与活跃卡月费未切新费率表**
   - `identityVerificationMap` 与 `kycPmVerificationMap` 写死查老表 `accountFee`，且绑定在 `if (incomeVO != null)` 分支中，纯新客无旧实收记录时会漏算 KYC 费用；
   - 活跃卡月费未优先读取新表 `account_fee_item(QuantumCardActiveFee)`。
4. **`buildExtendData` 存在历史坏味道**
   - 存在无用历史死分支；
   - 渠道遍历仅覆盖 `QbitCardOnlineProviderEnum.getOnlineValues()`，且 `extendVO == null` 直接 `continue` 跳过，容易在 `split` 场景丢失老表渠道明细。

## 2. 改造目标

1. **直接在 `getApiClientMonthlySettlementFee(QueryFilterDTO filter)` 原入口收口重构**（不保留 V2 并存方法，不改动 `ApiClientTransactionService` 接口及 `ApiClientBillServiceImpl` / `ApiClientBillStatementTempServiceImpl` 调用方），拆分为清晰的 **4 阶段流水线**。
2. **三态分流 + 写入端边界闭环 + 轻量老表探针**：通过 `MonthlyFeeSourceRoutingService` 自动区分整月老 / 整月新 / 月中对半开；写入端（PD-3266）按交易创建时间严格控制边界，读取端不按 `complete_time` 截断老表（月中对半开老表与新表均查整月），整月新用轻量老表探针兜底跨月延迟清算，避免漏掉迁移前 `Pending`、迁移后 `Closed` 的交易。
3. **渠道扩展统计 `getMonthProviderExtends` 双源兼容与三步拆分**：新增 4 个新表 SQL，拆分为 `loadProviderExtendSources`（恢复 Greenplum 净消费先行隔离 + 专用线程池并发）、`mergeProviderExtendSources`、`fillAccountNetConsumeTotal`，老表 5 项 + 新表 4 项 + 活跃卡 1 项按 `(accountId, provider)` 累加合并。
4. **KYC 与活跃卡月费新老兼容**：KYC 费用按 `routingPlan` 分流且与 `incomeVO != null` 解耦；活跃卡月费通过 `loadActiveCardFeeItemsByAccounts` 批量预加载新表配置消除 N+1，未命中自动兜底老表。
5. **`TOP_UP_FEE` 按单渠道正净消费占比分摊**：总额取新表 `AccountDeposit` 汇总，按各渠道 `consumeAmount - refundAmount - reversalAmount > 0` 占比分摊并做尾差兜底（无正净消费时保留账户级汇总行不被清零）。

## 3. 架构设计（4 阶段流水线）

```text
getApiClientMonthlySettlementFee(filter)
  ├─ 阶段 1：三态数据源分流（resolveMonthlyFeeRoutingPlan -> MonthlyFeeSourceRoutingService）
  │    └─ 基于 account_fee_item 生效时间将账户分为：整月老 / 整月新 / 月中对半开（整月新自动探针老表兜底延迟清算）
  ├─ 阶段 2：并发加载月结上下文（loadMonthlySettlementContext -> MonthlySettlementContext）
  │    ├─ 独立执行 getMonthProviderExtends(filter, routingPlan)
  │    │    ├─ loadProviderExtendSources：先串行执行老表 Greenplum 净消费，再通过 executorService 并发拉取老表 4 项 + 新表 4 项 + 全量活跃卡 1 项
  │    │    ├─ mergeProviderExtendSources：按 (accountId, provider) 累加合并双源扩展指标
  │    │    └─ fillAccountNetConsumeTotal：回填账户总净消费（老表净消费 + 新表各渠道净消费）
  │    └─ 7 路 CompletableFuture 通过 executorService 并发拉取（每路传独立 QueryFilterDTO 副本，统一 .join() + CompletionException）：
  │         1. 月结总费用（getApiClientMonthFees：按 routingPlan 老/新表整月查询）
  │         2. 渠道维度明细（getMonthProvider：按 routingPlan 老/新表整月查询）
  │         3. 实时实收 7 项（qbitAccountIncomeMap，保持原逻辑）
  │         4. 三方身份验证费（identityVerificationMap：按 routingPlan 优先新表 KycVerificationFee，兜底老表）
  │         5. KYC-PM 托管验证费（kycPmVerificationMap：按 routingPlan 优先新表 KycPmVerificationFee，兜底老表）
  │         6. 营收补差（revenueAdjustmentBillService）
  │         7. 批量预加载活跃卡新表配置（loadActiveCardFeeItemsByAccounts，消除 N+1）
  ├─ 阶段 3：逐账户组装费用明细（assembleAccountMonthlyFees）
  │    ├─ 3.1 appendClosedAndKycFees：7 项实收 + 2 项 KYC（解耦 incomeVO != null）
  │    ├─ 3.2 assembleCoreMonthFees：补差、默认占位、normalizeProviderFees（双源累加不覆盖）
  │    └─ 3.3 appendProviderExtendAndActiveCardFees：
  │           ├─ 有渠道费 → mergeMonthProviderFees + buildExtendData（合并缺失 extendVO 的老表渠道）+ removeOverlappingProviderDetails + addMonthlyCardSummary
  │           ├─ 无渠道费 & 有扩展统计 → appendActiveCardOnlyFees（独立计算活跃卡月费并更新汇总）
  │           └─ 两者均无 → 写入默认零值活跃卡占位行
  └─ 阶段 4：统一汇总对账（reconcileProviderFeeSummaries）
```

## 4. 详细改造点

### 任务一：三态路由分流（`MonthlyFeeSourceRoutingService` / `MonthlyFeeSourceRouter`）

1. `RoutingPlan` 输出 `legacyOnlyAccountIds`、`newFeeOnlyAccountIds`、`splitAccountIds`，并提供 `legacyQueryAccountIds()`（整月老 ∪ 月中对半开）、`newFeeQueryAccountIds()`（整月新 ∪ 月中对半开）以及 `promoteNewFeeAccountsWithLegacyResidual(...)`。
2. 老表 `api_client_transaction` 查的是清算完成时间 `complete_time`，新老费率边界由写入端（PD-3266）按交易创建时间截断；因此读取端不做 `complete_time < migrateTime` 截断，月中对半开账户老表与新表均查整月后合并相加。
3. 针对「交易时间与完成时间跨月间隔很久」的延迟清算交易：对初步判为 `newFeeOnly` 的账户执行轻量老表探针 `selectRootAccountIdsWithLegacyTransactions`，命中则自动升为 `split` 双查，未命中则跳过全部重型老表查询，100% 不漏单。

### 任务二：`getMonthProviderExtends` 双源兼容与三步重构

1. 在 `AccountFeeTransactionMapper` / `AccountFeeTransactionMapper.xml` 新增 4 个新表月结扩展统计查询：`selectMonthlyConventionalExtends`、`selectMonthlyOpenCardExtends`、`selectMonthlyAuthorizationFeeSegments`、`selectMonthlyCardProductionStats`。
2. `getMonthProviderExtends` 精简为三步：
   - `loadProviderExtendSources`：先串行执行老表分段净消费查询 `getPurchaseNetStatisticByTimeChunks`（保护 Greenplum 内存），再通过项目专用 `executorService` 并发执行其余老表 4 项、新表 4 项、全量活跃卡 1 项，统一 `allOf(...).join()` 等待并捕获 `CompletionException`；
   - `mergeProviderExtendSources`：通过统一辅助方法 `getOrCreateExtendVO` 收口 5 处合并初始化，累加常规交易、开卡、活跃卡、授权分段（同 `rangeLabel` 相加）、实体卡制卡（同 `cardType` 相加）；
   - `fillAccountNetConsumeTotal`：通过 `accumulateNetConsume` 汇总老表净消费与新表各渠道净消费，回填各渠道 `netConsumeAmountTotal`。

### 任务三：KYC 与活跃卡月费优先切新表 `account_fee_item`

1. KYC 费用按 `routingPlan` 分流：
   - `legacyOnlyAccountIds` 直接查老表 `accountFee`；
   - `newFeeQueryAccountIds`（整月新 + 月中对半开）优先查 `account_fee_item`（过滤 `delete_time IS NULL`、`effective_time < nextMonthStart`、`create_time < nextMonthStart`、`expiration_time IS NULL OR expiration_time > monthStart`，按 `effective_time DESC, create_time DESC` 取最新 `rateValue`），未命中自动兜底老表 `accountFee`；输出条件与 `incomeVO != null` 解耦。
2. 活跃卡月费（API 客户与直客共用）：
   - 通过 `loadActiveCardFeeItemsByAccounts` 批量预加载全部账户的 `QuantumCardActiveFee`，彻底消除循环内 N+1 查询，未命中自动兜底老表 `accountFee`。

### 任务四：`buildExtendData` 中 `TOP_UP_FEE` 净消费占比分摊与 `split` 缺失扩展保护

1. **`TOP_UP_FEE` 按单渠道正净消费占比分摊（`allocateTopUpFeeByNetConsume`）**：总额取新表 `AccountDeposit` 汇总，按各渠道 `consumeAmount - refundAmount - reversalAmount > 0` 占比分摊（前 N-1 项 `RoundingMode.DOWN` 保留 2 位，最后一项尾差兜底）；无正净消费时不生成 0 值明细，保留账户级汇总行。
2. 使用 `LinkedHashSet` 合并 `QbitCardOnlineProviderEnum.getOnlineValues()`、`extendMap.keySet()` 与 `monthFeeProviderMap` 中实际出现的渠道。
3. 当某渠道缺失 `extendVO` 时，仍保留 `monthFeeProviderMap` 中已有的渠道费用明细（扩展字段填安全零值），防止 `reconcileProviderFeeSummaries` 覆写丢失老表金额。
4. 清理历史死分支，保持账单结构兼容。

## 5. 涉及文件

| 文件 | 变更内容 |
| --- | --- |
| `qbit-core/src/main/java/com/qbit/core/mapper/account/AccountFeeTransactionMapper.java` | 新增 4 个新表月结扩展统计查询方法 |
| `qbit-core/src/main/resources/mapper/AccountFeeTransactionMapper.xml` | 新增 4 个新表月结扩展统计 SQL |
| `qbit-core/src/main/java/com/qbit/openapi/service/QuantumCardActiveCardBillService.java` & `QuantumCardActiveCardBillServiceImpl.java` | 活跃卡月费优先切新表并支持批量预加载消除 N+1 |
| `qbit-core/src/main/java/com/qbit/openapi/service/impl/ApiClientTransactionServiceImpl.java` | 在 `getApiClientMonthlySettlementFee` 上收口 4 阶段重构、扩展统计双源合并、KYC 分流、活跃卡预加载与 `buildExtendData` 缺失扩展保护 |
| `qbit-core/src/test/java/com/qbit/openapi/service/impl/ApiClientTransactionDualSourceMergeTest.java` | 覆盖双源合并防覆盖/防翻倍、`resolveKycUnitPriceMap`、扩展统计合并及 `buildExtendData -> reconcileProviderFeeSummaries` 缺失 `extendVO` 保护 |
| `qbit-core/src/test/java/com/qbit/openapi/service/impl/QuantumCardActiveCardBillServiceTest.java` | 覆盖活跃卡月费新老单价解析优先级 |

## 6. 验证方案

- **单元测试**：
  - `ApiClientTransactionDualSourceMergeTest`：验证双源合并、KYC 单价解析、扩展统计双源相加、`buildExtendData` 缺失 `extendVO` 时经 `reconcileProviderFeeSummaries` 不丢老表金额；
  - `QuantumCardActiveCardBillServiceTest`：验证活跃卡月费新老单价解析优先级。
- **回归对比**：
  - 老客户（未迁新费率）：所有月结费用项、实收 7 项、KYC 费用、活跃卡费、CaaS 低消金额与改造前逐项一致；
  - 新费率与月中对半开客户：KYC 费用、活跃卡费、渠道扩展统计与月结费用准确出账，不重算、不漏算、不清零。
