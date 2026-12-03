# Brief: T-0203 Order status history moves from a JSONB column to its own table

You are working in `example-backend` on branch `task/T-0203-order-events-table`. Read this file fully before touching anything. The human version of this task is `task.md` next to it.

This is a level 6 task. You are the orchestrator. Write `plan.md` before any code, split the work into parts with no shared files, and hand the parts to workers.

## Goal

Every order status change is stored as a row in `order_events` as well as in `orders.status_history`. Existing history is copied by a resumable backfill. The Sales page, the buyer's Orders page and the support timeline can read from the table behind a flag and return the same JSON as today.

## Definitions

```
order_events
  order_id     bigint       references orders(id)
  seq          int          position of the entry in status_history, from 1
  status       text
  source       text         checkout, payment, carrier, support, system
  detail       jsonb        the entry's detail object, as is
  occurred_at  timestamptz  the entry's "at"
  primary key (order_id, seq)

orders.last_event_at        occurred_at of the order's row with the highest seq
orders_seller_last_event_idx  on orders (seller_id, last_event_at DESC, id DESC)
```

An entry and its row are equal when status, source, detail and occurred_at match. A change written by the new code and the same change copied by the backfill have the same `(order_id, seq)`, so the second insert is skipped.

## Read first

- `AGENTS.md`, the sections "Migrations" and "Feature flags".
- `migrations/README.md`. The runner wraps each file in a transaction unless the file starts with `-- runner: no-transaction`. `CREATE INDEX CONCURRENTLY` cannot run inside one.
- `internal/orders/status.go`: `AppendStatus`, used by checkout, payments, cancellation and the support tool.
- `internal/carrier/tracking.go`: `applyTrackingBatch`. It appends to `status_history` with its own SQL, not through `AppendStatus`, and it is the largest writer at about 3.4 million scans a day. One batch can hold several scans for the same parcel.
- `internal/api/seller_sales.go` (`listSellerSales`), `internal/api/buyer_orders.go` (`listMyOrders`), `internal/admin/order_timeline.go` (`orderTimeline`).
- `cmd/backfill-listing-slugs/main.go`: an earlier backfill. Reuse its batching, its checkpoint table and its pause on replica lag.

## Suggested parts

Check this split against the code before you adopt it. The rule is that no file belongs to two parts.

1. Schema. `migrations/0147_order_events.sql` (the table and `orders.last_event_at`), `migrations/0148_orders_last_event_idx.sql` (the index, `CONCURRENTLY`, no transaction), new `internal/orders/events.go` (the `Event` type and `InsertEvents`), and both flags in `internal/flags/flags.go`. Everything else depends on this part, so it goes first and alone.
2. Writes. `AppendStatus` and `applyTrackingBatch` write the event rows and `last_event_at` in the same transaction as the JSONB append, behind `order_events_write`.
3. Backfill. New `cmd/backfill-order-events/main.go`. Batches by `orders.id`, a checkpoint after each batch, `ON CONFLICT (order_id, seq) DO NOTHING`, a pause while replica lag is above 5 s, batch size as a flag. Run it against the local database only.
4. Reads. The three handlers read from `order_events` and sort by `last_event_at` behind `order_events_read`, which rolls out by percentage. The JSON they return does not change.
5. Check. New `cmd/verify-order-events/main.go`. Takes a sample size, picks random orders, compares each `status_history` with its rows, prints every mismatch and exits non-zero if there is one.

## Out of scope

- Dropping `status_history` or stopping writes to it. That's a later task, after 30 days on the new table.
- Any change to API responses.
- Other JSONB columns on `orders`.

## Constraints

- This task touches production data. You may write the migrations, the backfill and the check. A person runs them, in the order given in `task.md`, and the PR description must say they are pending until then.
- The event rows and the JSONB append are written in one transaction. One without the other is a mismatch the check will report.
- `seq` comes from the position in the array, never from a count of rows in `order_events`. Until the backfill finishes, the table holds only part of each history.
- Do not commit scratch scripts or a local database dump.

## Acceptance criteria

1. On the local database, running the backfill twice gives the same `order_events` as running it once.
2. Stopping the backfill halfway and starting it again ends with the same table as an uninterrupted run.
3. With `order_events_write` on, after an `AppendStatus` call and an `applyTrackingBatch` call, the array and the table are equal for every order they touched.
4. `cmd/verify-order-events` exits 0 after a backfill, and non-zero after one row is deleted by hand.
5. Each of the three endpoints returns byte-identical JSON for the same order with `order_events_read` on and off.
6. `EXPLAIN` of the new Sales query for one seller uses `orders_seller_last_event_idx`.

## Verify

```bash
make db-up
go run ./cmd/seed-orders --count 200000
go test ./internal/orders/... ./internal/carrier/... ./internal/api/... ./internal/admin/... ./cmd/...
go vet ./...
go run ./cmd/backfill-order-events --batch 5000
go run ./cmd/verify-order-events --sample 10000
```

Nothing here touches production. Say in the report which criteria you ran, and which are left for the person doing the rollout.

## Report back

Finish with a short report: what you changed, what you checked and how, what you did not check, and anything you noticed that is outside this task. If you hit a question you cannot answer from the repo, stop and write the question instead of guessing.

Update the Outcome section of `task.md` in the same voice as the rest of that file.
