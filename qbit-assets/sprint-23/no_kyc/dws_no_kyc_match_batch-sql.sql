--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-12-24
-- Description:    no-KYC 名单全量匹配每日 Flink JDBC batch
-- 作业元信息：
--   作业类型：批处理（ADBPG JDBC 查询 + ADBPG 命中表 insert）
--   运行方式：每日调度，每次执行一次全量匹配
--   运行参数：无，task_id 由 DWS 序列自动生成
--   手动配置：trigger_cause、scope，在下方参数区修改
-- Notes:
--   1. 匹配逻辑沿用 dws_no_kyc_match_run.sql，作为 ADBPG JDBC source 子查询执行。
--   2. 作业按 RUNNING -> 命中写入 -> DONE 顺序更新任务表；异常时需将最新 RUNNING 任务更新为 FAILED。
--   3. task_id 在 ADBPG source 查询中通过 dws.dws_no_kyc_match_task_seq 生成。调度器需限制同一作业不并发运行。
--   4. 运行前需确保名单、免疫表和客户业务表均已同步至 ADBPG，且 source 查询中的表名可访问。
--   5. 命中表 sink 使用 insert 并省略 BIGSERIAL id，由目标表生成 id。需在目标 ADBPG connector 上验证 insert/default 行为。
--********************************************************************--

SET 'parallelism.default' = '1';
SET 'sink.parallelism' = '1';
SET 'table.dml-sync' = 'true';
SET 'execution.application-management.enabled' = 'true';
SET 'execution.multi-jobs-in-application.enable' = 'true';
SET 'pipeline.operator-chaining' = 'true';
SET 'execution.checkpointing.interval' = '5min';
SET 'execution.checkpointing.max-concurrent-checkpoints' = '1';
SET 'execution.checkpointing.timeout' = '30min';
SET 'table.exec.mini-batch.enabled' = 'false';
SET 'restart-strategy.type' = 'fixed-delay';
SET 'restart-strategy.fixed-delay.attempts' = '1';
SET 'restart-strategy.fixed-delay.delay' = '60s';

-- ==============================================
-- 参数区：临时手动跑批时按需修改 trigger_cause 和 scope
-- task_id 由下方 JDBC source 从 DWS 序列自动生成
-- ==============================================
CREATE TEMPORARY VIEW v_no_kyc_match_run_config AS
SELECT
    '每日全量匹配' AS trigger_cause,
    '全量存量客户' AS scan_scope;

CREATE TEMPORARY TABLE source_no_kyc_task_start (
    task_id STRING,
    created_at TIMESTAMP(3)
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'table-name' = '(SELECT ''NO_KYC_'' || to_char(now(), ''YYYYMMDD_HH24MISS'') || ''_'' || lpad(nextval(''dws.dws_no_kyc_match_task_seq'')::text, 4, ''0'') AS task_id, CURRENT_TIMESTAMP::timestamp(3) AS created_at) AS no_kyc_task_start',
    'username' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '1'
);

