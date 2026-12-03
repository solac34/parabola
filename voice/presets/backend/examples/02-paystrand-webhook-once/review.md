Merge after the first fix. The second is small and can go in the same commit.

1. `internal/receipts/enqueue.go:24`. `Enqueue` now always sets the unique key `receipt:<order_id>`, and the support tool's Resend receipt button calls the same function (`internal/admin/orders.go:212`). A buyer who asks for their receipt again on day two gets nothing, because the first receipt's job is still in `jobs` and holds the key for 7 days. The insert is skipped without an error, so the tool still says "Receipt sent". The pending check in `paystrand_event` already stops the duplicates this key was meant for. I'd drop the key from `Enqueue`, or set it only at the call in `paystrand_job.go:88`.

2. `internal/webhooks/paystrand.go:71`. The duplicate line is logged at debug level, and production only ships info and above. The check the description proposes, counting `duplicate=true` lines against receipts sent, would find nothing. Log it at info.

The signature is still checked before anything is queued, and a bad one gets 401 with no row in `jobs`. The enqueue is a single `INSERT ... ON CONFLICT DO NOTHING` on `unique_key`, so two deliveries arriving at once can't both get through.

What I didn't check. I read the diff and ran the tests in `internal/webhooks/` and `internal/receipts/`. Nothing was sent to Paystrand, so the 10 s timeout and the 8 retries over 3 days are the author's reading of their docs. I didn't turn the flag on anywhere.
