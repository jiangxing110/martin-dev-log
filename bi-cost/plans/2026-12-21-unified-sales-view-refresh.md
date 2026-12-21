# 销售相关物化视图统一刷新执行计划

**目标：** 在 `online/view-need/` 建立一个脚本，统一刷新四个销售相关预估物化视图。

**方案文档：** [销售相关物化视图统一刷新脚本方案](../design-docs/2026-12-21-unified-sales-view-refresh-design.md)

## 步骤

1. [x] 检查 `online/view-need/`，确认目录当前为空。
2. [x] 核对现有函数和物化视图定义，确认佣金、绩效收入、合伙人毛利和销售毛利的刷新目标。
3. [x] 用户确认按方案实施。
4. [x] 在 `online/view-need/` 新建 PostgreSQL 统一刷新函数脚本。
5. [x] 新建 Flink JDBC 触发脚本，复用现有 ADBPG secret 和 blackhole sink 模式。
6. [x] 静态检查四个目标视图、刷新顺序、清理范围、PostgreSQL 调用入口和 Flink JDBC 触发入口。
7. [x] 更新 changelog 记录本地脚本变更。

## 安全边界

- 不删除数据库对象，不连接数据库，不执行刷新。
- 由于目标目录为空，不删除任何现存本地文件。
- 不执行 git commit 或 push。

## 进度

已按用户确认创建统一刷新脚本。数据库执行尚未进行。

## 验证结果

- [x] `online/view-need/sp_refresh_all_sales_recent_views.sql` 包含 4 个物化视图，销售佣金先于合伙人客户毛利刷新。
- [x] `online/view-need/refresh_sales_recent_views_cdc.sql` 使用 JDBC source 调用统一函数，并将返回值写入 blackhole sink。
- [x] 脚本删除 4 个旧函数定义，保留并重建统一入口函数。
- [x] `git diff --check` 通过。
- [x] 未连接数据库，未执行脚本。
