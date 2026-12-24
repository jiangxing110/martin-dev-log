# Sprint 22 销售业绩与佣金看板 V2 前后端联调测试文档

- Created Time: 2026-12-20 11:58:00
- Updated Time: 2026-12-24 21:18:00
- 对应方案：[销售收入与佣金看板整体开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E9%94%80%E5%94%AE%E6%94%B6%E5%85%A5%E4%B8%8E%E4%BD%A3%E9%87%91%E7%9C%8B%E6%9D%BF%E6%95%B4%E4%BD%93%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md)
- 配套自测文档：[Sprint22-Postman自测接口文档.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E5%BC%80%E5%8F%91%E8%AE%B0%E5%BD%95/Sprint22-Postman%E8%87%AA%E6%B5%8B%E6%8E%A5%E5%8F%A3%E6%96%87%E6%A1%A3.md)
- Excel 导入模板：[财务调整批量导入模板.xlsx](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E5%BC%80%E5%8F%91%E8%AE%B0%E5%BD%95/%E8%B4%A2%E5%8A%A1%E8%B0%83%E6%95%B4%E6%89%B9%E9%87%8F%E5%AF%BC%E5%85%A5%E6%A8%A1%E6%9D%BF.xlsx)

## 摘要

本文档覆盖 Sprint 22 四个模块共 **18 个后端接口**（财务调整 8 个、总览 4 个、业务趋势 3 个、客户 3 个），提供统一认证/分页/错误码约定、**全部 18 个接口可直接执行的 `curl` 调用示例**、前端交互联动规则及联调验收用例清单。

---

## 一、全局联调约定

### 1. 环境变量准备（执行下方 `curl` 前先设置）
```bash
export BASE_URL="http://localhost:8080"
export TOKEN="<your-admin-bearer-token>"
```

### 2. 基础配置与认证
- **统一响应外壳**：`Result<T>`（`code` / `message` / `data`）。
- **认证 Header**：`Authorization: Bearer ${TOKEN}`（与现有管理端登录态一致）。
- **角色与数据权限**：
  - `财务调整`：仅 **财务 / BI** 角色可访问。
  - `总览 / 业务趋势 / 客户`：**财务 / BI / 销售** 角色可访问；行级数据范围由后端强制校验（超管/财务/BI 支持全公司；主管仅限权限部门及下属；普通销售仅限本人，不传 `departmentId` 与 `saleId` 时自动收口）。
- **分页规范（对齐 `CommonBasePage + IPage`）**：
  ```json
  "pagination": { "current": 1, "size": 20 }
  ```
- **统一顶栏筛选字段（总览 / 业务趋势 / 客户 3 页完全共用 `SalesPerformanceQueryDTO`）**：
  - `settlementMonth`（必填，格式 `yyyy-MM`，如 `2026-11`，最早支持 `2026-01`）
  - `departmentId`（可选，团队/部门 ID，由后端递归展开子部门实时解析销售）
  - `saleId`（可选，销售负责人或 AM ID）
- **金额与比率格式**：
  - 金额单位统一为 **USD**；
  - 比率（毛利率、回款率、环比、示意提成率）统一返回 **4 位小数**（如 `0.4760` 表示 `+47.60%`），环比基数 `<= 0` 时返回 `null`（前端展示 `-`）。
- **异步导出机制（3 个导出接口共用）**：
  - 调用 `/export` 后接口立即返回成功，后台线程池生成 Excel 上传 OSS 后通过现有站内消息推送下载链接。

---

## 二、模块一：财务调整（Finance Adjustments，仅财务/BI）

基础路径：`/api/admin/sale/finance-adjustment`

| 序号 | 接口 | 方法 | 说明 |
|---|---|---|---|
| 1 | `/page` | `POST` | 分页列表 + 顶部 3 张影响汇总卡合并返回 |
| 2 | `/{id}` | `GET` | 查询单条调账详情 |
| 3 | `/create` | `POST` | 手工新建（提交即 `Approved` 生效，无审批流） |
| 4 | `/update` | `POST` | 实时修改（乐观锁 `@Version` 防并发覆盖） |
| 5 | `/imports/check` | `POST` | 表单上传 Excel 预检（`multipart/form-data`，字段名 `file`） |
| 6 | `/imports/check` | `POST` | OSS 链接下载 Excel 预检（`application/json`，传 `fileUrl`） |
| 7 | `/imports/confirm` | `POST` | 确认批量导入（`importBatchNo + rows` 或 `fileUrl` 二选一，整批原子落库） |
| 8 | `/export` | `POST` | 按筛选条件异步导出 Excel（`ExportEnum.FINANCE_ADJUSTMENT`） |

