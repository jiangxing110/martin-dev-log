-- ============================================================================
-- 合作伙伴返现分佣（PD-3200）—— 17 个测试客户 × 3 渠道（BB / BZ / IQ）净消费测试数据构建脚本
-- 说明：
--   1. 目标表："qbit_card_transaction"（请按实际库/表名执行，默认 PostgreSQL / Greenplum）
--   2. 覆盖 17 个客户，每个客户均生成 3 个渠道（BB / BZ / IQ）的 Consumption（消费）及 Refund（退款）数据：
--      - BB 渠道：provider = 'BlueBancCardRecharge428820'，completeTime = '2026-11-09 12:44:56.048'
--      - BZ 渠道：provider = 'I2cCardRecharge45492416'，   completeTime = '2026-11-17 17:59:14.599'
--      - IQ 渠道：provider = 'QbitIssuingCardRecharge49387519'，completeTime = '2026-11-03 12:01:23.333'（country = US，命中 NON_HK）
--      注：三个渠道的 completeTime 分别落在 2026-11 的 3 个不同 5 天切片内，可同步验证分段查询逻辑。
--   3. 金额汇总（每个客户每渠道净消费 = 100,000 - 2,000 = 98,000 USD；17 个客户单渠道合计净消费 = 1,666,000 USD，可命中 100 万阶梯）。
--   4. 所有测试数据 remarks 统一标记为 '合伙人返现净消费测试'，支持按 remarks 一键清理与重跑。
-- ============================================================================

-- 0. 重跑前可先清理上次造的数据（幂等）
DELETE FROM "qbit_card_transaction"
WHERE remarks = '合伙人返现净消费测试';

