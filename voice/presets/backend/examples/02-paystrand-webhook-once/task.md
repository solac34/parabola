---
id: T-0202
title: "Paystrand webhooks: queue each event once and answer before the work"
project: example-backend
status: done
priority: p1
created: 2026-11-10T09:20:00Z
updated: 2026-11-16T10:30:00Z

level: 4
provisional_level: null
level_reason: One webhook handler and one new job on the existing queue. Amounts and the ledger stay as they are, but how we answer Paystrand changes.
risk_flags: [external_api]
self_contained: true
repos: []
implementer: claude
reviewer: codex

plan_status: null
branch: task/T-0202-paystrand-webhook-once
pr: null
prs: []
questions: []
---

# Paystrand webhooks: queue each event once and answer before the work

From 2 to 8 Nov 2026, 1,512 buyers got the same receipt two or more times, and their sellers got the Item sold push twice. Support has 23 tickets from buyers asking whether they were charged twice. They weren't. Each of those orders has one charge at Paystrand and one credit in the seller's ledger.

Paystrand waits 10 s for us to answer a webhook. If we don't, it counts the delivery as failed and sends it again, up to 8 times over 3 days. `POST /webhooks/paystrand` does all the work before it answers: it fetches the charge from Paystrand's API, marks the order paid, credits the seller, then queues the receipt and the push. In the evening peak that took longer than 10 s for 1,790 of 61,800 deliveries in that week (2.9%). Marking paid and crediting are safe to repeat. Queuing the receipt is not, so every retry sent one more.

## What changes

The handler checks the signature, puts the event on our job queue and answers right away. The queue entry is keyed on Paystrand's event id, so a retry of the same event finds it already there and gets a 200 without a second job. A new job, `paystrand_event`, does the work the handler used to do.

The receipt and the push are also queued only when the order actually moved from pending to paid. Paystrand resends an event under a new id when someone presses Resend in their dashboard, and this catches that case too.

Amounts, the ledger and the rules for marking an order paid don't change.

## How

Answering before the work is done changes who retries. If the job fails, Paystrand won't send the event again, because we already said 200. Our queue retries the job 10 times over about 6 hours, and a job that runs out of attempts lands in `jobs_dead`, which pages on-call. That's the same net every other job has.

The event id has to stay in the queue longer than Paystrand keeps retrying. Finished jobs are kept for 7 days before `jobs_prune` removes them, and Paystrand gives up after 3, so the key outlives every retry.

The new path is behind the flag `paystrand_async_webhook`, off on deploy. Turning it off sends the handler back to doing the work inline. Jobs already in the queue still run, and the pending check above makes them safe to run.

## Done when

The same event posted twice gives one job, one receipt and one push. The handler answers in milliseconds while Paystrand's API is slow. In the week after the flag goes on, no buyer gets a second receipt for one order.

## Outcome

The flag is on for every event since 12 Nov 2026. The handler's p99 is 14 ms, and no order has had a second receipt in the four days since. The support tool's Resend receipt button broke in the first version and was fixed before the flag went on.

## Request

> paystrand webhook'u retry olunca aynı order için ikinci receipt gidiyor, support'a "iki kere mi çekildi" diye ticket geliyor. webhook'u idempotent yapalım
