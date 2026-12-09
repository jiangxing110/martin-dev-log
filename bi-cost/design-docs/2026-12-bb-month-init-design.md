# BB 2026-12 月度脚本新增方案

## 摘要

为 BB 2026-12 月初始化及成本核对新增脚本：沿用 2026-11 `month-init` 的三类 Flink SQL，新增 12 月 BB 客户成本核对 SQL，并在 2026-11 起将 Mastercard International Decline 与 AC Mastercard International Decline 单价都切换为 `0.3`。11 月 BB 成本 `293,970`、渠道返现 `193,181` 作为历史结果核对值，不作为 12 月脚本输入。

## 目标与边界

- 新增 `card-finance`、`channel-fixed-fee`、`active-card-count` 三份 2026-12 BB 月初始化脚本，日期窗口均为 `[2026-12-01, 2027-01-01)`。
- 新增 `bb_cost_check/BB客户成本-v2-2026-12.sql`，按 12 月日期范围核算；Mastercard International Decline 与 AC Mastercard International Decline 两项自 2026-11-01 起均使用 `0.3`，此前保持 `0.3595`。另新增 `month-tag/bi_month_tag_seed_2026_11.sql`，将提供的 BB、QI 11 月 rate 写入 `ods_bi_month_tag`。
- BB 返现参数按提供口径 `2.2241% * 0.9840` 处理；脚本如沿用现有月标签读取逻辑，则核对 SQL 参数采用该乘积值。
- QI-202611 的 param_a-f 写入 2026-11 对应 QI rate tag；销售返现 rate 保持 1.0000，不乘参数。
- 11 月 BB 成本与返现数值仅作为已知历史核对基准；不写入 12 月计算逻辑。11 月 BB/QI rate 仅写入 2026-11 tag。
- 不改动 11 月及更早月份脚本、日常 CDC 作业、其他产品线。

## 实现方式

- 方案 A：只复制 11 月三份 `month-init` 脚本并调整月份窗口。改动最小，但不能在 BB 成本核对脚本中落地已提供的 decline fee 单价。
- 方案 B（选定）：新增 12 月三份 `month-init` 脚本，同时从最新的 BB v2 月度成本核对 SQL 派生 12 月核对脚本，更新月份参数、分表/日期范围，并采用 decline fee 单价 `0.3`。后续扩展：另新增 2026-11 BB+QI month-tag seed，映射本次提供的 BB 返现率及 QI 参数。

## 约束和验收

- 保留既有 SQL 作业结构、目标表、字段与过滤口径，仅更新月份及本次指定单价。
- 核对新增脚本中的月份边界、分表名和单价；确认自 2026-11-01 起两项 Mastercard International Decline 费均为 `0.3`，此前仍为 `0.3595`。
- 11 月核对基准为 BB 成本 `293,970`、渠道返现 `193,181`；其作用是核验历史月份口径，不要求 12 月结果等于这些数值。
- 未提供 12 月固定成本账单值，固定成本初始化脚本继续从现有 `CHANNEL_COST` 月标签读取当月值。

## 待评审

请确认本方案后再建立执行计划并修改 SQL。

## 后续修正：QI 交易范围

对照用户提供的 QI 销售毛利 SQL，发现 DWS 的部分成本和返现基数表达式没有限定 `is_qbit_provision = TRUE`，会将非 QBIT 交易计入。按用户要求修正 QI batch 与 CDC 中 ACS regular/VIP、VRM、HK regular/VIP、DCSF、Card Service 及两类返现基数的过滤条件，使回刷口径一致。后续复核发现 CDC 的 Card Service 条件曾遗漏，已补齐。原始 `usd_amount IS NOT NULL` 判定仍需 DWM 保留空值标志后才能实现，本次先不改上游字段结构。曾怀疑 batch 的 `create_time` 下推会漏掉交易时间窗口内的记录，尚待查询数据验证，未据此改动脚本。

根据 2026-11 的逐日对账，确认 Card Service 的 `0.00095`、`0.00145`、`0.00445` 系数被 `DECIMAL(20,4)` 提前舍入，造成稳定正差。batch 与 CDC 中这三个系数现统一为 `DECIMAL(20,8)`，与月度 rate 精度保持一致；其余费率精度不变。

2026-11 原始交易对账确认 DWM `has_special_code` 与销售毛利 SQL 的 JSON 数组包含判断不一致：13,693 笔销售口径应排除的特殊码交易被 DWM 标为非特殊码。该数量按 2026-11 三项费率估算的超算金额，与 ACS VIP、VRM、DCSF 实际差值分别仅相差约 0.13、0.28、0.05。DWM batch 与 CDC 已改为在 JDBC 源端按 JSONB 数组包含规则计算标记。历史修复顺序为先 batch 重刷 DWM，再 batch 重刷 DWS。

另经业务确认，BB Mastercard International Decline 与 AC Mastercard International Decline 单价从 2026-11-01 起均由 `0.3595` 调整为 `0.3`。总成本批处理、两种物化视图、BB 成本核对 SQL、销售佣金估算视图和合伙人毛利视图均按 `report_date` 分段计算，确保 2026-10 及之前仍使用旧价。销售和合伙人 SQL 位于各自仓库，完成脚本修改后需要刷新销售佣金估算视图，再刷新合伙人毛利视图。


## 后续修正：QI rate 读取精度

检查 2026-11 查询结果后发现 QI batch 与 CDC 的 month-tag source 将 `amount` 声明为 `DECIMAL(20,4)`，导致 5 位 rate（如 VRM `1.02579`、DCSF `1.08528`）读入时降精度。两处已调整为 `DECIMAL(20,8)`，与 DWS rate 列一致。已写入的历史 DWS 行仍需回刷才会更新。

## 后续修正：标记未部署的同名毛利/成本视图

通过生产库的 `pg_matviews` 定义和 DROP 依赖报错，确认生产使用 `online/incremental-view/mv_channel_cost_daily.sql` 与 `online/incremental-view/mv_gross_profit_daily.sql`。将仓库内其他创建相同 `dws` 视图名的候选 DDL 文件重命名并加 `_废弃` 后缀，避免部署时误选。保留生产中的在线增量 v2 两个文件名不变。