### 关键联调规则
1. **枚举与联动校验**：
   - `product`：`qbit_card` / `crypto` / `group_account` / `global_payouts` / `acquiring` / `treasury` / `open_api` / `other`。
   - `channel`：**仅当 `product = qbit_card` 时必填且限定 `IQ / BB / BZ`**；其他产品必须留空。
   - `adjustmentType`（9 项）：`API_INTEGRATION_FEE`、`COMPLIANCE_FEE`、`CARD_DESIGN_FEE`、`PHYSICAL_CARD_SALES`、`SSL_CERTIFICATE_FEE`、`BILLING_WAIVER`、`CUSTOMER_COMPENSATION`、`CUSTOMER_REBATE`（新增）、`MANUAL_CORRECTION`。
   - `collectionStatus`：`unpaid` / `unbilled` / `collected` / `na`（默认 `na`）。
   - `sourceRef`：必填，未删除记录全局唯一；修改时自动排除自身。
2. **衍生金额公式**：
   - `effectiveRevenueDelta = revenueDelta - rebateDelta`
   - `gpDelta = effectiveRevenueDelta - cogsDelta`
3. **Excel 静态模板列顺序（第 1 行为表头，第 2 行起为数据，最多 2000 行 / 20MB）**：
   `rootAccountId | saleId | amId | product | channel | businessDate | adjustmentType | revenueDelta | rebateDelta | cogsDelta | collectionStatus | sourceRef | reason`
4. **OSS 链接安全限制**：仅放行 `https://qbit*.oss-accelerate.aliyuncs.com` 且后缀为 `.xlsx` 或 `.xls`。

### 接口 1：`POST /api/admin/sale/finance-adjustment/page`（分页 + 顶部影响汇总）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/finance-adjustment/page" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-12-01",
    "departmentId": null,
    "saleId": null,
    "product": "qbit_card",
    "channel": "BB",
    "adjustmentType": "CUSTOMER_REBATE",
    "keyword": "",
    "pagination": {
      "current": 1,
      "size": 20
    }
  }'
```
返回 `data` 包含：
- `impact`：`totalCount`、`totalRevenueDelta`、`totalRebateDelta`、`totalEffectiveRevenueDelta`、`totalCogsDelta`、`totalGpDelta`
- `page`：标准 `IPage<FinanceAdjustmentVO>`（含 `records` / `total` / `current` / `size`，其中 `id` 序列化为字符串，`createTime / updateTime` 序列化为毫秒时间戳）

### 接口 2：`GET /api/admin/sale/finance-adjustment/{id}`（查询单条详情）
```bash
curl -X GET "${BASE_URL}/api/admin/sale/finance-adjustment/1870000000000000001" \
  -H "Authorization: Bearer ${TOKEN}"
```

### 接口 3：`POST /api/admin/sale/finance-adjustment/create`（手工新建）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/finance-adjustment/create" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "rootAccountId": "032df89a-2326-4595-bebf-d50f6ab43858",
    "saleId": "2d54d013-2997-4e11-9644-20c5ff9e1c9b",
    "amId": null,
    "product": "qbit_card",
    "channel": "BB",
    "businessDate": "2026-12-15",
    "adjustmentType": "CUSTOMER_REBATE",
    "revenueDelta": 0,
    "rebateDelta": 500.00,
    "cogsDelta": 0,
    "collectionStatus": "collected",
    "sourceRef": "ADJ-TEST-202612-001",
    "reason": "2026年12月量子卡BB渠道大客户阶梯返利"
  }'
```

### 接口 4：`POST /api/admin/sale/finance-adjustment/update`（实时修改）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/finance-adjustment/update" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "id": 1870000000000000001,
    "rootAccountId": "032df89a-2326-4595-bebf-d50f6ab43858",
    "saleId": "2d54d013-2997-4e11-9644-20c5ff9e1c9b",
    "amId": null,
    "product": "qbit_card",
    "channel": "BB",
    "businessDate": "2026-12-15",
    "adjustmentType": "CUSTOMER_REBATE",
    "revenueDelta": 0,
    "rebateDelta": 650.00,
    "cogsDelta": 0,
    "collectionStatus": "collected",
    "sourceRef": "ADJ-TEST-202612-001",
    "reason": "更正2026年12月阶梯返利金额为650 USD"
  }'
