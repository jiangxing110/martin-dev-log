# PD-4505 KYC/KYB 提醒邮件测试文档

## 测试目标

验证 Interlace 注册后 24 小时和 72 小时的 KYC/KYB 提醒规则，以及通过管理员 GraphQL 接口按账户手动触发的行为。

## 本次规则

- 只统计最新记录（`isLatest = true`）的 Business KYC。
- KYC 状态为 `Pending`、`Request` 或 `Passed`，视为已提交。
- VirtualCard 或 MultiCurrencyAccount 任意一类 KYB 的最新记录处于 `Pending`、`Request` 或 `Passed`，视为至少有一项 KYB 已提交。
- 三项中任意一项已提交就跳过提醒：Business KYC、VirtualCard KYB、MultiCurrencyAccount KYB。
- 只有这三项都没有提交时，才发送提醒。
- `Pending`、`Request`、`Passed` 分别对应审核中、驳回、通过。其他状态（例如 `Na`）不作为已提交状态。
- 原有账户筛选仍生效，包括 QbitInternational 账户、非排除合作伙伴类型、英文主用户且用户状态有效。

## 手动触发接口

该测试 Mutation 位于 `OddTestingResolver`，只在非生产环境加载，并要求 admin 权限。指定账户后会跳过 cron 的注册时间窗口，但仍执行账户及 KYC/KYB 状态筛选。

```graphql
mutation SendInterlaceKycKybReminder($accountId: String!, $hours: Int!) {
  sendInterlaceKycKybReminder(accountId: $accountId, hours: $hours)
}
```

Variables 示例：

```json
{
  "accountId": "替换为测试账户ID",
  "hours": 24
}
```

`hours` 仅接受 `24` 或 `72`。24 对应模板 `Interlace_Not_Submitted_KYC_KYB_Verification_24_Hours`，72 对应模板 `Interlace_Not_Submitted_KYC_KYB_Verification_72_Hours`。

接口返回 `true` 表示调用执行完成，不表示一定发送了邮件。若账户筛选未通过或 KYC/KYB 已提交条件满足，调用也会返回 `true`，但不会发提醒。

## 测试准备

1. 在非生产环境准备专用测试账户，确认测试邮箱可收信，避免使用真实客户账户。
2. 准备可执行 GraphQL 管理接口的 admin 账号。
3. 确认目标账户属于 QbitInternational，且关联英文主用户处于有效状态。
4. 记录账户 ID、KYC/KYB 最新记录及状态，测试前后检查邮件记录或邮件收件箱。
5. 每个发送分支调用都会实际发送邮件。重复执行前先确认是否会产生重复通知。

## 测试用例

| 编号 | KYC 最新记录 | KYB 最新记录 | 调用小时 | 预期结果 |
|---|---|---|---:|---|
| 1 | Business KYC `Pending` | 两类 KYB 均未提交 | 24 | 不发送，Business KYC 单独提交已足够跳过 |
| 2 | Business KYC `Request` | MultiCurrencyAccount KYB `Passed` | 72 | 不发送 |
| 3 | Business KYC `Passed` | VirtualCard `Na`，MultiCurrencyAccount `Pending` | 24 | 不发送，任意一项 KYB 已提交即可 |
| 4 | Business KYC `Na` 或无最新记录 | VirtualCard KYB `Pending`，MultiCurrencyAccount 未提交 | 24 | 不发送，VirtualCard KYB 单独提交已足够跳过 |
| 5 | Business KYC 未提交 | VirtualCard 未提交，MultiCurrencyAccount KYB `Passed` | 72 | 不发送，MultiCurrencyAccount KYB 单独提交已足够跳过 |
| 6 | Business KYC `Na` 或无最新记录 | 两类 KYB 均 `Na` 或无最新记录 | 24 | 发送 24 小时模板，KYC 与两类 KYB 均未提交 |
| 7 | 仅非 Business KYC 已提交，Business KYC 未提交 | 两类 KYB 均未提交 | 24 | 发送，当前逻辑只识别 Business KYC |
| 8 | KYC/KYB 状态满足发送条件，但用户非英文或无有效主用户 | 任意 | 24 | 不发送，原有用户筛选仍生效 |
| 9 | 任意 KYC/KYB | 任意 | 48 | 接口报错，hours 只允许 24 或 72 |

## 执行步骤

1. 为每个用例准备独立账户或逐项调整测试数据，确认最新记录状态和 `isLatest`。
2. 在 GraphQL Playground 或管理端执行上方 Mutation，替换 `accountId` 和 `hours`。
3. 对用例 1–3 核对没有收到邮件。对用例 4–6 核对收到对应小时版本的提醒邮件。
4. 核对收件人、模板名称及账户名称替换内容。
5. 对用例 8 核对因用户筛选被跳过，对用例 9 核对参数校验错误。

## 自动定时任务补充验证

生产 cron 每 30 分钟执行 24 小时和 72 小时两个批次，按账户注册时间对应的 30 分钟窗口筛选。手动 GraphQL 入口跳过注册时间窗口，适合即时验证状态判断和模板发送，不用于验证 cron 的时间窗口行为。

## 风险与注意事项

- 发送分支会发出真实邮件，请在测试环境及专用测试账户验证。
- Business KYC、VirtualCard KYB、MultiCurrencyAccount KYB 三项中任意一项已提交即抑制提醒。
- `Request` 被按已提交状态处理，因此驳回状态不会触发本邮件。驳回后的补交提醒应由独立产品规则负责。
