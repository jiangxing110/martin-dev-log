
已生成 `PD-3580` 开发方案并同步更新了 `PD-3783` 开发方案：

1. **[PD-3580-开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/qbit-assets/sprint-21/PD-3580-special-fee-monthly/PD-3580-开发方案.md)**（新建）
   - **任务一：`DeclineFeeMonthly` 拆分与月结算费**：保留 `DeclineFee` 走直客实时计费；新增 `MonthlyDeclineFeeCalculator` 按原 API 客户月结阶梯公式算费，优先查 `account_fee_item(DeclineFeeMonthly)`、无新费率兜底老表 `DECLINE_FEE_API_ACCOUNT_CAAS`；
   - **任务二：统一清算落库 `MonthlySpecialFeeClearingService`**：正式月账单算完后将 **活跃卡费（API + 直客）、KYC 费、KYC-PM 费、`DeclineFeeMonthly`** 幂等写入 `account_fee_transaction`，明确 `deduction_node`（月结/实时）、`is_settled`（已收/未收）、`source_id` 幂等键、已核销保护以及防账单重跑自读翻倍隔离（临时滚动账单不落 clearing 表）；
   - **任务三：`@XxlJob("schemeSignatureFeeJob")`（`syncSignatureFee`）**：接入新老费率判断，新费率客户查 `account_fee_item(SchemeFeeSignature)` 算费并落 `account_fee_transaction`，老费率客户保持写 `api_client_transaction`。




2. **[PD-3783-开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/qbit-assets/sprint-21/PD-3783-minimum-bill-consumption/PD-3783-开发方案.md)**（已同步更新）
   - 补齐 `QuantumCardActiveCardBillServiceImpl.calculateMonthlyActiveCardFee` 优先查 `account_fee_item(QuantumCardActiveFee)`、兜底老表的改造点（一次覆盖 API 客户 & 直客活跃卡月费）；
   - 明确与 `PD-3266`（写入截断）和 `PD-3580`（无原始订单月结费清算落库）的三方职责边界。

我想说
1.PD-3580-开发方案.md
任务123都没什么大问题就是 
我们在生成月账单后才写入api_client_transaction这个表

2.PD-3783-开发方案.md里我们要明确兼容
活跃卡费（API + 直客）、KYC 费、KYC-PM 费 这几个fee要兼容新老费率 而不是只有一个活跃卡fee





