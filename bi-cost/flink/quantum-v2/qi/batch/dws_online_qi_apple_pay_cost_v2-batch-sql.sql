--********************************************************************--
-- Author:         Codex
-- Created Time:   2026-12-11 10:45:00
-- Updated Time:   2026-12-11 11:08:38
-- Description:    QI Apple Pay 月度净消费成本与季度活跃卡特殊成本回刷
-- 作业元信息：
--   作业类型：批处理
--   运行方式：在 QI 日常 DWS batch/CDC 之后独立执行，可重复 upsert
--   运行参数：start_time, end_time（YYYY-MM-DD；左闭右开；例：2026-12-01 至 2027-01-01）
-- Notes:
--   1. 2026-11 Excel 成本从 ods.ods_qi_apple_cost_history 读取。
--   2. 2026-12 起 Apple Pay 月度成本直接从 apple_pay_cost_monthly 读取。
--   3. apple_active_card_cost 不含报告月份，查询有结果时记入当前月份；无结果则不生成行。
--   4. 两类成本使用 cost_fixed_fee + special_fee_type 写入 QI DWS，不改普通成本行。
--********************************************************************--

SET 'parallelism.default' = '1';
SET 'table.exec.mini-batch.enabled' = 'true';
SET 'table.exec.mini-batch.allow-latency' = '5s';
SET 'table.exec.mini-batch.size' = '1000';
SET 'table.dml-sync' = 'true';
SET 'restart-strategy.type' = 'fixed-delay';
SET 'restart-strategy.fixed-delay.attempts' = '3';
SET 'restart-strategy.fixed-delay.delay' = '60s';

CREATE TEMPORARY TABLE source_qi_apple_special_cost (
    id BIGINT,
    report_date DATE,
    account_id STRING,
    version INT,
    remarks STRING,
    create_time TIMESTAMP(6),
    update_time TIMESTAMP(6),
    delete_time TIMESTAMP(6),
    sale_id STRING,
    am_id STRING,
    cost_fixed_fee DECIMAL(20, 4),
    special_fee_type STRING,
    PRIMARY KEY (id, report_date) NOT ENFORCED
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'table-name' = '(WITH relation_candidates AS ( SELECT sr.relation_account_id::text AS account_id, sr.sale_id::text AS sale_id, sr.am_id::text AS am_id, sr.relation_start_time, sr.relation_end_time, sr.id::text AS relation_id, 1 AS priority FROM dim.dim_sale_account_relation_p sr WHERE sr.delete_time IS NULL UNION ALL SELECT aar.account_id::text AS account_id, sr.sale_id::text AS sale_id, sr.am_id::text AS am_id, sr.relation_start_time, sr.relation_end_time, sr.id::text AS relation_id, 2 AS priority FROM public.api_account_relation aar JOIN dim.dim_sale_account_relation_p sr ON sr.relation_account_id::text = aar.root_id::text AND sr.delete_time IS NULL WHERE aar.delete_time IS NULL ), resolved_monthly_ranked AS ( SELECT m.report_date, m.account_id, rc.sale_id, rc.am_id, ROUND(m.cost_amount, 4) AS cost_fixed_fee, ''APPLE_PAY_NET_CONSUMPTION_COST''::varchar(64) AS special_fee_type, ROW_NUMBER() OVER ( PARTITION BY m.report_date, m.account_id ORDER BY rc.priority ASC NULLS LAST, rc.relation_start_time DESC NULLS LAST, rc.relation_id DESC NULLS LAST ) AS relation_rank FROM ( SELECT TO_DATE(A."month" || ''-01'', ''YYYY-MM-DD'') AS report_date, A."account_id"::text AS account_id, SUM(A."total_apple_pay_cost")::numeric AS cost_amount FROM apple_pay_cost_monthly A WHERE A."month" >= ''2026-12'' AND TO_DATE(A."month" || ''-01'', ''YYYY-MM-DD'') >= CAST(DATE_TRUNC(''month'', CAST(''${start_time}'' AS date)) AS date) AND TO_DATE(A."month" || ''-01'', ''YYYY-MM-DD'') < CAST(DATE_TRUNC(''month'', CAST(''${end_time}'' AS date) - INTERVAL ''1 day'') + INTERVAL ''1 month'' AS date) GROUP BY A."month", A."account_id" HAVING SUM(A."total_apple_pay_cost") IS NOT NULL AND SUM(A."total_apple_pay_cost") <> 0 ) m LEFT JOIN relation_candidates rc ON rc.account_id = m.account_id AND rc.relation_start_time < (m.report_date + INTERVAL ''1 month'')::timestamp AND (rc.relation_end_time >= m.report_date::timestamp OR rc.relation_end_time IS NULL) ), resolved_monthly AS ( SELECT report_date, account_id, sale_id, am_id, cost_fixed_fee, special_fee_type FROM resolved_monthly_ranked WHERE relation_rank = 1 ), resolved_active_card_ranked AS ( SELECT a.report_date, a.account_id, rc.sale_id, rc.am_id, ROUND(a.cost_amount, 4) AS cost_fixed_fee, ''APPLE_ACTIVE_CARD_COST''::varchar(64) AS special_fee_type, ROW_NUMBER() OVER ( PARTITION BY a.report_date, a.account_id ORDER BY rc.priority ASC NULLS LAST, rc.relation_start_time DESC NULLS LAST, rc.relation_id DESC NULLS LAST ) AS relation_rank FROM ( SELECT DATE_TRUNC(''month'', CURRENT_DATE)::date AS report_date, A."account_id"::text AS account_id, SUM(A."Apple_active_cost")::numeric AS cost_amount FROM apple_active_card_cost A WHERE DATE_TRUNC(''month'', CURRENT_DATE)::date >= CAST(DATE_TRUNC(''month'', CAST(''${start_time}'' AS date)) AS date) AND DATE_TRUNC(''month'', CURRENT_DATE)::date < CAST(DATE_TRUNC(''month'', CAST(''${end_time}'' AS date) - INTERVAL ''1 day'') + INTERVAL ''1 month'' AS date) GROUP BY A."account_id" HAVING SUM(A."Apple_active_cost") IS NOT NULL AND SUM(A."Apple_active_cost") <> 0 ) a LEFT JOIN relation_candidates rc ON rc.account_id = a.account_id AND rc.relation_start_time < (a.report_date + INTERVAL ''1 month'')::timestamp AND (rc.relation_end_time >= a.report_date::timestamp OR rc.relation_end_time IS NULL) ), resolved_active_card AS ( SELECT report_date, account_id, sale_id, am_id, cost_fixed_fee, special_fee_type FROM resolved_active_card_ranked WHERE relation_rank = 1 ), identified_source_cost AS ( SELECT report_date, account_id, sale_id, am_id, cost_fixed_fee, special_fee_type, (hashtextextended(CONCAT_WS('':'', ''QI_APPLE_COST'', report_date::text, account_id, COALESCE(sale_id, ''''), COALESCE(am_id, ''''), special_fee_type), 0) & 9223372036854775807::bigint) AS id FROM resolved_monthly UNION ALL SELECT report_date, account_id, sale_id, am_id, cost_fixed_fee, special_fee_type, (hashtextextended(CONCAT_WS('':'', ''QI_APPLE_COST'', report_date::text, account_id, COALESCE(sale_id, ''''), COALESCE(am_id, ''''), special_fee_type), 0) & 9223372036854775807::bigint) AS id FROM resolved_active_card ), all_cost_rows AS ( SELECT h.id, h.report_date, h.account_id, h.version, h.remarks, h.create_time, h.update_time, h.delete_time, h.sale_id, h.am_id, h.cost_fixed_fee, h.special_fee_type FROM ods.ods_qi_apple_cost_history h WHERE h.report_date >= CAST(DATE_TRUNC(''month'', CAST(''${start_time}'' AS date)) AS date) AND h.report_date < CAST(DATE_TRUNC(''month'', CAST(''${end_time}'' AS date) - INTERVAL ''1 day'') + INTERVAL ''1 month'' AS date) UNION ALL SELECT id, report_date, account_id, 1 AS version, CASE WHEN special_fee_type = ''APPLE_PAY_NET_CONSUMPTION_COST'' THEN ''apple_pay_cost_monthly'' ELSE ''apple_active_card_cost'' END AS remarks, CURRENT_TIMESTAMP(6) AS create_time, CURRENT_TIMESTAMP(6) AS update_time, NULL::timestamp(6) AS delete_time, sale_id, am_id, cost_fixed_fee, special_fee_type FROM identified_source_cost ) SELECT id, report_date, account_id, version, remarks, create_time, update_time, delete_time, sale_id, am_id, cost_fixed_fee, special_fee_type FROM all_cost_rows) AS qi_apple_special_cost_f',
    'username' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '2000'
);