CREATE TEMPORARY TABLE source_no_kyc_match_hit (
    task_id STRING,
    account_id STRING,
    customer_name STRING,
    list_item_id BIGINT,
    hit_field STRING,
    hit_value STRING,
    customer_source STRING,
    customer_value STRING,
    extra STRING,
    hit_at TIMESTAMP(3)
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'table-name' = '(WITH list_items AS (
    -- 参与匹配的 ACTIVE 名单条目
    SELECT id, dim, value, normalized_value
      FROM ods.ods_risk_name_list
     WHERE name_list_type IN (''NO_KYC_HIGH_RISK_PENDING'', ''NO_KYC_HIGH_RISK_CONFIRMED'')
       AND status = ''ACTIVE''
),
website_src AS (
    -- 网站来源 1：KYC 企业业务网站入口
    SELECT k."accountId"::varchar(64) AS account_id,
           cbi."websiteUrl" AS raw_value,
           ''CddCompanyBusinessInformation.websiteUrl''::varchar(128) AS customer_source,
           (''hasWebsite='' || COALESCE(cbi."hasWebsite"::text, ''null''))::varchar(500) AS extra
      FROM "cddKyc" k
      JOIN "CddCompanyBusinessInformation" cbi
        ON cbi."kycId" = k.id
       AND cbi."deleteTime" IS NULL
     WHERE k."isLatest" = true
       AND k."kycType" = ''Business''
       AND k."deleteTime" IS NULL
    UNION ALL
    -- 网站来源 2：KYB 各产品 cddKybDetail 的网站类字段
    SELECT kyb."accountId"::varchar(64) AS account_id,
           d.value AS raw_value,
           (''cddKybDetail.'' || d.key)::varchar(128) AS customer_source,
           (kyb."businessType" || '' / '' || d.key)::varchar(500) AS extra
      FROM "cddKyb" kyb
      JOIN "cddKybDetail" d
        ON d."kybId" = kyb.id
       AND d."deleteTime" IS NULL
       AND d.key IN (''website'', ''officialWebsite'', ''webPage'', ''websiteName'', ''adWebsite'')
     WHERE kyb."isLatest" = true
       AND kyb."deleteTime" IS NULL
    UNION ALL
    -- 网站来源 3：店铺授权 / 手动添加的店铺
    SELECT s."accountId"::varchar(64) AS account_id,
           s."shopUrl" AS raw_value,
           ''shopAuth.shopUrl''::varchar(128) AS customer_source,
           (COALESCE(s."shopName", '''') || '' / status='' || COALESCE(s.status, '''')
            || '' / kybShop='' || COALESCE(s."kybShop"::text, ''''))::varchar(500) AS extra
      FROM "shopAuth" s
     WHERE s."deleteTime" IS NULL
    UNION ALL
    -- 网站来源 4：API 合规资料（CAAS）
    SELECT o.account_id::varchar(64) AS account_id,
           o.url AS raw_value,
           ''open_api_compliance_extend.url''::varchar(128) AS customer_source,
           COALESCE(o.product_name, '''')::varchar(500) AS extra
      FROM open_api_compliance_extend o
     WHERE o.delete_time IS NULL
    UNION ALL
    -- 网站来源 5：API 合规资料（BAAS）
    SELECT b.account_id::varchar(64) AS account_id,
           b.url AS raw_value,
           ''baas_open_api_compliance_extend.url''::varchar(128) AS customer_source,
           COALESCE(b.product_name, '''')::varchar(500) AS extra
      FROM baas_open_api_compliance_extend b
     WHERE b.delete_time IS NULL
),
website_norm AS (
    -- 网站归一化：去协议、去路径/query/fragment、去端口、去前导 www.、转小写
    SELECT account_id,
           btrim(raw_value) AS customer_value,
           customer_source,
           extra,
           lower(
               regexp_replace(
                   regexp_replace(
                       regexp_replace(
                           regexp_replace(btrim(raw_value), ''^[A-Za-z][A-Za-z0-9+.-]*://'', ''''),
                           ''[/?#].*$'', ''''),
                       '':[0-9]+$'', ''''),
                   ''^www\.'', '''')
           ) AS host
      FROM website_src
     WHERE raw_value IS NOT NULL
       AND btrim(raw_value) <> ''''
),
website_valid AS (
    -- 仅保留合法域名的 host（至少包含一个点、合法标签与顶级域）
    SELECT account_id, customer_value, customer_source, extra, host
      FROM website_norm
     WHERE host ~ ''^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$''
       AND host ~ ''\.[a-z][a-z0-9-]{1,62}$''
),
email_src AS (
    -- 邮箱来源 1：企业 KYC 人员邮箱（最新 Business KYC）
    SELECT k."accountId"::varchar(64) AS account_id,
           p.email AS raw_value,
           ''cddBusinessPerson.email''::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra
      FROM "cddKyc" k
      JOIN "cddKycBusinessDetail" d
        ON d."kycId" = k.id
       AND d."deleteTime" IS NULL
      JOIN "cddBusinessPerson" p
        ON p."kycDetailId" = d.id
       AND p."deleteTime" IS NULL
     WHERE k."isLatest" = true
       AND k."kycType" = ''Business''
       AND k."deleteTime" IS NULL
       AND p.email IS NOT NULL
       AND btrim(p.email) <> ''''
    UNION ALL
    -- 邮箱来源 2：持卡人邮箱
    SELECT c.account_id::varchar(64) AS account_id,
           c.email AS raw_value,
           ''cardholder.email''::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra
      FROM cardholder c
     WHERE c.delete_time IS NULL
       AND c.email IS NOT NULL
       AND btrim(c.email) <> ''''
    UNION ALL
    -- 邮箱来源 3：平台用户邮箱（user.id = accountUser.userId，accountUser.accountId = account.id）
    SELECT a.id::varchar(64) AS account_id,
           u.email AS raw_value,
           ''user.email''::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra
      FROM "user" u
      JOIN "accountUser" au
        ON au."userId" = u.id::text
       AND au."deleteTime" IS NULL
      JOIN account a
        ON a.id::text = au."accountId"
     WHERE u."deleteTime" IS NULL
       AND u.email IS NOT NULL
       AND btrim(u.email) <> ''''
),
email_norm AS (
    SELECT account_id,
           btrim(raw_value) AS customer_value,
           customer_source,
           extra,
           lower(btrim(raw_value)) AS email_norm,
           regexp_replace(lower(btrim(raw_value)), ''^.*@'', '''') AS email_domain
      FROM email_src
),
brand_src AS (
    -- 品牌来源 1：统一品牌表（不区分 source_type，全部纳入）
    SELECT b.account_id::varchar(64) AS account_id,
           b.brand_name AS raw_value,
           ''account_brand_name.brand_name''::varchar(128) AS customer_source,
           (''source_type='' || COALESCE(b.source_type, ''''))::varchar(500) AS extra,
           lower(btrim(regexp_replace(COALESCE(NULLIF(b.normalized_name, ''''), b.brand_name),
                                      ''[[:space:]]+'', '' '', ''g''))) AS brand_norm
      FROM account_brand_name b
     WHERE b.delete_time IS NULL
       AND b.brand_name IS NOT NULL
       AND btrim(b.brand_name) <> ''''
    UNION ALL
    -- 品牌来源 2：KYB 店铺名（shopName）
    SELECT kyb."accountId"::varchar(64) AS account_id,
           d.value AS raw_value,
           ''cddKybDetail.shopName''::varchar(128) AS customer_source,
           (kyb."businessType" || '' / '' || d.key)::varchar(500) AS extra,
           lower(btrim(regexp_replace(d.value, ''[[:space:]]+'', '' '', ''g''))) AS brand_norm
      FROM "cddKyb" kyb
      JOIN "cddKybDetail" d
        ON d."kybId" = kyb.id
       AND d."deleteTime" IS NULL
       AND d.key = ''shopName''
     WHERE kyb."isLatest" = true
       AND kyb."deleteTime" IS NULL
       AND d.value IS NOT NULL
       AND btrim(d.value) <> ''''
    UNION ALL
    -- 品牌来源 3：API 合规资料（CAAS）product_name
    SELECT o.account_id::varchar(64) AS account_id,
           o.product_name AS raw_value,
           ''open_api_compliance_extend.product_name''::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra,
           lower(btrim(regexp_replace(o.product_name, ''[[:space:]]+'', '' '', ''g''))) AS brand_norm
      FROM open_api_compliance_extend o
     WHERE o.delete_time IS NULL
       AND o.product_name IS NOT NULL
       AND btrim(o.product_name) <> ''''
    UNION ALL
    -- 品牌来源 4：API 合规资料（BAAS）product_name
    SELECT b.account_id::varchar(64) AS account_id,
           b.product_name AS raw_value,
           ''baas_open_api_compliance_extend.product_name''::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra,
           lower(btrim(regexp_replace(b.product_name, ''[[:space:]]+'', '' '', ''g''))) AS brand_norm
      FROM baas_open_api_compliance_extend b
     WHERE b.delete_time IS NULL
       AND b.product_name IS NOT NULL
       AND btrim(b.product_name) <> ''''
    UNION ALL
    -- 品牌来源 5：shopAuth 店铺名
    SELECT s."accountId"::varchar(64) AS account_id,
           s."shopName" AS raw_value,
           ''shopAuth.shopName''::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra,
           lower(btrim(regexp_replace(s."shopName", ''[[:space:]]+'', '' '', ''g''))) AS brand_norm
      FROM "shopAuth" s
     WHERE s."deleteTime" IS NULL
       AND s."shopName" IS NOT NULL
       AND btrim(s."shopName") <> ''''
),
brand_norm_src AS (
    SELECT account_id, customer_value, customer_source, extra, brand_norm
      FROM (
        SELECT account_id,
               btrim(raw_value) AS customer_value,
               customer_source,
               extra,
               brand_norm
          FROM brand_src
      ) t
     WHERE brand_norm IS NOT NULL
       AND brand_norm <> ''''
),
matches AS (
    -- A. DOMAIN 条目 × 客户网站：域名后缀匹配（host = value OR host LIKE ''%.'' || value）
    SELECT w.account_id,
           li.id AS list_item_id,
           li.dim AS hit_field,
           li.normalized_value AS hit_value,
           w.customer_source,
           w.customer_value,
           w.extra
      FROM website_valid w
      JOIN list_items li
        ON li.dim = ''DOMAIN''
       AND (w.host = li.normalized_value OR w.host LIKE ''%.'' || li.normalized_value)
    UNION ALL
    -- B. EMAIL 条目 × 客户邮箱：不区分大小写整邮箱精确匹配（不判断是否 @ 开头，不做后缀匹配）
    SELECT e.account_id,
           li.id AS list_item_id,
           li.dim AS hit_field,
           li.normalized_value AS hit_value,
           e.customer_source,
           e.customer_value,
           e.extra
      FROM email_norm e
      JOIN list_items li
        ON li.dim = ''EMAIL''
       AND e.email_norm = lower(li.normalized_value)
    UNION ALL
    -- C. BRAND 条目 × 客户品牌字段：不区分大小写子串包含
    SELECT b.account_id,
           li.id AS list_item_id,
           li.dim AS hit_field,
           li.normalized_value AS hit_value,
           b.customer_source,
           b.customer_value,
           b.extra
      FROM brand_norm_src b
      JOIN list_items li
        ON li.dim = ''BRAND''
       AND strpos(b.brand_norm, lower(li.normalized_value)) > 0
    UNION ALL
    -- D. BRAND 条目 × 客户网站域名：不区分大小写子串包含
    SELECT w.account_id,
           li.id AS list_item_id,
           li.dim AS hit_field,
           li.normalized_value AS hit_value,
           w.customer_source,
           w.customer_value,
           w.extra
      FROM website_valid w
      JOIN list_items li
        ON li.dim = ''BRAND''
       AND strpos(w.host, lower(li.normalized_value)) > 0
    UNION ALL
    -- E. BRAND 条目 × 客户邮箱域名（@ 后部分）：不区分大小写子串包含
    SELECT e.account_id,
           li.id AS list_item_id,
           li.dim AS hit_field,
           li.normalized_value AS hit_value,
           e.customer_source,
           e.customer_value,
           e.extra
      FROM email_norm e
      JOIN list_items li
        ON li.dim = ''BRAND''
       AND strpos(e.email_domain, lower(li.normalized_value)) > 0
),
dedup AS (
    -- 证据行精确去重 + 排除有效免疫（released_at IS NULL 且 expire_at > 当前毫秒时间戳）
    SELECT DISTINCT m.account_id,
           m.list_item_id,
           m.hit_field,
           m.hit_value,
           m.customer_source,
           m.customer_value,
           m.extra
      FROM matches m
     WHERE NOT EXISTS (
           SELECT 1
             FROM ods.ods_risk_no_kyc_alert_suppression s
            WHERE s.account_id = m.account_id
              AND s.list_item_id = m.list_item_id
              AND s.released_at IS NULL
              AND s.expire_at > (extract(epoch FROM now()) * 1000)::bigint
     )
)
SELECT (SELECT task_id FROM dws.dws_no_kyc_match_task WHERE status = ''RUNNING'' ORDER BY created_at DESC, task_id DESC LIMIT 1)::varchar(64) AS task_id,
       d.account_id,
       a.customer_name,
       d.list_item_id,
       d.hit_field,
       d.hit_value,
       d.customer_source,
       d.customer_value,
       d.extra,
       now()
  FROM dedup d
  LEFT JOIN (
        SELECT a.id::text AS account_id,
               left(
                   COALESCE(NULLIF(btrim(a."verifiedName"), ''''), NULLIF(btrim(a."verifiedNameEn"), '''')),
                   255
               ) AS customer_name
          FROM account a
  ) a ON a.account_id = d.account_id) AS no_kyc_match_hit_result',
    'username' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '1000'
);

CREATE TEMPORARY TABLE sink_dws_no_kyc_match_task (
    task_id STRING,
    trigger_scene STRING,
    trigger_cause STRING,
    `scope` STRING,
    status STRING,
    progress INT,
    matched_rows INT,
    created_at TIMESTAMP(3),
    finished_at TIMESTAMP(3),
    updated_at TIMESTAMP(3),
    PRIMARY KEY (task_id) NOT ENFORCED
) WITH (
    'connector' = 'adbpg',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'tableName' = 'dws_no_kyc_match_task',
    'targetSchema' = 'dws',
    'userName' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'writeMode' = 'upsert',
    'batchSize' = '200'
);

CREATE TEMPORARY TABLE sink_dws_no_kyc_match_hit (
    task_id STRING,
    account_id STRING,
    customer_name STRING,
    list_item_id BIGINT,
    hit_field STRING,
    hit_value STRING,
    customer_source STRING,
    customer_value STRING,
    extra STRING,
    hit_at TIMESTAMP(3)
) WITH (
    'connector' = 'adbpg',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'tableName' = 'dws_no_kyc_match_hit',
    'targetSchema' = 'dws',
    'userName' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'writeMode' = 'insert',
    'batchSize' = '200'
);

-- 同步 DML 确保以下语句按顺序执行。
INSERT INTO sink_dws_no_kyc_match_task
SELECT
    s.task_id,
    'FULL_SCAN',
    c.trigger_cause,
    c.scan_scope,
    'RUNNING',
    0,
    0,
    s.created_at,
    CAST(NULL AS TIMESTAMP(3)),
    s.created_at
FROM source_no_kyc_task_start s
CROSS JOIN v_no_kyc_match_run_config c;

INSERT INTO sink_dws_no_kyc_match_hit
SELECT task_id, account_id, customer_name, list_item_id, hit_field, hit_value,
       customer_source, customer_value, extra, hit_at
FROM source_no_kyc_match_hit;

CREATE TEMPORARY TABLE source_no_kyc_match_task_done (
    task_id STRING,
    matched_rows INT,
    created_at TIMESTAMP(3),
    finished_at TIMESTAMP(3)
) WITH (
    'connector' = 'jdbc',
    'url' = 'jdbc:postgresql://${secret_values.ADB_PG_VPC_HOSTNAME}:${secret_values.ADB_PG_VPC_PORT}/${secret_values.ADB_PG_DATABASE}',
    'table-name' = '(SELECT t.task_id, COUNT(h.id)::int AS matched_rows, t.created_at, CURRENT_TIMESTAMP::timestamp(3) AS finished_at FROM dws.dws_no_kyc_match_task t LEFT JOIN dws.dws_no_kyc_match_hit h ON h.task_id = t.task_id WHERE t.task_id = (SELECT task_id FROM dws.dws_no_kyc_match_task WHERE status = ''RUNNING'' ORDER BY created_at DESC, task_id DESC LIMIT 1) GROUP BY t.task_id, t.created_at) AS no_kyc_match_task_done',
    'username' = '${secret_values.ADB_PG_USERNAME}',
    'password' = '${secret_values.ADB_PG_PASSWORD}',
    'driver' = 'org.postgresql.Driver',
    'scan.fetch-size' = '1'
);

INSERT INTO sink_dws_no_kyc_match_task
SELECT
    d.task_id,
    'FULL_SCAN',
    c.trigger_cause,
    c.scan_scope,
    'DONE',
    100,
    d.matched_rows,
    d.created_at,
    d.finished_at,
    d.finished_at
FROM source_no_kyc_match_task_done d
CROSS JOIN v_no_kyc_match_run_config c;

-- 作业失败后由调度器执行。调度器需限制同一作业不并发运行：
-- UPDATE dws.dws_no_kyc_match_task
--    SET status = 'FAILED',
--        finished_at = now(),
--        updated_at = now()
--  WHERE task_id = (
--        SELECT task_id
--          FROM dws.dws_no_kyc_match_task
--         WHERE status = 'RUNNING'
--         ORDER BY created_at DESC, task_id DESC
--         LIMIT 1
--  );
