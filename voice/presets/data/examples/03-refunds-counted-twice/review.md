Merge after the fix in point 1. Point 2 is a question, and the answer may be that there's nothing to do.

1. `src/jobs/export-bid-targets.ts:58`. Each night the job recomputes only the last 8 install days, the ones whose D7 window is still open, and reads the 20 older days of its 28-day sheet from `bid_targets_cache`. That holds as long as a closed D7 never changes, and this change changes every one of them. After deploy the sheet mixes the two: the last 8 install days on the new net revenue, the 20 before them on the old one until they age out. Leafwise iOS 2-8 Nov is in the cached part, so the next sheet still shows $4.02 for it, not $4.44. The run in the description used `--target=dev`, where the cache table is empty, so every day was computed fresh there.

   Bump `CACHE_VERSION` at `:21` in this PR. The first night after deploy then recomputes all 28 days, and the UA team gets one sheet on one definition.

2. I don't know whether every App Store refund in `billing.refund_notices` also has its negative row in `billing.transactions`. Until now a missing row didn't show, because the join subtracted the refund anyway. After this change a refund without a row counts zero times. If there are none, there's nothing to fix. One query on October's refund notices, left-joined to `billing.transactions` on `original_transaction_id` and counting the ones with no match, answers it.

What I didn't check. I read the diff, the callers of `cohortNetRevenueSql` and the export job. I didn't run any query, so $63,020 and $4.44 are the author's numbers. I didn't look at the Android side beyond reading that Google Play refunds arrive as negative rows.