```

### 接口 5：`POST /api/admin/sale/finance-adjustment/imports/check`（表单上传 Excel 预检）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/finance-adjustment/imports/check" \
  -H "Authorization: Bearer ${TOKEN}" \
  -F "file=@/path/to/财务调整批量导入模板.xlsx"
```

### 接口 6：`POST /api/admin/sale/finance-adjustment/imports/check`（OSS 链接预检）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/finance-adjustment/imports/check" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "fileUrl": "https://qbit-test.oss-accelerate.aliyuncs.com/finance/finance_adjustment_202612.xlsx"
  }'
```

### 接口 7：`POST /api/admin/sale/finance-adjustment/imports/confirm`（确认批量导入）
**方式 A：回传预检批次号与行数据（`importBatchNo + rows`）**
```bash
curl -X POST "${BASE_URL}/api/admin/sale/finance-adjustment/imports/confirm" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "importBatchNo": "FA202612241030001234",
    "rows": [
      {
        "rootAccountId": "032df89a-2326-4595-bebf-d50f6ab43858",
        "saleId": "2d54d013-2997-4e11-9644-20c5ff9e1c9b",
        "amId": "",
        "product": "qbit_card",
        "channel": "BB",
        "businessDate": "2026-12-15",
        "adjustmentType": "CUSTOMER_REBATE",
        "revenueDelta": "0",
        "rebateDelta": "500.00",
        "cogsDelta": "0",
        "collectionStatus": "collected",
        "sourceRef": "IMPORT-202612-001",
        "reason": "2026年12月量子卡BB渠道大客户阶梯返利"
      }
    ]
  }'
```

**方式 B：直接传 OSS 文件链接（`fileUrl`）**
```bash
curl -X POST "${BASE_URL}/api/admin/sale/finance-adjustment/imports/confirm" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "fileUrl": "https://qbit-test.oss-accelerate.aliyuncs.com/finance/finance_adjustment_202612.xlsx"
  }'
```

### 接口 8：`POST /api/admin/sale/finance-adjustment/export`（异步导出）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/finance-adjustment/export" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-12-01",
    "departmentId": null,
    "saleId": null,
    "product": null,
    "channel": null,
    "adjustmentType": null,
    "keyword": ""
  }'
```

---

## 三、模块二：总览页（Overview，财务 / BI / 销售）

基础路径：`/api/admin/sale/performance/v2/overview`

| 序号 | 接口 | 方法 | 说明 |
|---|---|---|---|
| 9 | `/wallet` | `POST` | 我的佣金钱包（按筛选月的**上个月**复用 1.0，如选 `2026-11` 查 `2026-10` 返佣 + 反算 `illustrativeCommissionRate`） |
| 10 | `/payout-forecast` | `POST` | 待发放佣金预测（1.0 `next_payout` + V2 待回款毛利 × 10%） |
| 11 | `/summary` | `POST` | 全产品业绩（3 组口径 List）+ 收入回款率 & 20 号逾期 + 管理指标 |
| 12 | `/business-metrics` | `POST` | 总览页业务量四卡（量子卡净消费、加密兑换 OnRamp/OffRamp、账户收付款、实体卡发行与已订购） |

### 前端联动要点
- **`/summary` 秒切 Tab**：后端一次返回 `views`（固定顺序 3 个对象：`viewType = ALL / COLLECTED / UNCOLLECTED`），前端切换「应计总额 / 已回款部分 / 未回款部分」时**不发新请求**。
- **20 号逾期判定**：`collection.dueDate` 为结算月次月 20 日；过 20 号且 `uncollectedEffectiveRevenue > 0` 时 `collection.overdue = true` 且 `overdueRevenue = uncollectedEffectiveRevenue`。
- **暂定标识**：`management.provisional = true`（次月 8 号前）时，前端右上角展示「暂定」标签及 `management.lastRefreshDate`。

### 接口 9：`POST /api/admin/sale/performance/v2/overview/wallet`（我的佣金钱包）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/overview/wallet" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null
  }'
```

### 接口 10：`POST /api/admin/sale/performance/v2/overview/payout-forecast`（待发放佣金预测）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/overview/payout-forecast" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null
  }'
```

### 接口 11：`POST /api/admin/sale/performance/v2/overview/summary`（全产品业绩 + 回款率 + 管理指标）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/overview/summary" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null
  }'
```

### 接口 12：`POST /api/admin/sale/performance/v2/overview/business-metrics`（总览页业务量四卡）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/overview/business-metrics" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null
  }'
```

---

