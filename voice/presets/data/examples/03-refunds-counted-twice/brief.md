# Brief: T-0103 Net revenue takes each refund off once, not twice

You are working in `example-data` on branch `task/T-0103-refunds-counted-twice`. Read this file fully before touching anything. The human version of this task is `task.md` next to it.

This is a level 5 task. Write a plan first, as a comment in your report, and list every query you intend to change before changing any of them.

## Goal

Net revenue subtracts each refund once, through the negative rows in `billing.transactions`, everywhere it is computed. Gross revenue and the Refunds page do not change.

## Read first

- `AGENTS.md`, the sections "Warehouse" and "Revenue definitions".
- `src/server/revenue/net-revenue.ts`: `cohortNetRevenueSql`. The `LEFT JOIN billing.refund_notices` and the `- COALESCE(r.refund_usd, 0)` came in with `4e7d0b91c` on 9 Oct 2026.
- `src/server/refunds/refunds-page.ts`: the Refunds page, the reason the join was written.
- Every caller of `cohortNetRevenueSql`. At the time of writing: `src/server/acquisition/tables.ts`, `src/server/cohorts/explorer.ts`, `src/server/forecast/pltv.ts`. Search for others.
- `src/jobs/export-bid-targets.ts`: the nightly bid sheet. It reads `pltv.ts` and writes `bid_targets`.

## Definitions

```
gross revenue   SUM(amount_usd) over billing.transactions
                where type in ('purchase', 'renewal')
net revenue     SUM(amount_usd) over billing.transactions, every type
                a refund is a row with type = 'refund', a negative amount_usd,
                dated on the day of the refund
D7              transactions dated on days 0 to 6 after the user's install day
pLTV D365       D7 net revenue per install * multiplier for the app,
                from predictions.ltv_multipliers
```

## In scope

- `cohortNetRevenueSql`: remove the join to `billing.refund_notices` and its subtraction.
- Any other query under `src/server/` or `src/jobs/` that subtracts `refund_notices` from a sum over `billing.transactions`. List them in the plan.

## Out of scope

- The Refunds page. It keeps reading `billing.refund_notices`.
- `predictions.ltv_multipliers` and the training query that writes it. It reads `billing.transactions` directly and was never affected.
- Gross revenue, anywhere.
- The day a refund is dated on. It stays the refund day.
- The bid sheet's schedule and its columns.

## Constraints

- Do not keep the join and drop the negative rows instead. `billing.refund_notices` has App Store refunds only. Google Play refunds exist only as negative rows.
- Do not run `export-bid-targets.ts` against the production `bid_targets` table. Use `--target=dev`.
- Leave a short comment in `cohortNetRevenueSql` saying refunds are already in `billing.transactions` as negative rows. The join was added by someone who didn't know that, and the next person will add it back otherwise.
- The PR description must say that net revenue, ROAS and the bid sheet go up on the day this ships, so the UA team can be told before the first bid sheet on the new numbers.

## Acceptance criteria

1. `grep -rn "refund_notices" src/` shows the Refunds page only.
2. Leafwise iOS, installs 2-8 Nov 2026: D7 net revenue $63,020 on Paid Acquisition and Cohort Explorer, and D7 ROAS 0.75 against $84,300 of spend.
3. The same $63,020 from a hand query: `SUM(amount_usd)` over `billing.transactions` for those 41,200 installs, days 0 to 6.
4. Gross revenue for the same cohort is $68,900 before and after.
5. The bid sheet on `--target=dev` shows $4.44 predicted D365 revenue per install for Leafwise iOS, 2-8 Nov (multiplier 2.90).

## Verify

```bash
npm run lint
npm run typecheck
npm test
npm run job:bid-targets -- --target=dev
```

Criteria 2 to 5 need BigQuery. If you cannot query from the worktree, say which ones you could not run. This task does not merge without them.

## Report back

Finish with a short report: what you changed, what you checked and how, what you did not check, and anything you noticed that is outside this task. If you hit a question you cannot answer from the repo, stop and write the question instead of guessing.

Update the Outcome section of `task.md` in the same voice as the rest of that file.
