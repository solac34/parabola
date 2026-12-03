# Net revenue takes each refund off once, not twice

Net revenue subtracted every refund twice. A refund already sits in `billing.transactions` as a negative row, and since 9 Oct 2026 `cohortNetRevenueSql` also joined `billing.refund_notices` and subtracted it again. Leafwise iOS, installs 2-8 Nov: $5,880 of D7 refunds came off twice, so D7 net revenue read $57,140 instead of $63,020, and D7 ROAS read 0.68 instead of 0.75 against a target of 0.72.

The join is gone and refunds come off once, through the negative rows. We kept those and dropped the join because `billing.refund_notices` has App Store refunds only. Google Play refunds exist only as negative rows.

Where it shows:

1. Paid Acquisition: D7 and D30 net revenue and ROAS, network and campaign tables.
2. Cohort Explorer: the net revenue curves and the D7, D30 and D90 columns.
3. The pLTV forecast in `src/server/forecast/pltv.ts`, which multiplies D7 net revenue per install.
4. The nightly bid sheet, which reads the forecast.

Not changed: gross revenue, the Refunds page, the multipliers in `predictions.ltv_multipliers`, and the day a refund is dated on. The multipliers are fit on `billing.transactions` directly, so they were right all along.

What to expect. Net revenue, ROAS and predicted revenue go up for every app with refunds on the day this ships, with no change in the business. Leafwise iOS moves most, its predicted D365 revenue per install from $4.02 to $4.44. The UA team cut Leafwise iOS bids on Adhaven on 24 Nov from the old ROAS, so they should know before the first bid sheet on these numbers.

Checked on Leafwise iOS, 2-8 Nov: $63,020 D7 net revenue on both pages and from a hand query on `billing.transactions`. Gross is $68,900 before and after. The bid sheet run with `--target=dev` shows $4.44. `refund_notices` is left in the Refunds page only.

Not checked: apps other than Leafwise iOS and Nightjar Android, beyond seeing that their net revenue went up and their gross didn't move.

Task: `docs/tasks/T-0103-refunds-counted-twice/task.md`
