---
id: T-0203
title: Order status history moves from a JSONB column to its own table
project: example-backend
status: done
priority: p1
created: 2026-10-19T07:45:00Z
updated: 2026-10-30T15:10:00Z

level: 6
provisional_level: null
level_reason: A new table filled from 48 million production orders, with two writers, three readers and a backfill that have to ship in a fixed order.
risk_flags: [production_data]
self_contained: false
repos: []
implementer: claude
reviewer: codex

plan_status: null
branch: task/T-0203-order-events-table
pr: null
prs: []
questions: []
---

# Order status history moves from a JSONB column to its own table

The Sales page in the seller dashboard took 6.1 s at p95 from 12 to 18 Oct 2026, and 0.6% of loads ran past the load balancer's 10 s and came back as a 504. Almost all of the slow loads belong to the 40 sellers with more than 50,000 orders.

The page lists a seller's orders by their last status change. That date isn't a column. It's the last entry of `orders.status_history`, a JSONB array that every status change appends to. To sort by it, Postgres has to read and unpack the whole history of every order the seller ever had, and for the biggest sellers that's where the 6 s goes.

The same array makes writes expensive. Carriers send about 3.4 million tracking scans a day, and each one rewrites the order's full history to add one entry. `status_history` now takes 131 GB of the 212 GB that `orders` uses.

## What changes

Every status change also becomes a row in a new table, `order_events`. `orders` gets a column, `last_event_at`, with the time of the latest change and an index the Sales page can sort on. The Sales page, the buyer's Orders page and the support tool's order timeline read from there.

A column for the last change would fix the Sales page on its own. It wouldn't stop the rewrites, and support has been asking to search orders by event, for example every parcel a carrier marked as returned last week. That needs a table.

What people see doesn't change. The three pages return the same data, field for field, only faster.

## How it ships

The order matters, because the table has to be complete before anything reads from it.

1. The migrations add the table, the column and the index. The index is built without locking `orders`.
2. Writes go on. From here every change lands in the array and in the table, in one transaction.
3. The backfill copies the existing history, 48.2 million orders, in batches of 5,000. A change written in step 2 and the same change copied in step 3 get the same key, so nothing is stored twice.
4. A check compares the array and the table for 10,000 random orders. Any mismatch stops the rollout here.
5. Reads go on for 5% of sellers, then for everyone.

`status_history` keeps being written the whole time. Removing it is a separate task, after 30 days on the new table.

## Rolling back

Turning reads off sends the three pages back to the array. The array never stopped being written, so it's complete. If writes are turned off as well, the table misses whatever happened in between, and the backfill has to run again before reads go back on. Running it twice is safe.

## Done when

The check finds no mismatch in 10,000 orders. With reads on, the Sales page p95 for the 40 largest sellers stays under 500 ms over a full day. The same order looks the same on all three pages with reads on and off.

## Outcome

The migrations ran on 26 Oct 2026 and writes went on the same day. The backfill ran on 27 Oct and copied 431 million events from 48.2 million orders in 5 h 40 min. The check found no mismatch once the carrier batch fix from the review was in. Reads are on for every seller since 30 Oct, and the Sales page p95 is 310 ms.

## Request

> orders.status_history jsonb'si çok şişti, seller sales sayfası büyük seller'larda 6 saniye sürüyor. history'yi ayrı bir tabloya taşıyalım, eski order'ları da backfill edelim
