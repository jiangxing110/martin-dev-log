--********************************************************************--
-- Author:         martinJiang
-- Created Time:   2026-06-23
-- Updated Time:   2026-11-30 12:11:43
-- 功能：ADBPG ODS增量物化视图，等价于 PG public.view_crypto_assets_blockchain_transfers
-- 作业元信息：
--   作业类型：DDL建表/视图脚本
--   运行方式：非运行作业
--   运行参数：无
--   源库变更响应：ADBPG 增量物化视图随底表变更自动维护。
-- 说明：基表 ods_crypto_assets_transfers / ods_balance / ods_crypto_assets_transactions
--       均已通过 CDC 同步到 ODS，在 ADBPG 内建物化视图无需处理 UUID 问题
--********************************************************************--

-- ==============================================
-- 1. 创建增量物化视图
-- ==============================================
-- 重建旧视图；不使用 CASCADE，避免删除未知依赖对象。
-- DROP 会移除旧视图的对象级授权；部署前记录 ACL，并在重建后恢复所需授权。
DROP MATERIALIZED VIEW IF EXISTS "ods"."view_crypto_assets_blockchain_transfers";

CREATE INCREMENTAL MATERIALIZED VIEW "ods"."view_crypto_assets_blockchain_transfers" AS
SELECT
    tr.id,
    tr.transaction_display_id,
    tr.account_id,
    CASE
        WHEN bal.wallet_type = 'VirtualUSD' THEN NULL
        ELSE bal.system_unique_id
    END AS wallet_id,
    tr.balance_id,
    tr.action,
    tr.currency,
    tr.chain,
    tx.source_address,
    COALESCE(tr.address, tx.destination_address) AS destination_address,
    tr.origin_amount::varchar AS amount,
    tr.fee::varchar AS gas_fee,
    tr.cross_chain_fee::varchar AS cross_chain_fee,
    tr.display_status AS status,
    tx.transaction_hash,
    tr.risk_level,
    tr.create_time,
    tx.create_time AS third_party_create_time,
    COALESCE(tr.close_time, tr.update_time) AS completion_time,
    replace(tx.trade_id, 'wd-', '') AS third_party_id,
    tx.platform,
    tr.usd_rate,
    tr.fees
FROM ods.ods_crypto_assets_transfers tr
LEFT JOIN ods.ods_balance bal ON bal.id::varchar = tr.balance_id
-- trade_id 可能匹配多条交易记录；取最新一条，避免重复输出同一个转账 id。
LEFT JOIN (
    SELECT
        trade_id,
        source_address,
        destination_address,
        transaction_hash,
        create_time,
        platform
    FROM (
        SELECT
            tx.trade_id,
            tx.source_address,
            tx.destination_address,
            tx.transaction_hash,
            tx.create_time,
            tx.platform,
            ROW_NUMBER() OVER (
                PARTITION BY tx.trade_id
                ORDER BY tx.update_time DESC NULLS LAST,
                         tx.create_time DESC NULLS LAST,
                         tx.dt DESC,
                         tx.id DESC
            ) AS rn
        FROM ods.ods_crypto_assets_transactions tx
        WHERE tx.delete_time IS NULL
    ) ranked_tx
    WHERE rn = 1
) tx ON tx.trade_id = tr.trade_id
WHERE tr.delete_time IS NULL
  AND (
    (tr.sender_type = 'wallet' AND tr.recipient_type = 'chain')
    OR (tr.sender_type = 'chain' AND tr.recipient_type = 'wallet')
  )
DISTRIBUTED BY (id);

COMMENT ON MATERIALIZED VIEW "ods"."view_crypto_assets_blockchain_transfers" IS
    'ODS增量物化视图：base on ods_crypto_assets_transfers / ods_balance / ods_crypto_assets_transactions';

-- ==============================================
-- 2. 维护说明
-- ==============================================
-- 本视图为 ADBPG 增量物化视图，不再通过 REFRESH MATERIALIZED VIEW 或 pg_cron 定时刷新。
