# SDD ledger — plan: plans/2026-12-11-qi-apple-cost-integration.md

Ruling: implement directly in the current `main` workspace — the user explicitly chose this workspace.
Ruling: the SDD helper tried to create its ledger under the parent repository root, which is outside the writable root; stopped it and keep this plan's ledger under the writable `bi-cost/.superpowers/sdd/` path.
Ruling: do not add or run automated tests — developer instruction says tests are only run when requested; use SQL static review and `git diff --check` instead.
Pre-flight: Task 1's input table exposes the same business key and amount fields Task 2 consumes (`id`, `report_date`, `account_id`, `sale_id`, `am_id`, `cost_fixed_fee`, `special_fee_type`); batch/CDC enriches nullable account metadata from existing data or writes null.

Task 1: in progress — input DDL and 2026-11 INSERT SQL.
Task 2: pending — QI DWS batch/CDC.
Task 3: pending — fixed fee filters and cost detail queries.
Task 4: pending — plan progress and static diff review.
Ruling: stage all monthly and quarterly source data in `ods_qi_apple_cost_input`, then let QI batch/CDC consume only rows with explicit `report_date` — this prevents the unperioded quarterly source query from repeating the same charge across every month CDC rebuilds; cost if wrong is an amount may be posted only once for the chosen report month.
Ruling: map Excel BD names through `public."user".nickname` to `id`; preserve `未分配` or unmatched/ambiguous names with NULL `sale_id` to retain cost value without assigning it arbitrarily.
