# BB 2026-12 月度脚本执行计划

> **For agentic workers:** 按本计划逐项执行并勾选进度。

**目标：** 新增 BB 2026-12 的三份 Flink month-init SQL、一份 BB 成本核对 SQL，以及 BB/QI 2026-11 的 ods_bi_month_tag rate seed。

**方案：** 以 2026-11 BB month-init 三份 SQL 为模板推进月份边界；以 `bb_cost_check` 现有最新 v2 月度 SQL 为模板生成 2026-12 核对脚本。SQL 结构与原口径保持一致，仅调整月份值及此次确认的单价。

**技术栈：** Flink SQL、PostgreSQL SQL、Markdown。

**方案文档：** [design-docs/2026-12-bb-month-init-design.md](../design-docs/2026-12-bb-month-init-design.md)

## 全局约束

- 月份窗口为 `[2026-12-01, 2027-01-01)`。
- Mastercard International Decline 与 AC Mastercard International Decline 两项从 2026-11-01 起均按 `0.3` 计价；此前月份保持 `0.3595`。
- BB 返现率口径为 `2.2241% * 0.9840`，写入 2026-11 `BB_CASH_RATE`。
- QI `param_a-f` 写入 2026-11 对应 tag；销售返现 rate 写 `1.0000`。
- BB 2026-11 成本 `293,970`、渠道返现 `193,181` 只作历史核对值。
- 保持现有脚本结构、表结构和业务过滤口径；不改 QI 和 CDC。
- 不执行 git commit 或 push。

## 评审关注点

- 时间边界、年月分表名需完整指向 2026-12。
- Mastercard International Decline 与 AC Mastercard International Decline 两项从 2026-11-01 起均按 `0.3` 计价；此前日期按 `0.3595`。
- 返现率写入方式须符合既有月度核对脚本参数口径，且不能覆盖 11 月历史值。
- 11 月核对指标应留作历史基准，不能硬编码为 12 月实际成本或返现。
- 12 月固定成本脚本应继续读取当月 `CHANNEL_COST` 标签，不得误用 11 月金额。

---

## 执行步骤

### 1. 新增 BB 卡成本主链路 month-init SQL

**文件：**
- 新建 `flink/quantum-v2/bb/month-init/card-finance/dws_bb_card_finance_2026-12.sql`

- [x] 从 2026-11 同类脚本复制，更新 SQL 日期边界、月份标识和文件说明为 2026-12。
- [x] 保持 cashback rate 的 `BB_CASH_RATE` 标签读取行为；核对 12 月应按 `2.2241% * 0.9840` 作为该月返现率口径。
- [x] 检查文件内不存在 11 月窗口残留。

### 2. 新增 BB 固定成本与 Active Card month-init SQL

**文件：**
- 新建 `flink/quantum-v2/bb/month-init/channel-fixed-fee/dws_bb_channel_fixed_fee_2026-12.sql`
- 新建 `flink/quantum-v2/bb/month-init/active-card-count/dws_bb_active_card_2026-12.sql`

- [x] 分别从 2026-11 同类脚本复制并更新所有日期边界、月份标识及说明。
- [x] 确认固定成本按月标签读取，Active Card 脚本月份范围覆盖 12 月。
- [x] 检查文件内不存在 11 月窗口残留。

### 3. 新增 BB 12 月成本核对 SQL

**文件：**
- 新建 `bb_cost_check/BB客户成本-v2-2026-12.sql`

- [x] 从 `bb_cost_check` 最新的 v2 月度脚本复制，设置 12 月区间及对应 auth 分表名。
- [x] 将 2026-12 核对脚本中的 Mastercard International Decline 与 AC Mastercard International Decline 两项计算系数均设为 `0.3`，其他 decline fee 单价保持原样。
- [x] 设置 BB cashback rate 为 `0.022241 * 0.9840` 的数值口径，确认不覆盖既往月份 SQL。
- [x] 检查 SQL 中月份参数、分表名与单价；11 月核对指标不作为 12 月结果常量。

### 4. 新增 BB/QI 11 月 rate seed

**文件：**
- 新建 `month-tag/bi_month_tag_seed_2026_11.sql`

