-- ============================================================
-- no-KYC 名单全量匹配跑批脚本（ADB PG / PostgreSQL 兼容）
-- 执行方式：DMS / ADB 控制台整段执行（同一会话执行，set_config 会话变量在后续语句生效）
-- 每日定时与临时手动跑批共用：
--   - 每日定时：保持参数区默认值
--   - 临时手动：修改参数区的 trigger_cause（如 '合规临时撞库'）后整段执行
-- 脚本前须已执行 dws_no_kyc_match_schema.sql；名单表/免疫表/业务表由同步工具提前同步到数仓
-- ============================================================

-- ============================================================
-- 参数区（临时手动跑批时按需修改）
-- ============================================================
SELECT set_config('dw.no_kyc_trigger_cause', '每日全量匹配', false);
SELECT set_config('dw.no_kyc_scope', '全量存量客户', false);

-- 生成唯一任务 ID：时间 + 序列，支持同日多次/临时手动跑批
SELECT set_config('dw.no_kyc_task_id',
    'NO_KYC_' || to_char(now(), 'YYYYMMDD_HH24MISS') || '_'
    || lpad(nextval('dws.dws_no_kyc_match_task_seq')::text, 4, '0'),
    false);

-- ============================================================
-- Step 1：插入 RUNNING 任务记录（留下任务执行痕迹）
-- ============================================================
INSERT INTO dws.dws_no_kyc_match_task
    (task_id, trigger_scene, trigger_cause, scope, status, progress, matched_rows, created_at, updated_at)
VALUES
    (current_setting('dw.no_kyc_task_id'), 'FULL_SCAN',
     current_setting('dw.no_kyc_trigger_cause'), current_setting('dw.no_kyc_scope'),
     'RUNNING', 0, 0, now(), now());

