# QI Apple Pay 与季度活跃卡成本接入方案

## 摘要

先新建精简的 QI Apple 成本输入表，并用直接生成的 `INSERT` SQL 写入 2026-11 Excel 数据；再新增独立 ApplePay batch 作业，直接读取 2026-12 起的月度成本源和当前季度活跃卡查询结果，将两项成本作为 `special_fee_type` 特殊费用行写入 `dws_qi_card_finance_daily_v2_p`。现有 QI 日常 batch/CDC 和渠道固定费脚本保持不变。

## 目标与边界

- 成本项只有两类：月度净消费成本-Apple、季度活跃卡成本。
- 从 `QI-202611-销售毛利新.xls` 只使用账户 ID、销售归属和两项最终成本，不导入其他毛利字段，也不依赖 Excel 导入工具。Excel 的 `bd` 是销售姓名，不是 `sale_id`；INSERT 需通过账户销售关系映射得到实际 `sale_id`。
- 2026-11 的 Apple Pay 成本等于 Excel 的 `本月_apple_pay_cost` + `历史_apple_pay_cost`；历史金额并入月度净消费成本-Apple，不保留独立历史成本类型。
- 2026-12 起 Apple Pay 成本从 `apple_pay_cost_monthly` 按报告月查询，不再累加历史月份。
- 季度活跃卡成本按现有 `apple_active_card_cost` SQL 查询结果处理；该查询没有报告月份，有结果时记入独立作业运行时的当前月份，无结果时不生成成本行，不复制到历史月份。
- DWS 不新增成本金额列；沿用 `cost_fixed_fee` 存放特殊费用金额，通过 `special_fee_type` 区分类型。

## 方案比较

1. **给普通日记录增加专用成本列**：账户期间金额会重复出现在普通日记录上，汇总有重复风险，不采用。
2. **11 月 Excel staging + 独立 ApplePay batch**：输入表只保存 2026-11 Excel 行；独立 ApplePay 作业读取 staging 和后续月度/季度来源，再 upsert 到现有 DWS 特殊行。采用此方案。

## 输入表结构

新建表建议为 `ods.ods_qi_apple_cost_history`。字段名和类型参考 `dws_qi_card_finance_daily_v2_p`，保留特殊成本行、重跑及审计需要的字段，不从 Excel 导入账户类型等维度：

```sql
CREATE TABLE ods.ods_qi_apple_cost_history (
    id BIGINT NOT NULL,
    report_date DATE NOT NULL,
    account_id VARCHAR(36) NOT NULL,
    version INT DEFAULT 1,
    remarks VARCHAR(255),
    create_time TIMESTAMP(6) NOT NULL DEFAULT now(),
    update_time TIMESTAMP(6) NOT NULL DEFAULT now(),
    delete_time TIMESTAMP(6),
    sale_id VARCHAR(64),
    am_id VARCHAR(64),
    cost_fixed_fee NUMERIC(20, 4) NOT NULL DEFAULT 0,
    special_fee_type VARCHAR(64) NOT NULL,
    CONSTRAINT pk_ods_qi_apple_cost_history
        PRIMARY KEY (id, report_date),
    CONSTRAINT ck_ods_qi_apple_cost_history_type
        CHECK (special_fee_type IN (
            'APPLE_PAY_NET_CONSUMPTION_COST',
            'APPLE_ACTIVE_CARD_COST'
        ))
);
```

`report_date` 沿用 DWS 字段名，期间级成本统一记在对应月份的 1 日，例如 2026-11 成本使用 `2026-11-01`。`sale_id` 通过 `public."user".nickname` 将 Excel 的 `bd` 姓名映射到 `public."user".id`；`bd = 未分配` 时保留 NULL `sale_id`。“吴羽君”按用户明确指定的 ID `2edb03a1-06fa-43e1-8e36-48d144b093f6` 匹配。`am_id` 通过 `dim.dim_sale_account_relation_p` 按账户和报告期间映射。

通过独立 SQL 文件创建输入表，并生成按账户批量写入 2026-11 数据的 `INSERT` 语句；销售姓名在 INSERT 中映射为销售 ID，不另建姓名查询文件：

- `APPLE_PAY_NET_CONSUMPTION_COST` 的 `cost_fixed_fee` = Excel 本月 Apple Pay 成本 + 历史 Apple Pay 成本。
- `APPLE_ACTIVE_CARD_COST` 的 `cost_fixed_fee` = 2026-11 Excel 值；2026-12 起使用 `apple_active_card_cost` 查询结果，有结果时记入当前月份，无结果时不插入该类型行。
- `id` 使用报告日期、账户、销售、AM 及特殊费用类型生成确定性值，保证相同记录重跑可覆盖；新增记录写 `version = 1`、`create_time/update_time = 当前时间`、`delete_time = NULL`。
- 不保存 Excel 原始两列或其他销售毛利字段。

## 独立 ApplePay 作业写入约定

- 只有 2026-11 Excel 数据写入精简输入表；2026-12 起 Apple Pay 从 `apple_pay_cost_monthly` 直接按报告月汇总，历史金额不再回灌。
- 独立 ApplePay batch 将 staging、月度来源及当前月活跃卡查询合并为特殊行，写入 `cost_fixed_fee` 和 `special_fee_type`，使用确定性 ID 与 ADBPG upsert。
- 作业安排在 QI DWS CDC 后运行；日常 CDC 清理其重算范围内的特殊费用行，独立作业随后回写 Apple 成本。
- 更新 QI 成本明细查询以输出两类新成本。

## 涉及脚本范围

- 新增输入表 DDL、2026-11 Excel 数据 `INSERT` SQL、独立 ApplePay batch 作业。
- QI 成本明细查询增加两类特殊成本展示。

## 验收

- 输入表字段与目标 DWS 对齐，沿用 DWS 的 `id`、`report_date`、账户/销售/AM、特殊费用、金额和审计字段；不导入其他 Excel 业务列。
- 2026-11 INSERT 覆盖 Excel 中有效账户及对应销售 ID，Apple Pay 金额为本月与历史两列之和。
- 输入表使用 `report_date`，并按月初日期标记期间。
- 2026-12 及以后 Apple Pay 只取报告月数据。
- 活跃卡成本严格按查询结果落行；没有结果不落行。
- 同账户、销售、期间、类型重跑不重复累计。
- 新特殊类型由独立作业写入，QI 成本明细能分别展示两项成本。

## 评审状态

方案已获确认并进入实施；ApplePay batch 作为独立作业维护，现有指定 batch 文件保持不变。