-- 1. 批量生成 17 个客户 × 3 渠道 × (1 条 Consumption + 1 条 Refund) = 102 条测试交易
WITH target_accounts(seq, account_id) AS (
    VALUES
        (1,  '0853608e-f7de-4749-9fcf-84f877a27fdb'),
        (2,  '154e83ed-f280-4781-bea8-97a863fc9c7f'),
        (3,  '579e92e6-e126-4d2b-b464-54897a414080'),
        (4,  '69e3818f-4b12-4f31-9642-091641e4f092'),
        (5,  '7a201893-df8b-4a80-8acb-836a6b210780'),
        (6,  '7f94155a-80bd-4e84-b71f-1643058bf5a5'),
        (7,  '872e5396-9ef3-4649-8acc-c039ba1355d1'),
        (8,  'a78c90d9-35a5-4065-9681-352554bbb522'),
        (9,  'aceec2a9-1fb5-479a-ad0b-2f33994574af'),
        (10, 'bccc7727-4748-4af9-b8e9-f947e920352a'),
        (11, 'bd9a670b-fb7e-46c0-84a3-9a74cbb888b7'),
        (12, 'c2ac76e6-016a-4925-a125-6bfb26e54a07'),
        (13, 'cfd2fd77-9ebc-4b28-8e08-01116f7a3241'),
        (14, 'da997a1f-b6f7-4cf5-a6eb-af45fe90e56f'),
        (15, 'e68366d1-6f7e-41c4-b9f6-da971ff04cd7'),
        (16, 'e7388e93-6310-442f-8a11-14dfe766ecfe'),
        (17, 'ff12262b-ce2d-402e-a88b-dff69003f0da')
),
channel_templates(
    ch_seq, provider, card_id, create_time, update_time, tx_time, complete_time, third_complete_time,
    fee, detail, special_source_data, stan, auth_code, status_log, tx_currency,
    payment_label, platform_label, released
) AS (
    VALUES
        -- BB 渠道模板（参考样本 1）
        (
            1,
            'BlueBancCardRecharge428820',
            'bfbbf360-9735-4658-b949-e5f52a81b7ab',
            '2026-11-09T12:44:16.436+08:00'::timestamptz,
            '2026-11-09T12:44:56.018+08:00'::timestamptz,
            '2026-11-09T12:44:16.48+08:00'::timestamptz,
            '2026-11-09 12:44:56.048'::timestamp,
            '2026-11-09 12:44:56.000'::timestamp,
            0.46::numeric,
            'Amazon*luckinccoffee R Shenzhen       CN',
            '{"originalCurrencyAmount":100000,"originalCurrency":"USD","thirdpartySettleAmount":100000,"thirdpartySettleCurrency":"USD","markupFee":0.16,"markupRate":0.016,"markup_fee":0.16,"fx_markup_fee":0,"fx_markup_fee_rate":0,"markup_fee_rate":0.006,"cross_border_fee":0,"cross_border_collection_fee":0.01,"settleFee":0.3,"settleFeeRate":0.2,"schemeSettleFeeRate":0,"schemeSettleFee":0,"schemeRefundFee":0,"schemeReversalFee":0,"settleCollectionFee":0,"settleCollectionFeeRate":0,"atmFee":0,"atmCollectionFee":0,"crossBorderFeeBaseCollectionRate":0,"crossBorderFeeBaseRate":0.01,"markupCollectionFee":0.01,"markupCollectionRate":0.001,"fx_markup_pass_through_fee_rate":0,"fx_markup_pass_through_fee":0,"markup_collection_fee":0,"markup_collection_fee_rate":0.001,"fx_markup_collection_fee":0,"fx_markup_collection_fee_rate":0,"collectionFee":0,"bindCardVerificationFee":0,"authVerificationFee":0,"failReason":"","name":"Amazon*luckinccoffee R Shenzhen       CN","mcc":"7311","mccCategory":"","city":"","country":"CN","state":"","mid":"400095581105   ","applePayFee":0,"applePayCollectionFee":0,"settleCollectionFeeRateV2":0,"settleFeeRateV2":0.01,"rate":1,"originalUSDAmount":100000,"costAfterExchange":100000,"qbitRate":1,"rateSource":"","isSuccess":true,"code":[1003],"feeIncludesFxCrossBorder":true}',
            NULL,
            '589950',
            '[{"status":"Pending","updatedAt":"2026-11-09T04:44:17.130Z"},{"status":"Closed","updatedAt":"2026-11-09T04:44:56.019Z"}]',
            'USD',
            '',
            'Amazon',
            FALSE
        ),
        -- BZ 渠道模板（参考样本 2）
        (
            2,
            'I2cCardRecharge45492416',
            '38fe1287-e252-4bc8-971a-5ec761af6887',
            '2026-11-17T17:57:50.957+08:00'::timestamptz,
            '2026-11-17T17:59:14.572+08:00'::timestamptz,
            '2026-11-17T17:57:48.849+08:00'::timestamptz,
            '2026-11-17 17:59:14.599'::timestamp,
            NULL::timestamp,
            0::numeric,
            'DDTupRER NAME New York USA',
            '{"applePayCollectionFee":0,"applePayFee":0,"atmCollectionFee":0,"atmFee":0,"authVerificationFee":0,"bindCardVerificationFee":0,"city":"New York","code":[1005],"collectionFee":0,"conversionRate":"10000.000000000","costAfterExchange":100000,"country":"USA","crossBorderFeeBaseCollectionRate":0,"crossBorderFeeBaseRate":0,"cross_border_collection_fee":0,"cross_border_fee":0,"failReason":"","feeIncludesFxCrossBorder":true,"finalExtraFrozenAmount":0,"fx_markup_collection_fee":0,"fx_markup_collection_fee_rate":0,"fx_markup_fee":0,"fx_markup_fee_rate":0,"fx_markup_pass_through_fee":0,"fx_markup_pass_through_fee_rate":0,"isSuccess":true,"markupCollectionFee":0,"markupCollectionRate":0,"markupFee":0,"markupRate":0,"markup_collection_fee":0,"markup_collection_fee_rate":0,"markup_fee":0,"markup_fee_rate":0,"mcc":"2222","mccCategory":"","mid":"IVYZHENG1234577","mti":"0100","name":"DDTupRER NAME","originalCurrency":"USD","originalCurrencyAmount":100000,"originalUSDAmount":100000,"payType":"ONLINE","qbitRate":1,"rate":1,"rateSource":"","schemeRefundFee":0,"schemeReversalFee":0,"schemeSettleFee":0,"schemeSettleFeeRate":0,"settleCollectionFee":0,"settleCollectionFeeRate":0,"settleCollectionFeeRateV2":0,"settleFee":0,"settleFeeRate":0,"settleFeeRateV2":0,"state":"","thirdpartySettleAmount":100000,"thirdpartySettleCurrency":"USD","threeHoldAmount":0,"zipCode":""}',
            '386973046331',
            '9RU878',
            '[{"status":"Pending","updatedAt":"2026-11-17T09:57:51.722Z"},{"status":"Closed","updatedAt":"2026-11-17T09:59:14.572Z"}]',
            'USD',
            '其他',
            '其他',
            FALSE
        ),
        -- IQ 渠道模板（参考样本 3，country = US 命中 NON_HK）
        (
            3,
            'QbitIssuingCardRecharge49387519',
            'a0b0ccf9-b0fb-4600-8cd8-d7faf07c8d20',
            '2026-11-03T11:40:20.636568+08:00'::timestamptz,
            '2026-11-03T12:01:25.619474+08:00'::timestamptz,
            '2026-11-03T11:40:20.684+08:00'::timestamptz,
            '2026-11-03 12:01:23.333'::timestamp,
            '2026-11-03 12:01:23.044'::timestamp,
            0.26::numeric,
            'TRANSIT1 CITY NAME US(ATM APPLE)',
            '{"originalCurrencyAmount":100000,"originalCurrency":"USD","thirdpartySettleAmount":100000,"thirdpartySettleCurrency":"USD","rate":1,"originalUSDAmount":100000,"costAfterExchange":100000,"markupRate":0.026,"markupFee":0.26,"rpRate":0,"rpFee":0,"qbitRate":1,"isSuccess":true,"markup_fee":0.26,"markup_fee_rate":0.0115,"crossBorderFeeBaseRate":0.0145,"cross_border_fee":0,"fx_markup_fee":0,"fx_markup_fee_rate":0,"rateSource":"","amountAccount":100000,"currencyCodeAccount":"USD","atmFee":0,"settleFee":0,"settleFeeRate":0,"markupCollectionRate":0.01,"markupCollectionFee":0.1,"markup_collection_fee":0,"fx_markup_collection_fee":0,"fx_markup_collection_fee_rate":0,"markup_collection_fee_rate":0.01,"settleCollectionFee":0,"settleCollectionFeeRate":0,"crossBorderFeeBaseCollectionRate":0,"atmCollectionFee":0,"cross_border_collection_fee":0.1,"atmCollectionRate":0,"settleCollectionFeeRateV2":0,"settleFeeRateV2":0,"applePayFee":0,"fx_markup_pass_through_fee_rate":0,"fx_markup_pass_through_fee":0,"applePayCollectionFee":0,"schemeSettleFeeRate":0,"schemeSettleFee":0,"name":"TRANSIT1","mcc":"6511","mccCategory":"","city":"CITY NAME","country":"US","state":"","zipcode":"","mid":"","code":[1120,1119],"failReason":"","isSendAuthHook":false,"payType":"NA","feeIncludesFxCrossBorder":true,"visaOperationId":"68314720-9649-4703-8939-d81354531607"}',
            '017461',
            NULL,
            '[{"status":"Pending","updatedAt":"2026-11-03T03:40:21.338Z"},{"status":"Closed","updatedAt":"2026-11-03T04:01:23.902Z"}]',
            'USD',
            'ApplePay',
            'Apple',
            TRUE
        )
),
biz_types(bt_seq, business_type, amount) AS (
    VALUES
        (1, 'Consumption', 100000::numeric),
        (2, 'Refund',       2000::numeric)
)
INSERT INTO "qbit_card_transaction" (
    "id", "remarks", "createTime", "updateTime", "deleteTime", "version",
    "accountId", "cardId", "currency", "status", "displayStatus", "provider",
    "settleAmount", "originalAmount", "fee", "detail", "businessType",
    "sourceId", "transactionTime", "merchantShow", "specialSourceData",
    "transactionId", "systemTraceAuditNumber", "authorizationCode", "statusLog",
    "comments", "transactionCurrency", "transactionAmount", "relatedQbitTxId",
    "paymentLabel", "platformLabel", "secondLabel", "completeTime",
    "released", "thirdCompleteTime", "id_", "isShow"
)
SELECT
    uuid_generate_v4()                           AS "id",
    '合伙人返现净消费测试'                        AS "remarks",
    c.create_time                               AS "createTime",
    c.update_time                               AS "updateTime",
    NULL                                        AS "deleteTime",
    3                                           AS "version",
    a.account_id::uuid                          AS "accountId",
    c.card_id::uuid                             AS "cardId",
    'USD'                                       AS "currency",
    'Closed'                                    AS "status",
    'Closed'                                    AS "displayStatus",
    c.provider                                  AS "provider",
    b.amount                                    AS "settleAmount",
    b.amount                                    AS "originalAmount",
    c.fee                                       AS "fee",
    c.detail                                    AS "detail",
    b.business_type                             AS "businessType",
    uuid_generate_v4()::varchar                  AS "sourceId",
    c.tx_time                                   AS "transactionTime",
    TRUE                                        AS "merchantShow",
    c.special_source_data::json                 AS "specialSourceData",
    uuid_generate_v4()                           AS "transactionId",
    c.stan                                      AS "systemTraceAuditNumber",
    c.auth_code                                 AS "authorizationCode",
    c.status_log::json                          AS "statusLog",
    ''                                          AS "comments",
    c.tx_currency                               AS "transactionCurrency",
    b.amount                                    AS "transactionAmount",
    NULL                                        AS "relatedQbitTxId",
    c.payment_label                             AS "paymentLabel",
    c.platform_label                            AS "platformLabel",
    ''                                          AS "secondLabel",
    c.complete_time                             AS "completeTime",
    c.released                                  AS "released",
    c.third_complete_time                       AS "thirdCompleteTime",
    8920261100000000000::bigint + (a.seq * 100 + c.ch_seq * 10 + b.bt_seq) AS "id_",
    TRUE                                        AS "isShow"