## 四、模块三：业务趋势页（Performance Trends，财务 / BI / 销售）

基础路径：`/api/admin/sale/performance/v2/trends`

| 序号 | 接口 | 方法 | 说明 |
|---|---|---|---|
| 12 | `/chart` | `POST` | 顶部 3 张 KPI 卡（含环比）+ 近 12 个月全 8 项指标 `List<SaleTrendVO>` |
| 13 | `/owner-rank` | `POST` | 销售负责人业绩排名分页（按毛利倒序，`IPage`） |
| 14 | `/owner-rank/export` | `POST` | 销售负责人业绩排名异步导出（`ExportEnum.SALES_OWNER_RANK`） |

### 前端联动要点
- **一次返回全 8 项指标秒切**：`/chart` 返回 `series` 列表，每条线对象 `SalesPerformanceTrendSeriesVO` 包含 `seriesId`、`seriesName` 以及全部 8 个 `List<SaleTrendVO>` 字段（`grossProfit / grossRevenue / effectiveRevenue / cardNetSpend / cryptoExchangeVolume / accountPayin / accountPayout / physicalCardIssuance`），前端切「指标」下拉框时**纯本地切换，不发请求**。
- **对比范围（`compareScope`）**：
  - `company`：单线汇总；
  - `team`：按当前所属团队拆分多条对比曲线；
  - `owner`：按销售负责人拆分多条对比曲线（按当期毛利倒序）。
- **TPV 5 项已全部接入**：`cardNetSpend / cryptoExchangeVolume / accountPayin / accountPayout / physicalCardIssuance` 均返回真实月度数据（取自 `dws.dws_sales_business_metric_daily_p`，实体卡趋势不含单独统计的 `ORDERED`）。

### 接口 12：`POST /api/admin/sale/performance/v2/trends/chart`（顶部 KPI + 近 12 个月趋势图）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/trends/chart" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null,
    "compareScope": "owner"
  }'
```

### 接口 13：`POST /api/admin/sale/performance/v2/trends/owner-rank`（销售负责人业绩排名分页）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/trends/owner-rank" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null,
    "pagination": {
      "current": 1,
      "size": 20
    }
  }'
```

### 接口 14：`POST /api/admin/sale/performance/v2/trends/owner-rank/export`（销售排名异步导出）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/trends/owner-rank/export" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null
  }'
```

---

## 五、模块四：客户页（Customers，财务 / BI / 销售）

基础路径：`/api/admin/sale/performance/v2/customers`

| 序号 | 接口 | 方法 | 说明 |
|---|---|---|---|
| 15 | `/page` | `POST` | 客户组合分页（默认 20 条/页，内置当前页客户近 6 月毛利缩略图 `gpTrend`）+ 顶部汇总统计卡合并返回 |
| 16 | `/export` | `POST` | 客户组合异步导出（`ExportEnum.SALES_CUSTOMER_PORTFOLIO`） |
| 17 | `/detail` | `POST` | 客户 360 详情（本期/YTD 毛利、近 12 月毛利与有效收入双趋势 `gpTrend / effectiveRevenueTrend`、产品贡献、回款/逾期） |

### 前端联动要点
- **一次请求出齐缩略图（无 N+1）**：`/page` 内部在截取当前页 20 条客户后，自动发 1 次批量 SQL 回填每行 `gpTrend`（近 6 个自然月 `List<TrendVO>`），前端无需再发二次请求。
- **客户 360 底部 4 张业务量卡已接入**：通过 `businessMetrics` 返回量子卡净消费额、加密货币兑换额（含 `OnRamp / OffRamp` 及环比）、全球账户入金/出金（含法币与加密电汇及环比）及实体卡发行量（按 `card_style` 分项 + 单独统计的 `physicalCardOrderedCount`，不做环比）；`unbilledUnsupported = true`（未开票暂不支持）。
- **快捷筛选标签（`filterType`，不传默认 `ALL`，同时用于 `/page` 与 `/export`）**：

| 枚举值 | 前端标签含义 | 后端判定逻辑 |
|---|---|---|
| `ALL`（默认） | 全部客户 | 不过滤，返回当前月份及权限范围内的全部客户 |
| `GROWING` | 毛利增长客户 | 本期毛利环比 `gpMomRate > 0`（本期毛利高于上期，且上期毛利 > 0） |
| `DECLINING` | 毛利下降客户 | 本期毛利环比 `gpMomRate < 0`（本期毛利低于上期，且上期毛利 > 0） |
| `NEGATIVE_GP` | 负毛利客户 | 本期毛利润 `gp < 0`（成本大于有效收入的亏损客户） |
| `OVERDUE` | 逾期未回款客户 | `overdue = true`（已过结算月次月 20 号，且当期未回款有效收入 > 0） |

### 接口 15：`POST /api/admin/sale/performance/v2/customers/page`（客户组合分页 + 顶部汇总卡）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/customers/page" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null,
    "filterType": "ALL",
    "keyword": "",
    "pagination": {
      "current": 1,
      "size": 20
    }
  }'
```

