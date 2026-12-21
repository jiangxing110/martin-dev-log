# 销售相关物化视图统一刷新脚本方案

## 摘要

在 `online/view-need/` 新建 ADBPG/PostgreSQL 统一刷新函数脚本及配套 Flink JDBC 触发脚本，按依赖顺序刷新销售佣金、销售绩效收入、合伙人客户毛利和销售毛利四个物化视图。PostgreSQL 脚本清理截图中重复的单视图/旧串联函数定义，并重建一个统一包装函数。

## 背景

当前仓库中，销售佣金、销售绩效收入、合伙人客户毛利和销售毛利分别有刷新入口。截图所示数据库还存在多个单独或串联刷新函数，容易造成手动刷新入口分散。

`online/view-need/` 当前为空，适合放置一个新的统一刷新脚本。

## 目标

- 统一手动刷新以下物化视图：
  - `dws.mv_sales_commission_recent_estimate`
  - `dws.mv_sales_commission_performance_income_recent`
  - `dws.mv_partner_account_profit_recent_estimate`
  - `dws.mv_sales_gross_profit_recent_estimate`
- 先刷新销售佣金，再刷新依赖佣金结果的合伙人客户毛利。
- 提供单一函数调用入口，并确保异常向调用方抛出。
- 保持刷新过程串行执行。

## 范围与约束

- 在 `online/view-need/` 新建 PostgreSQL 函数脚本和 Flink JDBC 触发脚本。
- 可复用仓库中已存在的销售佣金、绩效收入和合伙人毛利刷新函数；销售毛利当前没有同类函数，统一脚本直接刷新其物化视图。
- 不执行数据库连接、DDL、物化视图刷新或快照重跑。
- 删除截图中列出的旧刷新函数：`sp_refresh_mv_partner_account_profit_recent_estimate()`、`sp_refresh_mv_sales_and_partner_recent_estimate()`、`sp_refresh_mv_sales_commission_performance_income_recent()`、`sp_refresh_mv_sales_commission_recent_estimate()`。统一入口 `sp_refresh_mv_sales_commission_income_partner_profit_recent()` 保留名称并重建实现。
- 删除使用默认 `RESTRICT`，若其他数据库对象依赖旧函数则脚本停止，避免级联删除。执行前需确认外部调度不再直接调用被删除的函数。
- 目录 `online/view-need/` 检查时为空，因此没有本地旧脚本可删除。
- 该统一入口不替代销售毛利现有的独立定时刷新任务。Flink 脚本通过现有 ADBPG secret 配置连接数据库，并使用 blackhole sink 丢弃返回值。

## 执行顺序

1. 销售佣金预估 `dws.mv_sales_commission_recent_estimate`
2. 销售绩效实际收入 `dws.mv_sales_commission_performance_income_recent`
3. 合伙人客户毛利 `dws.mv_partner_account_profit_recent_estimate`
4. 销售毛利 `dws.mv_sales_gross_profit_recent_estimate`

销售毛利视图与前三项没有已确认的视图依赖关系，放在同一个入口最后执行，便于一次完成销售相关预估视图刷新。

## 验收标准

- `online/view-need/` 中有一个 PostgreSQL 统一刷新函数脚本和一个 Flink JDBC 触发脚本。
- 脚本中的刷新对象为上述四个物化视图，且顺序正确。
- 函数执行失败时错误不会被吞掉。
- 脚本附有单独的手动调用语句，且不含调度注册语句。
- 静态检查通过，未执行任何数据库操作。

## 评审状态

用户已要求按此方案实施。数据库脚本仅写入工作区，实际数据库执行留给用户手动操作。