FROM target_accounts a
CROSS JOIN channel_templates c
CROSS JOIN biz_types b;

-- ============================================================================
-- 2. 核对插入结果（按渠道汇总验证）
-- ============================================================================
SELECT
    provider,
    COUNT(DISTINCT "accountId") AS customer_count,
    COUNT(*) AS tx_count,
    SUM(CASE WHEN "businessType" = 'Consumption' THEN "settleAmount"::numeric ELSE 0 END) AS purchase_amount,
    SUM(CASE WHEN "businessType" IN ('Refund', 'Credit') THEN "settleAmount"::numeric ELSE 0 END) AS refund_amount,
    SUM(CASE WHEN "businessType" = 'Reversal' THEN "settleAmount"::numeric ELSE 0 END) AS reversal_amount,
    SUM(
        CASE
            WHEN "businessType" = 'Consumption' THEN "settleAmount"::numeric
            WHEN "businessType" IN ('Refund', 'Credit', 'Reversal') THEN -"settleAmount"::numeric
            ELSE 0
        END
    ) AS net_consume_amount
FROM "qbit_card_transaction"
WHERE remarks = '合伙人返现净消费测试'
  AND "deleteTime" IS NULL
GROUP BY provider
ORDER BY provider;

-- ============================================================================
-- 3. 测完清理 SQL
-- ============================================================================
-- DELETE FROM "qbit_card_transaction" WHERE remarks = '合伙人返现净消费测试';
