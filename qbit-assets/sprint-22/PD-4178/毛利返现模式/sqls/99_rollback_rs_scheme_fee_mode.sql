-- ============================================================================
-- PD-4178 回滚脚本（仅在未产生正式业务数据或确认回滚时执行）
-- ============================================================================

DROP INDEX IF EXISTS idx_account_rs_scheme_fee_mode_account_fee;
DROP INDEX IF EXISTS uk_account_rs_scheme_fee_mode_source_id;
DROP TABLE IF EXISTS account_rs_scheme_fee_mode;

ALTER TABLE cash_back_bonuses
    DROP COLUMN IF EXISTS scheme_fee_mode;
