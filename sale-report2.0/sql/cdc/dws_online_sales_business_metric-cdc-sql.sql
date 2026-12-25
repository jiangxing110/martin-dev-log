--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-24 20:56:00
-- Updated Time:   2026-12-25 10:12:00
-- Description:    业务经营指标（TPV）每日昨日窗口刷新（纯 Flink SQL，支持随时手动触发）
-- 作业元信息：
--   作业类型：Flink 定时批处理（每日 T+1 调度，跑完即停）
--   运行方式：默认扫描昨天自然日窗口 [CURRENT_DATE - 1 day, CURRENT_DATE)
--   运行参数：无
-- Notes:
--   1. 销售/AM 归属严格按单笔交易 create_time 匹配 dim.dim_sale_account_relation_p（子账户直连优先 -> 根账户回退）。
--   2. 量子卡净消费额自动提取昨天 update_time 发生状态流转（Pending -> Closed / Failed）的历史 create_time::date 一并重算，
--      并保留维度输出 0 值行通过 adbpg upsert 原地覆盖，彻底避免 Pending 变 Failed 后的残留脏数。
--   3. 部署时需要添加 PostgreSQL JDBC driver 依赖，例如 postgresql-42.7.4.jar。
--********************************************************************--

SET 'parallelism.default' = '2';
SET 'pipeline.default-parallelism' = '2';
SET 'table.exec.mini-batch.enabled' = 'true';
SET 'table.exec.mini-batch.allow-latency' = '5s';
SET 'table.exec.mini-batch.size' = '5000';
SET 'table.dml-sync' = 'true';

