# syncAccountOtherData 客户同步缺失分析报告

- **分析日期**：2026-12-09
- **涉及代码**：`ApiClientTransactionServiceImpl#syncAccountOtherData`、`MonthlyFeeSourceRoutingService#truncateStatementMonthMap`
- **同步时间窗口**：`2026-12-08 00:00:00` ~ `2026-12-09 00:00:00`
- **排查账户**：
  - `02497802-9ad3-42d8-bd32-f06907538dd4`
  - `0ee0926f-0b4f-48e6-8665-e99f6307df33`

---

## 一、结论摘要

| 账户 ID | `operationLog` 月结记录 | 常规费用老月结同步 | Scheme Fee（`SYSTEM_FEE_COLLECT`）同步 | 最终结论 |
| --- | --- | --- | --- | --- |
| `02497802-9ad3-42d8-bd32-f06907538dd4` | 无任何 `statementType` 记录（0 行） | **跳过**（无月结区间） | **跳过**（无月结区间） | 缺乏月结配置操作日志，被前置过滤 |
| `0ee0926f-0b4f-48e6-8665-e99f6307df33` | 有 4 条记录，首次切 `Monthly` 时间为 `2026-12-08 20:08:18.563` | **跳过**（新费率早在 `2026-12-08 12:30:52.564` 已生效，截断后无老月结区间） | **已执行**（未配置新表 Scheme Fee），但 `qbit_card_transaction` 查出 **0 行** | 常规走新表属预期；Scheme Fee 未同步出数据是因为源表无匹配交易 |

---

## 二、逐账户排查详情

### 1. 账户 `02497802-9ad3-42d8-bd32-f06907538dd4`

在 `syncAccountOtherData` 第一步调用 `getApiStatementMonthDateMap(accountIds)` 查询 `operationLog`：

```sql
SELECT "createTime" as "startTime",
       "recordId" as "accountId",
       data->'params'->'operationContent'->>'statementType' AS statement_type
FROM "operationLog"
WHERE "deleteTime" is null
  AND "operationAccountType" = 'ApiClient'
  AND "businessType" IN ('OpenApiAdmin')
  AND "data"->>'operationType' IN ('OPEN_API_CLIENT_CREATION','UPDATE_CONFIG','UPDATE_DISCOUNT_CONFIG')
  AND "data"->'params'->'operationContent'->>'statementType' IS NOT NULL
  AND "recordId" IN ('02497802-9ad3-42d8-bd32-f06907538dd4', '0ee0926f-0b4f-48e6-8665-e99f6307df33')
ORDER BY "createTime" DESC
```

- **查询结果**：共返回 4 行，**全部属于 `0ee0926f-0b4f-48e6-8665-e99f6307df33`**，`02497802-9ad3-42d8-bd32-f06907538dd4` 返回 0 行。
- **代码行为**：`rawStatementMonthMap` 中不包含该账户，因此后续的常规老月结同步与 Scheme Fee 同步都不会纳入该账户。

---

### 2. 账户 `0ee0926f-0b4f-48e6-8665-e99f6307df33`

#### （1）月结区间时间线（由 `operationLog` 推导）

| 变更时间（`+08`） | `statementType` | 推导出的区间 | 是否保留为月结区间 |
| --- | --- | --- | --- |
| `2026-12-08 20:08:18.563` | `Monthly` | `2026-12-08 20:08:18.563` ~ `2026-12-08 20:08:27.628` | 保留 |
| `2026-12-08 20:08:27.628` | `Realtime` | `2026-12-08 20:08:27.628` ~ `2026-12-08 20:08:34.217` | 过滤 |
| `2026-12-08 20:08:34.217` | `Monthly` | `2026-12-08 20:08:34.217` ~ `2026-12-09 12:23:38.954` | 保留 |
| `2026-12-09 12:23:38.954` | `Realtime` | `2026-12-09 12:23:38.954` ~ `2099-01-01 00:00:00` | 过滤 |

> 关键事实：该账户是在 **`2026-12-08 20:08:18.563`** 才首次切换为 `Monthly`（月结）。

#### （2）常规费用同步为什么跳过（正常预期）

第二步调用 `monthlyFeeSourceRoutingService.truncateStatementMonthMap(rawStatementMonthMap, false, startDate, endDate)` 查询 `account_fee_item` 中 24 项常规量子卡费用：

- **SQL 返回**：`effectiveTime = MIN(GREATEST(effective_time, create_time)) = 2026-12-08 12:30:52.564023+08`。
- **截断逻辑**：
  - 新费率切入时刻为 `2026-12-08 12:30:52.564`；
  - 账户最早的月结区间起点为 `2026-12-08 20:08:18.563`；
  - 由于 **新费率切入时间（12:30:52）早于首次月结时间（20:08:18）**，在切入新费率之前不存在任何老月结区间，截断后 `truncatedStatementMonthMap` 为空。