- [x] 从 2026-10 合并 seed 派生，生成 2026-11 BB 与 QI 共 11 条配置。
- [x] 按已提供费率填写 BB `2.2241% * 0.9840`；QI 写入 reimbursement `1.0222`、service `0.9438`、ACS regular `0.8800`、ACS VIP `1.1222`、VRM `1.02579`、HK regular/VIP `1.0222`、DCSF `1.08528`，客户口径 `QI_REBATE_INTERCHANGE_RATE` 为 `1.0222`；销售口径 `QI_REBATE_INCENTIVE_RATE` 为 `1.0000`。
- [x] 保留 fixed ID 冲突检查、同月旧 tag 软删除、固定 ID upsert 和执行后核对查询。

### 5. 核对交付内容

- [x] 检查 diff 仅含方案、计划及 4 个新增 SQL 文件。
- [x] 通过文本检查确认日期范围、月份标识、返现率口径和单价正确。
- [x] 按仓库要求暂不增加 changelog（脚本尚未上线）。

## 执行记录

- 已新增 4 份 SQL；月份窗口、12 月分表名、返现率表达式及 AC Mastercard decline 单价已做文本核对。
- 独立审阅：BB 12 月 SQL 未发现问题；11 月 month-tag seed 已按提供值检查 tag 映射与月份范围。
- 未运行 SQL 作业或测试；本次只生成脚本，尚未上线，因此未新增 changelog。


## 后续修正：QI 月度 rate 精度

- [x] 将 QI batch 与 CDC 的 `source_bi_month_tag.amount` 从 `DECIMAL(20,4)` 提升至 `DECIMAL(20,8)`，避免 VRM `1.02579`、DCSF `1.08528` 读入时被舍入。
- [x] 与 DWS rate 字段 `DECIMAL(20,8)` 对齐；尚未执行 SQL 作业，既有 2026-11 DWS 数据需后续回刷。

## 后续修正：QI 交易范围

- [x] 对照 QI 销售毛利 SQL 后，在 batch 与 CDC 的 ACS regular/VIP、VRM、HK regular/VIP、DCSF 以及两类返现基数条件中补上 `is_qbit_provision = TRUE`，避免纳入非 QBIT 交易。
- [x] 复核回刷结果后补齐 CDC `cost_service_base_amt` 漏掉的 QBIT 条件，与 batch 保持一致。
- [ ] 核对 DWM 中 2026-11 的 `transaction_time` 与 `create_time` 是否跨月；有实际漏数证据后再决定是否调整 batch JDBC 下推字段。
- [x] 基于逐日对账确认 Card Service 费率精度差异，将 batch/CDC 中 0.00095、0.00145、0.00445 三个乘数的精度统一为 DECIMAL(20,8)。
- [x] 根据特殊码交叉对账结果，修正 DWM batch/CDC 的 `has_special_code` 计算，使其与销售 SQL 对 `[1001]`、`[1103]`、`[1105]` 的 JSONB 数组包含判断一致。
- [ ] 按顺序重刷 2026-11 DWM 与 DWS，并复核 ACS VIP、VRM、DCSF 差值。
- [x] 将 BB 两项 Mastercard International Decline 费率按 `report_date >= 2026-11-01` 切换为 `0.3`，并保留此前日期 `0.3595`。
- [x] 同步修改销售佣金估算视图与合伙人毛利视图中的两项 BB 成本费率。
- [ ] 依次刷新销售佣金估算视图和合伙人毛利视图，使 2026-11 起的成本金额生效。
- [ ] 回刷 2026-11 后比较差异项，确认 QBIT 条件对各成本项的影响。
- [ ] `usd_amount IS NOT NULL` 暂未补入：DWM 已将 NULL 转成 0，DWS 无法区分原始 NULL 与真实 0。若回刷后 VRM/DCSF 仍有差异，再将原值是否为空作为 DWM 字段传到 DWS 并重跑上游。

## 后续修正：标记未部署的重复视图定义

- [x] 根据生产库 `mv_channel_cost_daily` 内部增量视图对象及 `mv_gross_profit_daily` 的依赖报错，锁定在线增量 v2 两份视图为生产定义。
- [x] 将其他创建同名 `dws.mv_channel_cost_daily` / `dws.mv_gross_profit_daily` 的视图 DDL 文件加 `_废弃` 后缀；保留生产脚本名不变。
- [x] 检查仓库内文件路径引用已同步更新，并确认生产版本仍保留原名。
