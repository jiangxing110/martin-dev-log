# Sprint 22 销售业绩与佣金看板 V2 Postman 自测接口文档

- Created Time: 2026-12-20 12:01:00
- Updated Time: 2026-12-20 12:01:00
- 对应方案：[销售收入与佣金看板整体开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E9%94%80%E5%94%AE%E6%94%B6%E5%85%A5%E4%B8%8E%E4%BD%A3%E9%87%91%E7%9C%8B%E6%9D%BF%E6%95%B4%E4%BD%93%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md)
- 联调文档：[Sprint22-前后端联调测试文档.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E5%BC%80%E5%8F%91%E8%AE%B0%E5%BD%95/Sprint22-%E5%89%8D%E5%90%8E%E7%AB%AF%E8%81%94%E8%B0%83%E6%B5%8B%E8%AF%95%E6%96%87%E6%A1%A3.md)

## 摘要

本文档用于开发本地 / 测试环境使用 Postman 逐个调用验证 Sprint 22 全部 **18 个后端接口**。每个接口均提供可直接复制的 URL、Header、请求体 JSON 及自测校验点。

---

## 全局配置（Postman 公共 Header）

| 配置项 | 值 | 说明 |
|---|---|---|
| Base URL | `http://localhost:8080` | 按实际环境替换（dev / test） |
| `Authorization` | `Bearer <你的后台登录Token>` | 全部接口必填 |
| `Content-Type` | `application/json` | 除 `1.5 表单上传 Excel` 外均使用 JSON |

> 建议测试前准备 2 个账号 Token：**财务/BI 或超管 Token**（测全量与财务调整）+ **普通销售 Token**（测行级权限隔离）。

---

## 一、财务调整（Finance Adjustments，8 个接口）

### 1.1 分页查询财务调整台账 + 顶部汇总卡
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/finance-adjustment/page`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11-01",
  "departmentId": null,
  "saleId": null,
  "rootAccountId": null,
  "product": null,
  "channel": null,
  "adjustmentType": null,
  "keyword": "",
  "pagination": {
    "current": 1,
    "size": 20
  }
}
```
- **自测校验点**：
  - `data.impact` 返回顶部 3 张卡数据（`totalRevenueDelta`、`totalEffectiveRevenueDelta`、`totalGpDelta`）；
  - `data.page` 为标准 `IPage`（`records / total / current / size`），每条记录带 `account`、`saleName`、`productName`。

---

### 1.2 查询单条财务调整详情
- **Method & URL**：`GET {{baseUrl}}/api/admin/sale/finance-adjustment/{id}`
  - 示例：`GET http://localhost:8080/api/admin/sale/finance-adjustment/1870000000000000001`
- **自测校验点**：
  - 存在的 ID 返回完整记录；不存在的 ID 返回 `404`，错误码 `11010101061`。

---

### 1.3 手工新建财务调整（提交即 Approved）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/finance-adjustment/create`
- **Request Body（正常用例：`qbit_card` + `IQ`）**：
```json
{
  "rootAccountId": "请替换为真实客户ID",
  "saleId": "请替换为真实销售ID",
  "amId": null,
  "product": "qbit_card",
  "channel": "IQ",
  "businessDate": "2026-11-15",
  "adjustmentType": "CUSTOMER_REBATE",
  "revenueDelta": 1000.00,
  "rebateDelta": 150.00,
  "cogsDelta": 200.00,
  "collectionStatus": "collected",
  "sourceRef": "INV-202611-TEST-001",
  "reason": "2026年11月大客户返利调账测试"
}
```
- **异常自测用例**：
  1. 重复提交相同 `sourceRef` → 应返回 `400` / `11010101069`；
  2. `product = "qbit_card"` 且 `channel = null` → 应返回 `400` / `11010101064`；
  3. `product = "crypto"` 且 `channel = "IQ"` → 应返回 `400` / `11010101064`；
  4. `rootAccountId` 不存在 → 应返回 `400` / `11010101067`。
- **自测校验点**：返回 `status = "Approved"`、`effectiveRevenueDelta = 850.00`、`gpDelta = 650.00`、`adjustmentCode = "ADJ-xxxxxx"`。

