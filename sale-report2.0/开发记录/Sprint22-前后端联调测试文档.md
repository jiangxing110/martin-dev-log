# Sprint 22 销售业绩与佣金看板 V2 前后端联调测试文档

- Created Time: 2026-12-20 11:58:00
- Updated Time: 2026-12-20 12:01:00
- 对应方案：[销售收入与佣金看板整体开发方案.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E9%94%80%E5%94%AE%E6%94%B6%E5%85%A5%E4%B8%8E%E4%BD%A3%E9%87%91%E7%9C%8B%E6%9D%BF%E6%95%B4%E4%BD%93%E5%BC%80%E5%8F%91%E6%96%B9%E6%A1%88.md)
- 配套自测文档：[Sprint22-Postman自测接口文档.md](file:///Users/martinjiang/VsCodeProjects/martin-dev-log/sale-report2.0/%E5%BC%80%E5%8F%91%E8%AE%B0%E5%BD%95/Sprint22-Postman%E8%87%AA%E6%B5%8B%E6%8E%A5%E5%8F%A3%E6%96%87%E6%A1%A3.md)

## 摘要

本文档覆盖 Sprint 22 四个模块共 **18 个后端接口**（财务调整 8 个、总览 3 个、业务趋势 3 个、客户 4 个），包含统一认证/分页/错误码约定、各模块入参出参示例、前端交互联动规则及联调验收用例清单。

---

## 一、全局联调约定

### 1. 基础配置与认证
- **统一响应外壳**：`Result<T>`（`code` / `message` / `data`）。
- **认证 Header**：`Authorization: Bearer <token>`（与现有管理端登录态一致）。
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
3. **Excel 静态模板列顺序（前端维护 `.xlsx` 模板，第 1 行为表头，第 2 行起为数据，最多 2000 行 / 20MB）**：
   `rootAccountId | saleId | amId | product | channel | businessDate | adjustmentType | revenueDelta | rebateDelta | cogsDelta | collectionStatus | sourceRef | reason`
4. **OSS 链接安全限制**：仅放行 `https://qbit*.oss-accelerate.aliyuncs.com` 且后缀为 `.xlsx` 或 `.xls`。

### `/page` 请求与返回示例
```json
// Request
{
  "settlementMonth": "2026-11-01",
  "departmentId": null,
  "saleId": null,
  "product": "qbit_card",
  "channel": "IQ",
  "adjustmentType": "CUSTOMER_REBATE",
  "keyword": "",
  "pagination": { "current": 1, "size": 20 }
}
```
返回 `data` 包含：
- `impact`：`totalCount`、`totalRevenueDelta`、`totalRebateDelta`、`totalEffectiveRevenueDelta`、`totalCogsDelta`、`totalGpDelta`
- `page`：标准 `IPage<FinanceAdjustmentVO>`（含 `records` / `total` / `current` / `size`，其中 `id` 序列化为字符串，`createTime / updateTime` 序列化为毫秒时间戳）

---

## 三、模块二：总览页（Overview，财务 / BI / 销售）

基础路径：`/api/admin/sale/performance/v2/overview`

| 序号 | 接口 | 方法 | 说明 |
|---|---|---|---|
| 9 | `/wallet` | `POST` | 我的佣金钱包（复用 1.0 + 补充反算 `illustrativeCommissionRate`） |
| 10 | `/payout-forecast` | `POST` | 待发放佣金预测（1.0 `next_payout` + V2 待回款毛利 × 10%） |
| 11 | `/summary` | `POST` | 全产品业绩（3 组口径 List）+ 收入回款率 & 20 号逾期 + 管理指标 |

### 前端联动要点
- **`/summary` 秒切 Tab**：后端一次返回 `views`（固定顺序 3 个对象：`viewType = ALL / COLLECTED / UNCOLLECTED`），前端切换「应计总额 / 已回款部分 / 未回款部分」时**不发新请求**。
- **20 号逾期判定**：`collection.dueDate` 为结算月次月 20 日；过 20 号且 `uncollectedEffectiveRevenue > 0` 时 `collection.overdue = true` 且 `overdueRevenue = uncollectedEffectiveRevenue`。
- **暂定标识**：`management.provisional = true`（次月 8 号前）时，前端右上角展示「暂定」标签及 `management.lastRefreshDate`。

---

## 四、模块三：业务趋势页（Performance Trends，财务 / BI / 销售）

基础路径：`/api/admin/sale/performance/v2/trends`

| 序号 | 接口 | 方法 | 说明 |
|---|---|---|---|
| 12 | `/chart` | `POST` | 顶部 3 张 KPI 卡（含环比）+ 近 12 个月全 8 项指标 `List<SaleTrendVO>` |
| 13 | `/owner-rank` | `POST` | 销售负责人业绩排名分页（按毛利倒序，`IPage`） |
| 14 | `/owner-rank/export` | `POST` | 销售负责人业绩排名异步导出（`ExportEnum.SALES_OWNER_RANK`） |

### 前端联动要点
- **一次返回全 8 项指标秒切**：`/chart` 返回 `series` 列表，每条线对象 `SalesPerformanceTrendSeriesVO` 包含 `seriesId`、`seriesName` 以及全部 8 个 `List<SaleTrendVO>` 字段（`gp / r / e / spend / crypto / payin / payout / physical`），前端切「指标」下拉框时**纯本地切换，不发请求**。
- **对比范围（`compareScope`）**：
  - `company`：单线汇总；
  - `team`：按当前所属团队拆分多条对比曲线；
  - `owner`：按销售负责人拆分多条对比曲线（按当期毛利倒序）。
- **TPV 5 项占位**：`tpvPending = true` 时，`spend / crypto / payin / payout / physical` 返回 0 值序列，待阶段 5 接入 TPV 底表后自动生效。

---

## 五、模块四：客户页（Customers，财务 / BI / 销售）

基础路径：`/api/admin/sale/performance/v2/customers`

| 序号 | 接口 | 方法 | 说明 |
|---|---|---|---|
| 15 | `/page` | `POST` | 客户组合分页（默认 20 条/页）+ 顶部汇总统计卡合并返回 |
| 16 | `/export` | `POST` | 客户组合异步导出（`ExportEnum.SALES_CUSTOMER_PORTFOLIO`） |
| 17 | `/sparklines` | `POST` | 批量查询当前页客户近 6 个月毛利缩略图（`List<TrendVO>`，最多 100 个/次） |
| 18 | `/detail` | `POST` | 客户 360 详情（本期/YTD 毛利、近 12 月趋势 `List<TrendVO>`、产品贡献、回款/逾期） |

### 前端联动要点
- **防 N+1 加载顺序**：客户页先调 `/page` 渲染表格，拿到当前页 20 条记录的 `rootAccountId` 列表后，再发 1 次 `/sparklines` 批量渲染缩略图。
- **筛选标签（`filterType`）**：`ALL`（全部）/ `GROWING`（增长）/ `DECLINING`（下降）/ `NEGATIVE_GP`（毛利为负）/ `OVERDUE`（逾期）。
- **客户 360 预留标识**：`unbilledUnsupported = true`（未开票暂不支持）、`tpvPending = true`（底部 4 张业务量卡待阶段 5 补齐）。

---

## 六、业务错误码对照表

| 错误码 | HTTP 状态 | 场景 |
|---|---|---|
| `11010100522` | `400` | 通用参数异常（如 `/sparklines` 缺 `rootAccountIds`、`/detail` 缺 `rootAccountId`） |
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
- [ ] **财务调整全链路**：新建 `qbit_card + IQ` 成功且直接 `Approved`；新建 `crypto + IQ` 返回 `11010101064`；重复 `sourceRef` 返回 `11010101069`；`Update` 修改后列表与顶部 3 张影响卡实时变化；Excel 上传预检定位错误行号，全通过后确认导入整批落库。
- [ ] **总览页对账**：`/wallet` 总返佣金与 1.0 完全一致且 `illustrativeCommissionRate = totalCommission / totalGp`；`/summary` 的 `COLLECTED.cogs + UNCOLLECTED.cogs == ALL.cogs`；过次月 20 号后未回款计入 `overdueRevenue`。
- [ ] **业务趋势页**：`/chart` 一次返回全部 8 项指标 `List<SaleTrendVO>`；切 `compareScope = team / owner` 正确输出多条曲线且团队无 Sale+AM 重复；`/owner-rank` 按毛利倒序与 `/owner-rank/export` 下载内容一致。
- [ ] **客户页**：`/page` 顶部汇总卡与列表口径一致；`/sparklines` 一次返回当前页 20 个客户近 6 月毛利；`/detail` 产品贡献合计等于本期毛利，YTD 等于当年累计。
- [ ] **异步导出**：3 个导出接口（财务调整、销售排名、客户组合）均能收到站内下载通知并正常打开 Excel。
