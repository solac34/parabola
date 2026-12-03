---
id: T-0103
title: Net revenue takes each refund off once, not twice
project: example-data
status: done
priority: p1
created: 2026-11-26T07:50:00Z
updated: 2026-11-26T17:40:00Z

level: 5
provisional_level: null
level_reason: Changes the net revenue that ROAS, the pLTV forecast and the nightly bid sheet are built on, across two pages and one export job.
risk_flags: [money]
self_contained: false
repos: []
implementer: claude
reviewer: codex

plan_status: null
branch: task/T-0103-refunds-counted-twice
pr: null
prs: []
questions: []
---

# Net revenue takes each refund off once, not twice

Paid Acquisition shows a D7 ROAS of 0.68 for Leafwise iOS, installs 2-8 Nov 2026. The UA team's target is 0.72, so on 24 Nov they lowered Leafwise iOS bids on Adhaven by 15%. The real D7 ROAS for that week is 0.75, above target.

Net revenue subtracts every refund twice. A refund already reaches `billing.transactions` as a row with a negative amount, so summing that table gives revenue after refunds. On 9 Oct 2026 the Refunds page was built, and with it a join to `billing.refund_notices` went into `cohortNetRevenueSql`, the shared function every net revenue number comes from. Since then each refund comes off once through its negative row and again through the join. For the 2-8 Nov cohort that's $5,880 of refunds in the first seven days, taken off twice. D7 net revenue shows $57,140 against $84,300 of spend. It should be $63,020.

## What changes

Net revenue takes refunds from `billing.transactions` only. The join to `billing.refund_notices` comes out of `cohortNetRevenueSql`, and every number built on it goes up by the refunds it was subtracting a second time.

Where you'll see it:

1. Paid Acquisition: D7 and D30 net revenue and ROAS, in the network table and the campaign table.
2. Cohort Explorer: the net revenue curves and the D7, D30 and D90 columns.
3. The pLTV forecast. Predicted D365 revenue per install is D7 net revenue per install times the app's multiplier, so it was low by the same share. Leafwise iOS, 2-8 Nov: $4.02 today, $4.44 after.
4. The nightly bid sheet, `bid_targets`, which the UA team sets bids from. It reads the pLTV forecast and moves with it.

## What stays as it is

Gross revenue doesn't move. It never subtracted refunds.

The Refunds page still reads `billing.refund_notices`. It needs the refund reason and the time the store sent the notice, and only that table has them.

The multipliers in `predictions.ltv_multipliers` don't change. The model that fits them reads `billing.transactions` directly, so it was never part of the double count. Only the D7 number it gets multiplied with was low.

## How

We keep the negative rows and drop the join, not the other way round. `billing.refund_notices` only has App Store refunds. Google Play refunds reach us only as negative rows in `billing.transactions`, so dropping those would lose every Android refund.

A refund stays on the day it happened. If a purchase on day 2 is refunded on day 12, D7 keeps the purchase and D30 has the refund. That's how `billing.transactions` dates it and how finance reads it, and this change leaves it alone.

## What moves when this ships

Net revenue, ROAS and the pLTV forecast go up for every app with refunds on the day this ships, with no change in the business. Leafwise iOS sells the most yearly plans and gets the most refunds, so it moves most. Its D7 ROAS for 2-8 Nov goes from 0.68 to 0.75. Nightjar Android's goes from 0.91 to 0.93.

Every bid set from the bid sheet since 9 Oct was set on a forecast that was too low. The UA team should hear about this before the first bid sheet on the new numbers, and look again at the campaigns they cut since then.

## Done when

Leafwise iOS, installs 2-8 Nov 2026: D7 net revenue reads $63,020 on Paid Acquisition and on Cohort Explorer, and D7 ROAS reads 0.75. The same $63,020 comes out of `billing.transactions` summed by hand for those installs and their first seven days. Gross revenue for the cohort is $68,900 before and after. The bid sheet shows $4.44 predicted D365 revenue per install for Leafwise iOS, 2-8 Nov.

## Outcome

Done on both pages and in the pLTV forecast. Leafwise iOS, 2-8 Nov: D7 net revenue $63,020, D7 ROAS 0.75, predicted D365 revenue per install $4.44 on a dev run of the bid sheet. Gross revenue is $68,900, as before.

## Request

> leafwise ios'ta D7 ROAS 0.68 görünüyor ama finance'in refund sonrası rakamı daha yüksek. refund'lar iki kere düşülüyor olabilir, net revenue'ya bakalım. UA bid'leri bu sayıdan set ediyor