---

### 1.4 实时修改财务调整（Update）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/finance-adjustment/update`
- **Request Body**：
```json
{
  "id": 1870000000000000001,
  "rootAccountId": "请替换为真实客户ID",
  "saleId": "请替换为真实销售ID",
  "amId": null,
  "product": "qbit_card",
  "channel": "IQ",
  "businessDate": "2026-11-15",
  "adjustmentType": "CUSTOMER_REBATE",
  "revenueDelta": 1200.00,
  "rebateDelta": 150.00,
  "cogsDelta": 200.00,
  "collectionStatus": "collected",
  "sourceRef": "INV-202611-TEST-001",
  "reason": "复核后更新收入变动金额"
}
```
- **自测校验点**：保持原 `sourceRef` 不报错（自动排除自身）；修改为另一条已有记录的 `sourceRef` 返回 `11010101069`。

---

### 1.5 Excel 导入预检（表单文件上传）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/finance-adjustment/imports/check`
- **Body 类型**：`form-data`
  - Key：`file`（类型选 `File`，选择 `.xlsx` 或 `.xls` 文件）
- **自测校验点**：返回 `importBatchNo`、`totalRows`、`validRows`、`errorRows`、`duplicateRefRows`、`canImport` 及逐行 `rows` 错误原因，**不落库**。

---

### 1.6 Excel 导入预检（阿里云 OSS 链接）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/finance-adjustment/imports/check`
- **Request Body（`application/json`）**：
```json
{
  "fileUrl": "https://qbit-test.oss-accelerate.aliyuncs.com/finance/adjustments_demo.xlsx"
}
```
- **异常自测用例**：传入非 `qbit*.oss-accelerate.aliyuncs.com` 域名或 `.csv` 链接 → 应返回 `400` / `11010101070`。

---

### 1.7 确认批量导入（`rows` 与 `fileUrl` 二选一）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/finance-adjustment/imports/confirm`
- **Request Body（方式 A：回传预检 `importBatchNo + rows`）**：
```json
{
  "importBatchNo": "IMP-20261115-TEST001",
  "rows": [
    {
      "rootAccountId": "请替换为真实客户ID",
      "saleId": "请替换为真实销售ID",
      "amId": "",
      "product": "qbit_card",
      "channel": "IQ",
      "businessDate": "2026-11-15",
      "adjustmentType": "CUSTOMER_REBATE",
      "revenueDelta": "500",
      "rebateDelta": "50",
      "cogsDelta": "100",
      "collectionStatus": "collected",
      "sourceRef": "INV-202611-IMP-001",
      "reason": "批量导入测试行"
    }
  ]
}
```
- **Request Body（方式 B：直接传 `fileUrl`）**：
```json
{
  "fileUrl": "https://qbit-test.oss-accelerate.aliyuncs.com/finance/adjustments_demo.xlsx"
}
```
- **异常自测用例**：同时传 `fileUrl` 与 `rows` → 返回 `400` / `11010101071`；任一行有错误 → 整批拒绝返回 `400` / `11010101072`。

---

### 1.8 异步导出财务调整台账
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/finance-adjustment/export`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11-01",
  "departmentId": null,
  "saleId": null,
  "product": null,
  "keyword": ""
}
```
- **自测校验点**：接口立即返回 `200`，站内导出通知收到 Excel 下载链接且包含 24 列数据。

---

## 二、总览页（Overview，3 个接口）