-- ============================================================
-- Step 2：全量匹配并写入命中证据记录
--   匹配对象：风险名单 ACTIVE 条目（DOMAIN / EMAIL / BRAND）
--   数据来源：客户 KYC/KYB/合规/店铺/持卡人/平台用户数据（不筛业务状态，仅过滤删除标记/isLatest）
--   免疫过滤：排除 ods.ods_risk_no_kyc_alert_suppression 中未解除且未到期的 客户×条目
--   说明：保留全部原始命中证据行，不做聚合；聚合由 xxl-job 同步时查询完成
-- ============================================================
WITH list_items AS (
    -- 参与匹配的 ACTIVE 名单条目
    SELECT id, dim, value, normalized_value
      FROM ods.ods_risk_name_list
     WHERE name_list_type IN ('NO_KYC_HIGH_RISK_PENDING', 'NO_KYC_HIGH_RISK_CONFIRMED')
       AND status = 'ACTIVE'
),
website_src AS (
    -- 网站来源 1：KYC 企业业务网站入口
    SELECT k."accountId"::varchar(64) AS account_id,
           cbi."websiteUrl" AS raw_value,
           'CddCompanyBusinessInformation.websiteUrl'::varchar(128) AS customer_source,
           ('hasWebsite=' || COALESCE(cbi."hasWebsite"::text, 'null'))::varchar(500) AS extra
      FROM "cddKyc" k
      JOIN "CddCompanyBusinessInformation" cbi
        ON cbi."kycId" = k.id
       AND cbi."deleteTime" IS NULL
     WHERE k."isLatest" = true
       AND k."kycType" = 'Business'
       AND k."deleteTime" IS NULL
    UNION ALL
    -- 网站来源 2：KYB 各产品 cddKybDetail 的网站类字段
    SELECT kyb."accountId"::varchar(64) AS account_id,
           d.value AS raw_value,
           ('cddKybDetail.' || d.key)::varchar(128) AS customer_source,
           (kyb."businessType" || ' / ' || d.key)::varchar(500) AS extra
      FROM "cddKyb" kyb
      JOIN "cddKybDetail" d
        ON d."kybId" = kyb.id
       AND d."deleteTime" IS NULL
       AND d.key IN ('website', 'officialWebsite', 'webPage', 'websiteName', 'adWebsite')
     WHERE kyb."isLatest" = true
       AND kyb."deleteTime" IS NULL
    UNION ALL
    -- 网站来源 3：店铺授权 / 手动添加的店铺
    SELECT s."accountId"::varchar(64) AS account_id,
           s."shopUrl" AS raw_value,
           'shopAuth.shopUrl'::varchar(128) AS customer_source,
           (COALESCE(s."shopName", '') || ' / status=' || COALESCE(s.status, '')
            || ' / kybShop=' || COALESCE(s."kybShop"::text, ''))::varchar(500) AS extra
      FROM "shopAuth" s
     WHERE s."deleteTime" IS NULL
    UNION ALL
    -- 网站来源 4：API 合规资料（CAAS）
    SELECT o.account_id::varchar(64) AS account_id,
           o.url AS raw_value,
           'open_api_compliance_extend.url'::varchar(128) AS customer_source,
           COALESCE(o.product_name, '')::varchar(500) AS extra
      FROM open_api_compliance_extend o
     WHERE o.delete_time IS NULL
    UNION ALL
    -- 网站来源 5：API 合规资料（BAAS）
    SELECT b.account_id::varchar(64) AS account_id,
           b.url AS raw_value,
           'baas_open_api_compliance_extend.url'::varchar(128) AS customer_source,
           COALESCE(b.product_name, '')::varchar(500) AS extra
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
                           regexp_replace(btrim(raw_value), '^[A-Za-z][A-Za-z0-9+.-]*://', ''),
                           '[/?#].*$', ''),
                       ':[0-9]+$', ''),
                   '^www\.', '')
           ) AS host
      FROM website_src
     WHERE raw_value IS NOT NULL
       AND btrim(raw_value) <> ''
),
website_valid AS (
    -- 仅保留合法域名的 host（至少包含一个点、合法标签与顶级域）
    SELECT account_id, customer_value, customer_source, extra, host
      FROM website_norm
     WHERE host ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$'
       AND host ~ '\.[a-z][a-z0-9-]{1,62}$'
),
email_src AS (
    -- 邮箱来源 1：企业 KYC 人员邮箱（最新 Business KYC）
    SELECT k."accountId"::varchar(64) AS account_id,
           p.email AS raw_value,
           'cddBusinessPerson.email'::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra
      FROM "cddKyc" k
      JOIN "cddKycBusinessDetail" d
        ON d."kycId" = k.id
       AND d."deleteTime" IS NULL
      JOIN "cddBusinessPerson" p
        ON p."kycDetailId" = d.id
       AND p."deleteTime" IS NULL
     WHERE k."isLatest" = true
       AND k."kycType" = 'Business'
       AND k."deleteTime" IS NULL
       AND p.email IS NOT NULL
       AND btrim(p.email) <> ''
    UNION ALL
    -- 邮箱来源 2：持卡人邮箱
    SELECT c.account_id::varchar(64) AS account_id,
           c.email AS raw_value,
           'cardholder.email'::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra
      FROM cardholder c
     WHERE c.delete_time IS NULL
       AND c.email IS NOT NULL
       AND btrim(c.email) <> ''
    UNION ALL
    -- 邮箱来源 3：平台用户邮箱（user.id = accountUser.userId，accountUser.accountId = account.id）
    SELECT a.id::varchar(64) AS account_id,
           u.email AS raw_value,
           'user.email'::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra
      FROM "user" u
      JOIN "accountUser" au
        ON au."userId" = u.id::text
       AND au."deleteTime" IS NULL
      JOIN account a
        ON a.id::text = au."accountId"
     WHERE u."deleteTime" IS NULL
       AND u.email IS NOT NULL
       AND btrim(u.email) <> ''
),
email_norm AS (
    SELECT account_id,
           btrim(raw_value) AS customer_value,
           customer_source,
           extra,
           lower(btrim(raw_value)) AS email_norm,
           regexp_replace(lower(btrim(raw_value)), '^.*@', '') AS email_domain
      FROM email_src
),
brand_src AS (
    -- 品牌来源 1：统一品牌表（不区分 source_type，全部纳入）
    SELECT b.account_id::varchar(64) AS account_id,
           b.brand_name AS raw_value,
           'account_brand_name.brand_name'::varchar(128) AS customer_source,
           ('source_type=' || COALESCE(b.source_type, ''))::varchar(500) AS extra,
           lower(btrim(regexp_replace(COALESCE(NULLIF(b.normalized_name, ''), b.brand_name),
                                      '[[:space:]]+', ' ', 'g'))) AS brand_norm
      FROM account_brand_name b
     WHERE b.delete_time IS NULL
       AND b.brand_name IS NOT NULL
       AND btrim(b.brand_name) <> ''
    UNION ALL
    -- 品牌来源 2：KYB 店铺名（shopName）
    SELECT kyb."accountId"::varchar(64) AS account_id,
           d.value AS raw_value,
           'cddKybDetail.shopName'::varchar(128) AS customer_source,
           (kyb."businessType" || ' / ' || d.key)::varchar(500) AS extra,
           lower(btrim(regexp_replace(d.value, '[[:space:]]+', ' ', 'g'))) AS brand_norm
      FROM "cddKyb" kyb
      JOIN "cddKybDetail" d
        ON d."kybId" = kyb.id
       AND d."deleteTime" IS NULL
       AND d.key = 'shopName'
     WHERE kyb."isLatest" = true
       AND kyb."deleteTime" IS NULL
       AND d.value IS NOT NULL
       AND btrim(d.value) <> ''
    UNION ALL
    -- 品牌来源 3：API 合规资料（CAAS）product_name
    SELECT o.account_id::varchar(64) AS account_id,
           o.product_name AS raw_value,
           'open_api_compliance_extend.product_name'::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra,
           lower(btrim(regexp_replace(o.product_name, '[[:space:]]+', ' ', 'g'))) AS brand_norm
      FROM open_api_compliance_extend o
     WHERE o.delete_time IS NULL
       AND o.product_name IS NOT NULL
       AND btrim(o.product_name) <> ''
    UNION ALL
    -- 品牌来源 4：API 合规资料（BAAS）product_name
    SELECT b.account_id::varchar(64) AS account_id,
           b.product_name AS raw_value,
           'baas_open_api_compliance_extend.product_name'::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra,
           lower(btrim(regexp_replace(b.product_name, '[[:space:]]+', ' ', 'g'))) AS brand_norm
      FROM baas_open_api_compliance_extend b
     WHERE b.delete_time IS NULL
       AND b.product_name IS NOT NULL
       AND btrim(b.product_name) <> ''
    UNION ALL
    -- 品牌来源 5：shopAuth 店铺名
    SELECT s."accountId"::varchar(64) AS account_id,
           s."shopName" AS raw_value,
           'shopAuth.shopName'::varchar(128) AS customer_source,
           NULL::varchar(500) AS extra,
           lower(btrim(regexp_replace(s."shopName", '[[:space:]]+', ' ', 'g'))) AS brand_norm
      FROM "shopAuth" s
     WHERE s."deleteTime" IS NULL
       AND s."shopName" IS NOT NULL
       AND btrim(s."shopName") <> ''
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
       AND brand_norm <> ''
),
matches AS (
    -- A. DOMAIN 条目 × 客户网站：域名后缀匹配（host = value OR host LIKE '%.' || value）
    SELECT w.account_id,
           li.id AS list_item_id,
           li.dim AS hit_field,
           li.normalized_value AS hit_value,
           w.customer_source,
           w.customer_value,
           w.extra
      FROM website_valid w
      JOIN list_items li
        ON li.dim = 'DOMAIN'
       AND (w.host = li.normalized_value OR w.host LIKE '%.' || li.normalized_value)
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
        ON li.dim = 'EMAIL'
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
        ON li.dim = 'BRAND'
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
        ON li.dim = 'BRAND'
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
        ON li.dim = 'BRAND'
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
INSERT INTO dws.dws_no_kyc_match_hit
    (task_id, account_id, customer_name, list_item_id, hit_field, hit_value,
     customer_source, customer_value, extra, hit_at)
SELECT current_setting('dw.no_kyc_task_id'),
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
                   COALESCE(NULLIF(btrim(a."verifiedName"), ''), NULLIF(btrim(a."verifiedNameEn"), '')),
                   255
               ) AS customer_name
          FROM account a
  ) a ON a.account_id = d.account_id;

-- ============================================================
-- Step 3：任务完成，更新 DONE、进度、命中行数、完成时间
-- ============================================================
UPDATE dws.dws_no_kyc_match_task
   SET status = 'DONE',
       progress = 100,
       matched_rows = (SELECT count(*)
                         FROM dws.dws_no_kyc_match_hit
                        WHERE task_id = current_setting('dw.no_kyc_task_id'))::int,
       finished_at = now(),
       updated_at = now()
 WHERE task_id = current_setting('dw.no_kyc_task_id');

-- ============================================================
-- 失败处理（脚本执行异常时由执行人/运维手工执行；task_id 替换为实际值或使用当前会话变量）
-- 执行后 xxl-job 会把 FAILED 任务记录同步到 risk_no_kyc_scan_task（不生成告警）
-- ============================================================
-- UPDATE dws.dws_no_kyc_match_task
--    SET status = 'FAILED',
--        finished_at = now(),
--        updated_at = now()
--  WHERE task_id = current_setting('dw.no_kyc_task_id');