CREATE TEMPORARY TABLE sink_dws_qi_card_finance_daily_v2_p (
    id BIGINT,
    report_date DATE,
    account_id STRING,
    account_type STRING,
    account_category STRING,
    system_type STRING,
    version INT,
    remarks STRING,
    create_time TIMESTAMP(6),
    update_time TIMESTAMP(6),
    delete_time TIMESTAMP(6),
    sale_id STRING,
    am_id STRING,
    cost_fixed_fee DECIMAL(20, 4),
    special_fee_type STRING,
    PRIMARY KEY (id, report_date) NOT ENFORCED
) WITH (
    'connector' = 'adbpg',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'tableName' = 'dws_qi_card_finance_daily_v2_p',
    'targetSchema' = 'dws',
    'userName' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'writeMode' = 'upsert',
    'batchSize' = '2000'
);

INSERT INTO sink_dws_qi_card_finance_daily_v2_p
SELECT
    s.id,
    s.report_date,
    s.account_id,
    CAST(NULL AS STRING) AS account_type,
    CAST(NULL AS STRING) AS account_category,
    CAST(NULL AS STRING) AS system_type,
    COALESCE(s.version, 1) AS version,
    s.remarks,
    COALESCE(s.create_time, CAST(CURRENT_TIMESTAMP AS TIMESTAMP(6))) AS create_time,
    CAST(CURRENT_TIMESTAMP AS TIMESTAMP(6)) AS update_time,
    s.delete_time,
    s.sale_id,
    s.am_id,
    CASE WHEN s.delete_time IS NULL THEN COALESCE(s.cost_fixed_fee, 0)
         ELSE CAST(0 AS DECIMAL(20, 4)) END AS cost_fixed_fee,
    s.special_fee_type
FROM source_qi_apple_special_cost s;