- **日志佐证**：
  ```text
  syncAccountOtherData 常规费用无满足条件的老月结同步账户，跳过常规同步。totalAccounts=2, startDate=2026-12-08 00:00:00, endDate=2026-12-09 00:00:00
  ```
- **结论**：属于**正常的新老费率互斥控制**——该账户的常规手续费已全部由新表 `account_fee_transaction` 承载，不再写入老表 `api_client_transaction`。

#### （3）Scheme Fee（`SYSTEM_FEE_COLLECT`）为什么同步出 0 条

第三步调用 `monthlyFeeSourceRoutingService.truncateStatementMonthMap(rawStatementMonthMap, true, startDate, endDate)` 查询 `account_fee_item` 中 8 项 Scheme Fee：

- **SQL 返回**：`Total: 0`（该账户尚未配置新表 Scheme Fee）。
- **日志佐证**：该账户成功进入 Scheme Fee 同步逻辑：
  ```text
  syncAccountOtherData 开始 Scheme Fee（SYSTEM_FEE_COLLECT）同步。totalAccounts=2, schemeSyncAccounts=1, startDate=2026-12-08 00:00:00, endDate=2026-12-09 00:00:00
  ```
- **查源交易 SQL 返回 0 行**：
  ```sql
  SELECT ...
  FROM "qbit_card_transaction"
  WHERE "deleteTime" IS NULL
    AND (
      "accountId"::UUID IN (
        SELECT rel.account_id::UUID
        FROM api_account_relation rel
        WHERE rel.root_id IN ('0ee0926f-0b4f-48e6-8665-e99f6307df33')
      )
      AND "businessType" IN ('System_Fee', 'Consumption', 'Credit', 'Refund', 'Reversal')
      AND "completeTime" BETWEEN '2026-12-08 00:00:00' AND '2026-12-09 00:00:00'
    )
  ORDER BY "id" ASC
  LIMIT 2500
  ```
  返回 `Total: 0`，因此没有交易可落库。

---

## 三、源码定位

- 同步主入口：[ApiClientTransactionServiceImpl.java](file:///Users/martinjiang/IdeaProjects/qbit-assets/qbit-core/src/main/java/com/qbit/openapi/service/impl/ApiClientTransactionServiceImpl.java#L1216-L1264)（`syncAccountOtherData`）
- 月结区间组装：[ApiClientTransactionServiceImpl.java](file:///Users/martinjiang/IdeaProjects/qbit-assets/qbit-core/src/main/java/com/qbit/openapi/service/impl/ApiClientTransactionServiceImpl.java#L1284-L1315)（`getApiStatementMonthDateMap`）
- 新费率切入截断：[MonthlyFeeSourceRoutingService.java](file:///Users/martinjiang/IdeaProjects/qbit-assets/qbit-core/src/main/java/com/qbit/openapi/service/MonthlyFeeSourceRoutingService.java#L140-L179)（`queryEarliestMigrateTimeMap` / `truncateStatementMonthMap`）

---

## 四、建议进一步核对的 SQL

如果预期 `0ee0926f-0b4f-48e6-8665-e99f6307df33` 在 `2026-12-08` 应有 Scheme Fee 交易，或预期 `02497802-9ad3-42d8-bd32-f06907538dd4` 应为月结账户，可执行以下 SQL 核实：

```sql
-- 1. 检查 02497802-9ad3-42d8-bd32-f06907538dd4 的配置与操作日志
SELECT * FROM "open_api_client_config" WHERE "client_id" = '02497802-9ad3-42d8-bd32-f06907538dd4';
SELECT "createTime", "operationAccountType", "businessType", "data"->>'operationType' AS op_type, "data"
FROM "operationLog"
WHERE "recordId" = '02497802-9ad3-42d8-bd32-f06907538dd4'
  AND "deleteTime" IS NULL
ORDER BY "createTime" DESC;

-- 2. 检查 0ee0926f-0b4f-48e6-8665-e99f6307df33 下的子账户关系及 12-08 附近卡交易
SELECT account_id, root_id, delete_time
FROM api_account_relation
WHERE root_id = '0ee0926f-0b4f-48e6-8665-e99f6307df33';

SELECT "id", "accountId", "businessType", "status", "transactionTime", "completeTime"
FROM "qbit_card_transaction"
WHERE "deleteTime" IS NULL
  AND (
    "accountId" = '0ee0926f-0b4f-48e6-8665-e99f6307df33'
    OR "accountId"::UUID IN (
      SELECT rel.account_id::UUID
      FROM api_account_relation rel
      WHERE rel.root_id = '0ee0926f-0b4f-48e6-8665-e99f6307df33'
    )
  )
  AND "transactionTime" >= '2026-12-07 00:00:00'
ORDER BY "transactionTime" DESC
LIMIT 50;
```