### 接口 16：`POST /api/admin/sale/performance/v2/customers/export`（客户组合异步导出）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/customers/export" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null,
    "filterType": "ALL",
    "keyword": ""
  }'
```

### 接口 17：`POST /api/admin/sale/performance/v2/customers/detail`（客户 360 详情）
```bash
curl -X POST "${BASE_URL}/api/admin/sale/performance/v2/customers/detail" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "settlementMonth": "2026-11",
    "departmentId": null,
    "saleId": null,
    "rootAccountId": "032df89a-2326-4595-bebf-d50f6ab43858"
  }'
```

---

## 六、业务错误码对照表

| 错误码 | HTTP 状态 | 场景 |
|---|---|---|
| `11010100522` | `400` | 通用参数异常（如 `/detail` 缺 `rootAccountId`） |
| `11010101009` | `403` | 未登录 / 无访问权限 |
| `11010101010` | `400` | 业务月份早于 V2 数据起始月（`2026-01`） |
| `11010101011` | `403` | 无权查看目标部门或目标销售数据 |
| `11010101012` / `11010101013` | `400` | 结算月份格式或值无效（需 `yyyy-MM`） |
| `11010101061` | `404` | 财务调整记录不存在 |
| `11010101062` | `409` | 财务调整记录乐观锁并发冲突，请刷新后重试 |
| `11010101063` | `400` | 财务调整产品编码无效 |
| `11010101064` | `400` | 财务调整渠道无效（Card 必填 IQ/BB/BZ，非 Card 不可填） |
| `11010101065` | `400` | 财务调整类型无效 |
| `11010101066` | `400` | 财务调整回款状态无效 |
| `11010101067` | `400` | 财务调整关联客户不存在 |
| `11010101068` | `400` | 财务调整关联销售或 AM 用户不存在 |
| `11010101069` | `400` | 财务调整来源编号已存在，不能重复提交 |
| `11010101070` | `400` | 财务调整导入文件无效（格式/体积/OSS 链接/行数超限） |
| `11010101071` | `400` | 财务调整导入确认参数无效（`fileUrl` 与 `rows` 须二选一） |
| `11010101072` | `400` | 财务调整导入校验未通过，存在错误行拒绝整批导入 |

---

## 七、联调测试 Checklist

- [ ] **权限隔离**：普通销售账号访问 `/finance-adjustment/*` 被拦截；访问 `/overview/summary` 传入其他团队 `departmentId` 返回 `403 (11010101011)`；不传筛选条件时自动只返回本人数据。
- [ ] **财务调整全链路**：新建 `qbit_card + BB` 成功且直接 `Approved`；新建 `crypto + BB` 返回 `11010101064`；重复 `sourceRef` 返回 `11010101069`；`Update` 修改后列表与顶部 3 张影响卡实时变化；Excel 上传预检定位错误行号，全通过后确认导入整批落库。
- [ ] **总览页对账**：`/wallet` 总返佣金与 1.0 完全一致且 `illustrativeCommissionRate = totalCommission / totalGp`；`/summary` 的 `COLLECTED.cogs + UNCOLLECTED.cogs == ALL.cogs`；过次月 20 号后未回款计入 `overdueRevenue`。
- [ ] **业务趋势页**：`/chart` 一次返回全部 8 项指标 `List<SaleTrendVO>`（`grossProfit / grossRevenue / effectiveRevenue` 及 5 项 TPV 指标）；切 `compareScope = team / owner` 正确输出多条曲线且团队无 Sale+AM 重复；`/owner-rank` 按毛利倒序与 `/owner-rank/export` 下载内容一致。
- [ ] **客户页**：`/page` 顶部汇总卡与列表口径一致，且每行直接带回近 6 月毛利缩略图 `gpTrend`；`/detail` 返回毛利与有效收入双趋势，产品贡献合计等于本期毛利，YTD 等于当年累计。
- [ ] **异步导出**：3 个导出接口（财务调整、销售排名、客户组合）均能收到站内下载通知并正常打开 Excel。
