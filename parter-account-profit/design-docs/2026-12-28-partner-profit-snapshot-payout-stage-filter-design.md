# 合伙人客户毛利快照返佣阶段与归属过滤方案

## 摘要

调整合伙人客户毛利近 6 个月估算视图及月度快照输入范围，排除空值或全零 UUID 的无效合伙人归属。当前视图新增 `commission_stage` 输出字段，并保留 `open_api/month_receivable` 应收明细，将其标记为 `future_payout`。其他收入来源标记为 `current_payout`。batch 和 CDC 快照源查询只取当前阶段。

## 背景与现状

- `batch/dws_partner_account_profit_snapshot-batch-sql.sql` 和 `cdc/dws_partner_account_profit_snapshot-month-cdc-sql.sql` 均从 `dws.mv_partner_account_profit_recent_estimate` 读取结果，并按 `settlement_month`、合伙人归属和账单来源过滤。
- 物化视图此前最终输出不含 `commission_stage`，快照主表也没有该字段。本次只给物化视图增加该字段，快照表结构不变。
- 物化视图保留 `open_api/month_receivable`，将它标记为 `api_monthly_billing/future_payout`。后续收入、成本及毛利计算保留该阶段标记；batch 和 CDC 读取快照输入时通过 `commission_stage = 'current_payout'` 排除未来应收。
- 物化视图输出包含 `root_account_referral_id`，当前最终查询未统一排除空值。

## 目标

1. 物化视图输出 `commission_stage = 'current_payout'`，batch 和 CDC 快照源查询按该字段过滤。
2. 物化视图最终输出排除 `root_account_referral_id IS NULL` 的记录。
3. 批处理和月度 CDC 快照的输入查询都显式排除空合伙人归属，防止后续视图行为变化时写入无归属快照。
4. 保持快照主表与详情表的现有字段及粒度不变，不新增 `commission_stage` 列。

## 设计方案

### 阶段过滤

物化视图最终输出新增 `commission_stage`，当前视图保留的记录标记为 `'current_payout'`。由于快照表不需要保存阶段字段，batch 和 CDC 仅在源查询 WHERE 条件中筛选该字段，不修改快照表 schema。销售佣金视图里的 `commission_stage` 仍是产品汇总 SQL 使用的独立来源字段。

### 合伙人归属过滤

物化视图最终输出增加 `root_account_referral_id IS NOT NULL` 且不等于全零 UUID 的条件。批处理和月度 CDC 的源查询也增加相同条件，主表聚合与详情写入共用受限后的源数据，确保二者口径一致。

### 影响范围

- 更新物化视图 SQL。
- 更新 batch 快照 SQL。
- 更新月度 CDC 快照 SQL。
- 不修改表 DDL，不新增快照列，不改变快照 ID、主键、粒度和分区。
- 对历史数据不自动回刷或删除，若需重建既有快照，应单独安排补跑。

## 验证方案

1. 静态检查所有快照源查询均含 `root_account_referral_id IS NOT NULL`。
2. 静态检查物化视图输出 `commission_stage`，并且最终查询排除空值和全零 UUID 的 `root_account_referral_id`。
3. 检查 batch 与 CDC 的主表和详情表仍读取同一组 `source_profit` 数据。
4. 在具备数据库环境时抽样核对结果中无空合伙人归属，并核对阶段过滤前后汇总差异。

## 待评审

请评审以下口径后再进入实现：

- `commission_stage = 'current_payout'` 的阶段值在物化视图中按当前收入基础层口径生成；销售佣金视图的产品汇总仍使用其自身的阶段字段。
- 用户截图显示的数据库物化视图与本地 SQL 输出不一致，部署更新后需刷新物化视图并验证新字段。
- 已有快照是否需要在上线后安排重跑或清理。

## Crypto 收入对账修正

对账发现 partner 视图把 `crypto_connect_income` 当作专项扣减，从 `crypto_connect/main` 有效收入中重复扣除。销售佣金视图已有注释确认这两个指标是同一笔加密收入。实现中移除该 crypto 扣减，仅保留 `qbit_card_collection_fee` 专项扣减。
