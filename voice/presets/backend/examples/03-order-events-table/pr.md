# Order status history moves from a JSONB column to its own table

The Sales page took 6.1 s at p95 from 12 to 18 Oct 2026, and 0.6% of loads hit the load balancer's 10 s, almost all from the 40 sellers with more than 50,000 orders. The page sorts by each order's last status change. That date only existed as the last entry of `orders.status_history`, so Postgres unpacked every history the seller had in order to sort. The same array is rewritten on every carrier scan, about 3.4 million times a day.

Status changes now also go to a new table, `order_events`, one row per change, keyed on `(order_id, seq)`. `seq` is the entry's position in `status_history`, so the write path and the backfill produce the same key for the same change. `orders.last_event_at` holds the time of the latest one, with an index on `(seller_id, last_event_at DESC, id DESC)`.

What changed:

1. Migrations `0147` and `0148`. The index is built `CONCURRENTLY` in its own file, outside the runner's transaction.
2. `AppendStatus` and the carrier's `applyTrackingBatch` write the event rows and `last_event_at` in the same transaction as the JSONB, behind `order_events_write`.
3. `cmd/backfill-order-events` copies existing history in batches of 5,000 orders, skips rows the write path already wrote, pauses on replica lag and resumes from its checkpoint after a stop.
4. The Sales page, the buyer's Orders page and the support timeline read from the new table behind `order_events_read`.
5. `cmd/verify-order-events` compares the array and the table for a random sample of orders and prints every mismatch.

Nothing reads the new table until `order_events_read` is on. The order is migrations, writes on, backfill, check, then reads for 5% of sellers and then everyone. The migrations, the backfill and the check run against production by hand, so they are all pending until someone runs them.

Rolling back is turning `order_events_read` off. `status_history` is still written on every change, so the old path stays complete.

Not changed: the API responses, field for field, and the JSONB column itself. Dropping it is a separate task after 30 days on the new table.

Checked on a local database with 200,000 generated orders. The backfill run twice gives the same table, a run stopped halfway and restarted gives the same table too, the check finds no mismatch, and the three endpoints return identical JSON with the read flag on and off. The Sales query for a seller with 60,000 orders goes from 5.2 s to 24 ms locally.

Not checked: the backfill's speed on production. 5,000 orders per batch comes from the local run, and the batch size is a flag on the command.

Task: `docs/tasks/T-0203-order-events-table/task.md`
