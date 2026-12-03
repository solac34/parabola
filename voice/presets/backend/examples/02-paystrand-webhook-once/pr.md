# Paystrand webhooks: queue each event once and answer before the work

From 2 to 8 Nov 2026, 1,790 of 61,800 `charge.succeeded` deliveries (2.9%) took longer than Paystrand's 10 s timeout, and Paystrand sent them again. `POST /webhooks/paystrand` did all the work before answering: it fetched the charge, marked the order paid, credited the seller, then queued the receipt and the Item sold push. The order and the credit were already safe on a retry. The receipt and the push were not, so 1,512 buyers got the same receipt more than once and support got 23 tickets asking about a double charge. There wasn't one.

With `paystrand_async_webhook` on, the handler checks the signature, queues a `paystrand_event` job with the unique key `paystrand:<event_id>`, and answers 200. A retry of the same event hits the key and gets 200 without a second job. The job does what the handler used to do.

The receipt and the push are now queued only when `MarkPaid` actually moved the order out of pending. That covers an event Paystrand resends under a new id, and it applies with the flag off too. As a second guard, `receipts.Enqueue` sets the unique key `receipt:<order_id>`.

The flag is off on deploy. Turn it on and watch the `paystrand_event` queue latency and the `jobs_dead` count. Rolling back is turning it off, which puts the handler back to working inline. Jobs already queued still run, and the pending check makes a second run harmless.

Not changed: amounts, `ledger.CreditSeller`, the order state rules and the signature check. An unknown event type still gets 200 and a log line.

Checked with the tests in `internal/webhooks/`, against the recorded Paystrand events and a fake client that takes 3 s per call. The handler answers in under 5 ms, a duplicate delivery makes one job and one receipt, a bad signature gets 401 with nothing queued, and a job that fails 10 times lands in `jobs_dead`.

Not checked against Paystrand. Once the flag is on, count the `paystrand webhook duplicate=true` log lines for a day and compare them with receipts sent.

Task: `docs/tasks/T-0202-paystrand-webhook-once/task.md`
