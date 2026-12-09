# BB 2026-12 月度脚本新增方案

## 摘要

为 BB 2026-12 月初始化及成本核对新增脚本：沿用 2026-11 `month-init` 的三类 Flink SQL，新增 12 月 BB 客户成本核对 SQL，并在核对 SQL 中采用 11 月起的 AC Mastercard International Decline 单价 `0.3`。11 月 BB 成本 `293,970`、渠道返现 `193,181` 作为历史结果核对值，不作为 12 月脚本输入。

## 目标与边界

- 新增 `card-finance`、`channel-fixed-fee`、`active-card-count` 三份 2026-12 BB 月初始化脚本，日期窗口均为 `[2026-12-01, 2027-01-01)`。
- 新增 `bb_cost_check/BB客户成本-v2-2026-12.sql`，按 12 月日期范围核算，`ac_master_int_decline_fee` 单价使用 `0.3`。另新增 `month-tag/bi_month_tag_seed_2026_11.sql`，将提供的 BB、QI 11 月 rate 写入 `ods_bi_month_tag`。
- BB 返现参数按提供口径 `2.2241% * 0.9840` 处理；脚本如沿用现有月标签读取逻辑，则核对 SQL 参数采用该乘积值。
- QI-202611 的 param_a-f 写入 2026-11 对应 QI rate tag；销售返现 rate 保持 1.0000，不乘参数。
- 11 月 BB 成本与返现数值仅作为已知历史核对基准；不写入 12 月计算逻辑。11 月 BB/QI rate 仅写入 2026-11 tag。
- 不改动 11 月及更早月份脚本、日常 CDC 作业、其他产品线。

## 实现方式

- 方案 A：只复制 11 月三份 `month-init` 脚本并调整月份窗口。改动最小，但不能在 BB 成本核对脚本中落地已提供的 decline fee 单价。
- 方案 B（选定）：新增 12 月三份 `month-init` 脚本，同时从最新的 BB v2 月度成本核对 SQL 派生 12 月核对脚本，更新月份参数、分表/日期范围，并采用 decline fee 单价 `0.3`。后续扩展：另新增 2026-11 BB+QI month-tag seed，映射本次提供的 BB 返现率及 QI 参数。

## 约束和验收

- 保留既有 SQL 作业结构、目标表、字段与过滤口径，仅更新月份及本次指定单价。
- 核对新增脚本中的月份边界、分表名和单价；确认 `0.3` 只作用于 `ac_master_int_decline_fee`。
- 11 月核对基准为 BB 成本 `293,970`、渠道返现 `193,181`；其作用是核验历史月份口径，不要求 12 月结果等于这些数值。
- 未提供 12 月固定成本账单值，固定成本初始化脚本继续从现有 `CHANNEL_COST` 月标签读取当月值。

## 待评审

请确认本方案后再建立执行计划并修改 SQL。


## 后续修正：QI rate 读取精度

检查 2026-11 查询结果后发现 QI batch 与 CDC 的 month-tag source 将 `amount` 声明为 `DECIMAL(20,4)`，导致 5 位 rate（如 VRM `1.02579`、DCSF `1.08528`）读入时降精度。两处已调整为 `DECIMAL(20,8)`，与 DWS rate 列一致。已写入的历史 DWS 行仍需回刷才会更新。
