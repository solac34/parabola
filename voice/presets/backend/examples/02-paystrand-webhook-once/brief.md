# Brief: T-0202 Paystrand webhooks: queue each event once and answer before the work

You are working in `example-backend` on branch `task/T-0202-paystrand-webhook-once`. Read this file fully before touching anything. The human version of this task is `task.md` next to it.

## Goal

`POST /webhooks/paystrand` answers within milliseconds and queues each Paystrand event once. A buyer gets one receipt and a seller one Item sold push per paid order, however many times Paystrand delivers the event.

## Read first

- `internal/webhooks/paystrand.go`: `handlePaystrand`. Signature check, event parsing, then the inline work for `charge.succeeded`, `charge.failed` and `charge.refunded`.
- `internal/paystrand/client.go`: `Client.GetCharge` and `VerifySignature`. `internal/paystrand/fake.go` has `FakeClient` for tests.
- `internal/orders/payment.go`: `MarkPaid`, `MarkFailed`, `MarkRefunded`. Each returns the number of rows it changed.
- `internal/receipts/enqueue.go` (`Enqueue`) and `internal/notify/sold.go` (`EnqueueSold`).
- `internal/queue/`: `Enqueue` with `UniqueKey`, the retry policy in `policy.go`, `jobs_prune` in `prune.go`. `reindex_listing` is an existing job that uses `UniqueKey`.
- `testdata/paystrand/`: recorded events, one file per type.
- Paystrand's webhook rules as we rely on them: a 2xx within 10 s, otherwise up to 8 retries over 3 days. Event ids are `evt_` followed by 24 characters.

## In scope

- New job `paystrand_event` in `internal/webhooks/paystrand_job.go`, holding the work `handlePaystrand` does today for all three event types.
- `handlePaystrand`: with the flag on, verify, enqueue `paystrand_event` with `UniqueKey: "paystrand:" + event.ID`, answer 200. With the flag off, the current inline path.
- In both paths, queue the receipt and the push only when `MarkPaid` changed one row.
- Flag `paystrand_async_webhook` in `internal/flags/flags.go`, default off.
- A log line for a duplicate delivery: `paystrand webhook duplicate=true event_id=...`.

## Out of scope

- Amounts, `ledger.CreditSeller`, and the state rules in `internal/orders/payment.go`.
- Other webhook senders, `internal/webhooks/carrier.go` included.
- The queue's retry policy and `jobs_prune`. Use them as they are.

## Constraints

- Do not call Paystrand's API, live or test mode. The task is flagged `external_api` for that reason. Use `FakeClient` and the files in `testdata/paystrand/`.
- The signature is checked before anything is written. A bad or missing signature gets 401 and nothing is queued.
- The enqueue is one `INSERT ... ON CONFLICT (unique_key) DO NOTHING`, never a read followed by an insert. Two deliveries of one event can arrive at the same moment.
- An unknown event type gets 200 and a log line, as today. Paystrand disables an endpoint that keeps failing.

## Acceptance criteria

1. The same `charge.succeeded` posted twice gives one `paystrand_event` job, one `send_receipt` job and one `notify_seller_sold` job.
2. Two events with different ids for the same charge give one receipt and one push.
3. With `FakeClient.GetCharge` taking 3 s, the handler answers in under 100 ms with the flag on.
4. A bad signature gives 401 and no row in `jobs`.
5. With the flag off, a duplicate delivery still gives one receipt and one push.
6. A `paystrand_event` job that fails every attempt ends in `jobs_dead`.

## Verify

```bash
make db-up
go test ./internal/webhooks/... ./internal/orders/... ./internal/receipts/... ./internal/queue/...
go vet ./...
```

The 10 s timeout and the retry schedule can't be checked from the worktree. Say in the report that nothing was sent to Paystrand.

## Report back

Finish with a short report: what you changed, what you checked and how, what you did not check, and anything you noticed that is outside this task. If you hit a question you cannot answer from the repo, stop and write the question instead of guessing.

Update the Outcome section of `task.md` in the same voice as the rest of that file.