CREATE TEMPORARY TABLE source_sales_business_metric_daily (
    id                BIGINT,
    report_date       DATE,
    metric_code       STRING,
    sub_type          STRING,
    root_account_id   STRING,
    sale_id           STRING,
    am_id             STRING,
    metric_amount     DECIMAL(20, 4),
    metric_fee        DECIMAL(20, 4),
    metric_count      BIGINT,
    last_refresh_date DATE,
    version           INT,
    remarks           STRING,
    create_time       TIMESTAMP(6),
    update_time       TIMESTAMP(6),
    delete_time       TIMESTAMP(6),
    PRIMARY KEY (id, report_date) NOT ENFORCED
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'table-name' = '(WITH
params AS (
    SELECT
        (CURRENT_DATE - INTERVAL ''1 day'')::timestamp AS start_ts,
        CURRENT_DATE::timestamp AS end_ts,
        (CURRENT_DATE - INTERVAL ''1 day'')::date AS start_date,
        CURRENT_DATE::date AS end_date
),
-- 1. 量子卡受影响日期集合：昨天自然日 + 昨天 updateTime 发生状态/金额变更的历史卡交易原 createTime::date
affected_card_dates AS (
    SELECT start_date AS target_date FROM params
    UNION
    SELECT DISTINCT tr."createTime"::date AS target_date
    FROM public."qbit_card_transaction" tr
    WHERE tr."updateTime" >= (SELECT start_ts FROM params)
      AND tr."updateTime" < (SELECT end_ts FROM params)
      AND tr."createTime" >= TIMESTAMP ''2026-01-01 00:00:00''
      AND tr."businessType" IN (''Consumption'', ''Credit'', ''Refund'', ''Reversal'')
),
-- 2. 公共根账户映射（直接读 public.api_account_relation）
account_root_relation AS (
    SELECT
        account_id::varchar AS account_id,
        root_id::varchar AS root_id
    FROM public.api_account_relation
    WHERE delete_time IS NULL
),
-- 3. 汇总 5 大业务经营指标的单笔原始流水（不含调账表已订购，原始业务表均直查 public）
raw_events AS (
    -- 3.1 量子卡净消费额（保留全部相关状态维度，仅 Closed/Pending 且未删除计入有效金额，Pending->Failed 自动产出 0 值原地覆盖）
    SELECT
        ''card:'' || tr.id::text AS biz_key,
        tr."createTime"::timestamp AS biz_time,
        tr."createTime"::date AS report_date,
        ''card_net_spend''::varchar(64) AS metric_code,
        ''NET_SPEND''::varchar(64) AS sub_type,
        tr."accountId"::varchar(64) AS account_id,
        CASE
            WHEN tr."deleteTime" IS NULL AND tr.status IN (''Closed'', ''Pending'') AND tr."businessType" = ''Consumption''
                THEN COALESCE(tr."originalAmount", 0)::numeric(20,4)
            WHEN tr."deleteTime" IS NULL AND tr.status IN (''Closed'', ''Pending'') AND tr."businessType" IN (''Credit'', ''Refund'', ''Reversal'')
                THEN -COALESCE(tr."originalAmount", 0)::numeric(20,4)
            ELSE 0::numeric(20,4)
        END AS metric_amount,
        0::numeric(20,4) AS metric_fee,
        CASE
            WHEN tr."deleteTime" IS NULL AND tr.status IN (''Closed'', ''Pending'') THEN 1::bigint
            ELSE 0::bigint
        END AS metric_count
    FROM public."qbit_card_transaction" tr
    INNER JOIN affected_card_dates acd
        ON tr."createTime"::date = acd.target_date
    WHERE tr."createTime" >= TIMESTAMP ''2026-01-01 00:00:00''
      AND tr."businessType" IN (''Consumption'', ''Credit'', ''Refund'', ''Reversal'')
      AND tr."accountId" IS NOT NULL

    UNION ALL

    -- 3.2 加密货币兑换额（OnRamp / OffRamp）
    SELECT
        ''crypto:'' || trade.id::text AS biz_key,
        trade.create_time::timestamp AS biz_time,
        trade.create_time::date AS report_date,
        ''crypto_exchange_volume''::varchar(64) AS metric_code,
        CASE
            WHEN trade.side = ''sell'' THEN ''OffRamp''
            WHEN trade.side = ''buy'' THEN ''OnRamp''
            ELSE COALESCE(trade.side, ''UNKNOWN'')
        END::varchar(64) AS sub_type,
        trade.account_id::varchar(64) AS account_id,
        (COALESCE(fer.origin_amount, 0) * COALESCE(fer.usd_rate, 0))::numeric(20,4) AS metric_amount,
        0::numeric(20,4) AS metric_fee,
        1::bigint AS metric_count
    FROM public.crypto_assets_trades trade
    INNER JOIN public.crypto_assets_transfers fer
        ON fer.id = trade.id
       AND fer.delete_time IS NULL
    WHERE trade.delete_time IS NULL
      AND trade.create_time >= (SELECT start_ts FROM params)
      AND trade.create_time < (SELECT end_ts FROM params)
      AND trade.scene = ''NORMAL''
      AND trade.quote_currency = ''USD''
      AND trade.side IN (''sell'', ''buy'')
      AND trade.account_id IS NOT NULL

    UNION ALL

    -- 3.3 全球账户入金（businessCode IN 10003, 10007，来源 public."transfer"）
    SELECT
        ''payin:'' || tr.id::text AS biz_key,
        tr."createTime"::timestamp AS biz_time,
        tr."createTime"::date AS report_date,
        ''account_payin''::varchar(64) AS metric_code,
        ''PAYIN''::varchar(64) AS sub_type,
        tr."accountId"::varchar(64) AS account_id,
        COALESCE(tr."usdAmount", 0)::numeric(20,4) AS metric_amount,
        COALESCE(tr.fee, 0)::numeric(20,4) AS metric_fee,
        1::bigint AS metric_count
    FROM public."transfer" tr
    WHERE tr."deleteTime" IS NULL
      AND tr.status = ''Closed''
      AND tr."businessCode" IN (''10003'', ''10007'')
      AND tr."createTime" >= (SELECT start_ts FROM params)
      AND tr."createTime" < (SELECT end_ts FROM params)
      AND tr."accountId" IS NOT NULL

    UNION ALL

    -- 3.4 全球账户出金（法币 Payment，来源 public."transfer"）
    SELECT
        ''payout_fiat:'' || tr.id::text AS biz_key,
        tr."createTime"::timestamp AS biz_time,
        tr."createTime"::date AS report_date,
        ''account_payout''::varchar(64) AS metric_code,
        ''FIAT_PAYMENT''::varchar(64) AS sub_type,
        tr."accountId"::varchar(64) AS account_id,
        COALESCE(tr."usdAmount", 0)::numeric(20,4) AS metric_amount,
        COALESCE(tr.fee, 0)::numeric(20,4) AS metric_fee,
        1::bigint AS metric_count
    FROM public."transfer" tr
    WHERE tr."deleteTime" IS NULL
      AND tr.status = ''Closed''
      AND tr."businessTypeDetail" = ''Payment''
      AND tr."createTime" >= (SELECT start_ts FROM params)
      AND tr."createTime" < (SELECT end_ts FROM params)
      AND tr."accountId" IS NOT NULL

    UNION ALL

    -- 3.5 全球账户出金（加密电汇 wire，币种均为 USD）
    SELECT
        ''payout_wire:'' || tr.id::text AS biz_key,
        tr.create_time::timestamp AS biz_time,
        tr.create_time::date AS report_date,
        ''account_payout''::varchar(64) AS metric_code,
        ''CRYPTO_WIRE''::varchar(64) AS sub_type,
        tr.account_id::varchar(64) AS account_id,
        COALESCE(tr.origin_amount, 0)::numeric(20,4) AS metric_amount,
        COALESCE(tr.fee, 0)::numeric(20,4) AS metric_fee,
        1::bigint AS metric_count
    FROM public.crypto_assets_transfers tr
    WHERE tr.delete_time IS NULL
      AND tr.status = ''Closed''
      AND tr.action = ''out''
      AND tr.recipient_type = ''wire''
      AND tr.create_time >= (SELECT start_ts FROM params)
      AND tr.create_time < (SELECT end_ts FROM params)
      AND tr.account_id IS NOT NULL

    UNION ALL

    -- 3.6 实体卡发行量（按 cardStyle 拆分，来源 public."qbitPhysicalCard"）
    SELECT
        ''pcard:'' || qpc.id::text AS biz_key,
        qpc."createTime"::timestamp AS biz_time,
        qpc."createTime"::date AS report_date,
        ''physical_card_issuance''::varchar(64) AS metric_code,
        COALESCE(NULLIF(TRIM(qpc."cardStyle"), ''''), ''Unknown'')::varchar(64) AS sub_type,
        qpc."accountId"::varchar(64) AS account_id,
        0::numeric(20,4) AS metric_amount,
        0::numeric(20,4) AS metric_fee,
        1::bigint AS metric_count
    FROM public."qbitPhysicalCard" qpc
    WHERE qpc."deleteTime" IS NULL
      AND qpc."createTime" >= (SELECT start_ts FROM params)
      AND qpc."createTime" < (SELECT end_ts FROM params)
      AND qpc."accountId" IS NOT NULL
),
-- 4. 补齐顶层根账户 root_account_id
events_with_root AS (
    SELECT
        e.biz_key,
        e.biz_time,
        e.report_date,
        e.metric_code,
        e.sub_type,
        e.account_id,
        COALESCE(aar.root_id, e.account_id)::varchar(64) AS root_account_id,
        e.metric_amount,
        e.metric_fee,
        e.metric_count
    FROM raw_events e
    LEFT JOIN account_root_relation aar
        ON aar.account_id = e.account_id
),
-- 5. 第一优先级：按交易 create_time 匹配子账户直连的历史销售/AM
direct_sale_rel AS (
    SELECT biz_key, sale_id, am_id
    FROM (
        SELECT
            e.biz_key,
            sr.sale_id,
            sr.am_id,
            ROW_NUMBER() OVER (
                PARTITION BY e.biz_key
                ORDER BY sr.relation_start_time DESC
            ) AS rn
        FROM events_with_root e
        INNER JOIN dim.dim_sale_account_relation_p sr
            ON sr.relation_account_id = e.account_id
           AND sr.delete_time IS NULL
           AND e.biz_time >= sr.relation_start_time
           AND (e.biz_time < sr.relation_end_time OR sr.relation_end_time IS NULL)
    ) t
    WHERE rn = 1
),
-- 6. 第二优先级：子账户未命中时，按交易 create_time 回退匹配根账户的历史销售/AM
root_sale_rel AS (
    SELECT biz_key, sale_id, am_id
    FROM (
        SELECT
            e.biz_key,
            sr.sale_id,
            sr.am_id,
            ROW_NUMBER() OVER (
                PARTITION BY e.biz_key
                ORDER BY sr.relation_start_time DESC
            ) AS rn
        FROM events_with_root e
        INNER JOIN dim.dim_sale_account_relation_p sr
            ON sr.relation_account_id = e.root_account_id
           AND sr.delete_time IS NULL
           AND e.biz_time >= sr.relation_start_time
           AND (e.biz_time < sr.relation_end_time OR sr.relation_end_time IS NULL)
    ) t
    WHERE rn = 1
),
-- 7. 业务流水按 (report_date, metric_code, sub_type, root_account_id, sale_id, am_id) 聚合
biz_daily_agg AS (
    SELECT
        e.report_date,
        e.metric_code,
        e.sub_type,
        e.root_account_id,
        NULLIF(TRIM(COALESCE(d.sale_id, r.sale_id)), '''')::varchar(64) AS sale_id,
        NULLIF(TRIM(COALESCE(d.am_id, r.am_id)), '''')::varchar(64) AS am_id,
        SUM(e.metric_amount)::numeric(20,4) AS metric_amount,
        SUM(e.metric_fee)::numeric(20,4) AS metric_fee,
        SUM(e.metric_count)::bigint AS metric_count
    FROM events_with_root e
    LEFT JOIN direct_sale_rel d
        ON d.biz_key = e.biz_key
    LEFT JOIN root_sale_rel r
        ON r.biz_key = e.biz_key
       AND d.biz_key IS NULL
    GROUP BY 1, 2, 3, 4, 5, 6
),
-- 8. 实体卡已订购（ORDERED，单独统计，来源财务调整表 PHYSICAL_CARD_SALES，按记录条数统计）
ordered_pcard_agg AS (
    SELECT
        a.business_date AS report_date,
        ''physical_card_issuance''::varchar(64) AS metric_code,
        ''ORDERED''::varchar(64) AS sub_type,
        a.root_account_id::varchar(64) AS root_account_id,
        NULLIF(TRIM(a.sale_id), '''')::varchar(64) AS sale_id,
        NULLIF(TRIM(a.am_id), '''')::varchar(64) AS am_id,
        0::numeric(20,4) AS metric_amount,
        0::numeric(20,4) AS metric_fee,
        COUNT(*)::bigint AS metric_count
    FROM ods.ods_qbit_finance_adjustment a
    WHERE a.delete_time IS NULL
      AND a.status = ''Approved''
      AND a.adjustment_type = ''PHYSICAL_CARD_SALES''
      AND a.business_date >= (SELECT start_date FROM params)
      AND a.business_date < (SELECT end_date FROM params)
      AND a.root_account_id IS NOT NULL
    GROUP BY 1, 4, 5, 6
),
all_daily AS (
    SELECT * FROM biz_daily_agg
    UNION ALL
    SELECT * FROM ordered_pcard_agg
)
SELECT
    abs(hashtext(concat_ws('':'',
        to_char(report_date, ''YYYYMMDD''),
        metric_code,
        sub_type,
        root_account_id,
        COALESCE(sale_id, ''''),
        COALESCE(am_id, '''')
    )))::bigint AS id,
    report_date,
    metric_code,
    sub_type,
    root_account_id,
    sale_id,
    am_id,
    metric_amount,
    metric_fee,
    metric_count,
    CURRENT_DATE AS last_refresh_date,
    1::int4 AS version,
    ''daily flink cdc refresh''::varchar AS remarks,
    now()::timestamp(6) AS create_time,
    now()::timestamp(6) AS update_time,
    NULL::timestamp(6) AS delete_time
FROM all_daily) AS sales_biz_metric_daily_src',
    'username' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '5000',
    'scan.auto-commit' = 'false'
);

CREATE TEMPORARY TABLE sink_dws_sales_business_metric_daily_p (
    id                BIGINT,
    report_date       DATE,
    metric_code       STRING,
    sub_type          STRING,
    root_account_id   STRING,
    sale_id           STRING,
    am_id             STRING,
    metric_amount     DECIMAL(20, 4),
    metric_fee        DECIMAL(20, 4),
    metric_count      BIGINT,
    last_refresh_date DATE,
    version           INT,
    remarks           STRING,
    create_time       TIMESTAMP(6),
    update_time       TIMESTAMP(6),
    delete_time       TIMESTAMP(6),
    PRIMARY KEY (id, report_date) NOT ENFORCED
) WITH (
    'connector' = 'adbpg',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'tableName' = 'dws_sales_business_metric_daily_p',
    'targetSchema' = 'dws',
    'userName' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'writeMode' = 'upsert',
    'batchSize' = '2000'
);

INSERT INTO sink_dws_sales_business_metric_daily_p
SELECT
    id,
    report_date,
    metric_code,
    sub_type,
    root_account_id,
    sale_id,
    am_id,
    metric_amount,
    metric_fee,
    metric_count,
    last_refresh_date,
    1 AS version,
    CAST('daily flink cdc refresh' AS STRING) AS remarks,
    CAST(CURRENT_TIMESTAMP AS TIMESTAMP(6)) AS create_time,
    CAST(CURRENT_TIMESTAMP AS TIMESTAMP(6)) AS update_time,
    CAST(NULL AS TIMESTAMP(6)) AS delete_time
FROM source_sales_business_metric_daily;