### 2.1 我的佣金钱包（复用 1.0 + 示意提成率）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/overview/wallet`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": "请替换为真实销售ID"
}
```
- **自测校验点**：`totalCommission` 与 1.0 `/api/admin/sale/commission/wallet` 一致；`illustrativeCommissionRate = totalCommission / totalGp`。

---

### 2.2 待发放佣金预测（Projected + Pending collection 10%）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/overview/payout-forecast`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": "请替换为真实销售ID"
}
```
- **自测校验点**：`pendingCollectionCommission = max(0, pendingCollectionGp) * 0.10`；`totalForecastCommission = projectedPayoutCommission + pendingCollectionCommission`。

---

### 2.3 全产品业绩 + 收入回款率 + 管理指标
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/overview/summary`
- **Request Body（全公司视图，超管/财务/BI）**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": null
}
```
- **自测校验点**：
  - `data.views` 固定返回 3 个元素：`ALL`、`COLLECTED`、`UNCOLLECTED`；
  - 核对公式：`COLLECTED.totalCogs + UNCOLLECTED.totalCogs == ALL.totalCogs`；
  - `data.collection` 返回 `collectionRate`、`dueDate`（次月 20 号）、`overdue`、`overdueRevenue`；
  - `data.management` 返回 `estimatedFiCost`、`negativeGpCustomerCount`、`lastRefreshDate`、`provisional`。

---

## 三、业务趋势页（Performance Trends，3 个接口）

### 3.1 顶部 3 卡 + 近 12 个月全 8 项指标趋势图
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/trends/chart`
- **Request Body（销售负责人多线对比）**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": null,
  "compareScope": "owner"
}
```
- **对比范围自测**：分别将 `compareScope` 改为 `"company"`（单线）、`"team"`（多团队对比，无同团队 Sale+AM 重复）、`"owner"`（多销售对比）。
- **自测校验点**：
  - 顶部 3 张 KPI：`currentGrossRevenue`、`currentEffectiveRevenue`、`currentGp` 及各自 `MomRate`；
  - `data.series[*]` 每条曲线同时包含全部 8 个 `List<SaleTrendVO>`：`grossProfit / grossRevenue / effectiveRevenue`（真实数据）与 `cardNetSpend / cryptoExchangeVolume / accountPayin / accountPayout / physicalCardIssuance`（0 值占位，`tpvPending = true`），时间轴从 `2026-01` 起连续无断月。

---

### 3.2 销售负责人业绩排名（分页）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/trends/owner-rank`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": null,
  "pagination": {
    "current": 1,
    "size": 20
  }
}
```
- **自测校验点**：按 `gp` 倒序排列，`rank` 从 1 递增，回填 `saleName` 与当前 `departmentName`。

---

### 3.3 销售负责人业绩排名（异步导出）
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/trends/owner-rank/export`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": null
}
```
- **自测校验点**：站内通知收到 Excel 下载链接，数据顺序与 `3.2` 完全一致。

---

## 四、客户页（Customers，4 个接口）

### 4.1 客户组合分页列表 + 顶部汇总卡
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/customers/page`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": null,
  "filterType": "ALL",
  "keyword": "",
  "pagination": {
    "current": 1,
    "size": 20
  }
}
```
- **筛选自测**：分别将 `filterType` 改为 `"GROWING"`、`"DECLINING"`、`"NEGATIVE_GP"`、`"OVERDUE"`，以及填入 `keyword`（客户 ID 或名称关键字）验证过滤与分页总数一致。

---

### 4.2 客户组合异步导出
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/customers/export`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": null,
  "filterType": "ALL",
  "keyword": ""
}
```

---

### 4.3 批量查询客户近 6 个月毛利缩略图
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/customers/sparklines`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": null,
  "rootAccountIds": [
    "请替换为客户ID_1",
    "请替换为客户ID_2"
  ]
}
```
- **异常自测**：`rootAccountIds` 传空数组 `[]` → 返回 `400` / `11010100522`。
- **自测校验点**：返回顺序与入参一致，每个客户 `points` 为近 6 个月（不早于 `2026-01`）的 `List<TrendVO>`。

---

### 4.4 客户 360 详情
- **Method & URL**：`POST {{baseUrl}}/api/admin/sale/performance/v2/customers/detail`
- **Request Body**：
```json
{
  "settlementMonth": "2026-11",
  "departmentId": null,
  "saleId": null,
  "rootAccountId": "请替换为真实客户ID"
}
```
- **异常自测**：`rootAccountId` 不传或为空 → 返回 `400` / `11010100522`。
- **自测校验点**：`productContributions` 的毛利之和等于 `currentGp`；`gpTrend` 为近 12 个月 `List<TrendVO>`；`ytdGp` 为当年累计毛利；`unbilledUnsupported = true`、`tpvPending = true`。
